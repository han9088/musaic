#include "audio_effects.h"

#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <shlwapi.h>
#include <xaudio2.h>
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>

#include <algorithm>
#include <atomic>
#include <unordered_map>
#include "platform_thread.hpp"

namespace musaic_audio {
namespace {
using winrt::check_hresult;
using winrt::com_ptr;

struct Sample {
  std::unique_ptr<WAVEFORMATEX, decltype(&CoTaskMemFree)> format{nullptr, CoTaskMemFree};
  std::vector<uint8_t> pcm;
  std::vector<IXAudio2SourceVoice*> voices;
  size_t next = 0;

  ~Sample() { ReleaseVoices(); }
  void ReleaseVoices() {
    for (auto* voice : voices) voice->DestroyVoice();
    voices.clear();
  }
  void Stop() {
    for (auto* voice : voices) {
      voice->Stop();
      voice->FlushSourceBuffers();
    }
  }
  bool Trigger(float volume) {
    auto* voice = voices[next];
    next = (next + 1) % voices.size();
    XAUDIO2_BUFFER buffer{};
    buffer.AudioBytes = static_cast<UINT32>(pcm.size());
    buffer.pAudioData = pcm.data();
    buffer.Flags = XAUDIO2_END_OF_STREAM;
    return SUCCEEDED(voice->Stop()) && SUCCEEDED(voice->FlushSourceBuffers()) &&
           SUCCEEDED(voice->SetVolume(volume)) && SUCCEEDED(voice->SubmitSourceBuffer(&buffer)) &&
           SUCCEEDED(voice->Start());
  }
};

// MF decodes the bundled container once. XAudio2 voices read the same immutable PCM.
void Decode(const std::vector<uint8_t>& encoded, Sample& sample) {
  check_hresult(MFStartup(MF_VERSION));
  struct Shutdown { ~Shutdown() { MFShutdown(); } } shutdown;
  com_ptr<IStream> stream;
  stream.attach(SHCreateMemStream(encoded.data(), static_cast<UINT>(encoded.size())));
  if (!stream) throw std::bad_alloc();
  com_ptr<IMFByteStream> bytes;
  check_hresult(MFCreateMFByteStreamOnStreamEx(stream.get(), bytes.put()));
  com_ptr<IMFSourceReader> reader;
  check_hresult(MFCreateSourceReaderFromByteStream(bytes.get(), nullptr, reader.put()));
  constexpr DWORD audio = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);
  com_ptr<IMFMediaType> request;
  check_hresult(MFCreateMediaType(request.put()));
  check_hresult(request->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio));
  check_hresult(request->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM));
  check_hresult(reader->SetCurrentMediaType(audio, nullptr, request.get()));
  com_ptr<IMFMediaType> actual;
  check_hresult(reader->GetCurrentMediaType(audio, actual.put()));
  WAVEFORMATEX* format = nullptr;
  UINT32 format_size = 0;
  check_hresult(MFCreateWaveFormatExFromMFMediaType(actual.get(), &format, &format_size));
  sample.format.reset(format);
  for (;;) {
    DWORD flags = 0;
    com_ptr<IMFSample> frame;
    check_hresult(reader->ReadSample(audio, 0, nullptr, &flags, nullptr, frame.put()));
    if (flags & (MF_SOURCE_READERF_ERROR | MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED))
      throw std::runtime_error("Invalid audio effect stream");
    if (frame) {
      com_ptr<IMFMediaBuffer> block;
      check_hresult(frame->ConvertToContiguousBuffer(block.put()));
      DWORD size = 0;
      check_hresult(block->GetCurrentLength(&size));
      const size_t offset = sample.pcm.size();
      if (size > XAUDIO2_MAX_BUFFER_BYTES - offset)
        throw std::runtime_error("Audio effect exceeds XAudio2 buffer size");
      sample.pcm.resize(offset + size);
      BYTE* data = nullptr;
      check_hresult(block->Lock(&data, nullptr, nullptr));
      if (size) std::copy_n(data, size, sample.pcm.data() + offset);
      check_hresult(block->Unlock());
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
  }
  if (sample.pcm.empty()) throw std::runtime_error("Empty audio effect");
}

struct Output final : IXAudio2EngineCallback {
  com_ptr<IXAudio2> engine;
  IXAudio2MasteringVoice* master = nullptr;
  std::atomic<bool> lost{false};

  Output() {
    check_hresult(XAudio2Create(engine.put()));
    check_hresult(engine->CreateMasteringVoice(&master));
    check_hresult(engine->RegisterForCallbacks(this));
  }
  ~Output() {
    engine->UnregisterForCallbacks(this);
    master->DestroyVoice();
  }
  void STDMETHODCALLTYPE OnProcessingPassStart() noexcept override {}
  void STDMETHODCALLTYPE OnProcessingPassEnd() noexcept override {}
  void STDMETHODCALLTYPE OnCriticalError(HRESULT) noexcept override { lost = true; }
};

}  // namespace

struct WindowsAudioEffects::State {
  PlatformThreadDispatcher dispatcher;
  std::unique_ptr<Output> output;
  std::unordered_map<std::string, std::shared_ptr<Sample>> samples;
  // Each async decode has its own identity, including retries of the same id.
  std::unordered_map<std::string, std::shared_ptr<Sample>> loading;

  void ReleaseOutput() {
    for (auto& entry : samples) entry.second->ReleaseVoices();
    samples.clear();
    output.reset();
  }
  void CheckDevice() {
    if (output && output->lost) {
      ReleaseOutput();
    }
  }
  static winrt::fire_and_forget LoadAsync(std::weak_ptr<State> weak,
      std::string id, std::shared_ptr<Sample> sample, int64_t voices,
      std::vector<uint8_t> bytes, Completion result) {
    co_await winrt::resume_background();
    std::string error;
    try { Decode(bytes, *sample); }
    catch (const winrt::hresult_error& e) { error = winrt::to_string(e.message()); }
    catch (const std::exception& e) { error = e.what(); }
    if (auto pending_state = weak.lock()) {
      pending_state->dispatcher.Post([weak, id, sample, voices, error, result]() {
        auto state = weak.lock();
        if (!state) return;
        auto current = state->loading.find(id);
        if (current == state->loading.end() || current->second != sample)
          return result(FlutterError("cancelled", "Effect load cancelled"));
        state->loading.erase(current);
        if (!error.empty()) return result(FlutterError("decode", error));
        try {
          state->CheckDevice();
          if (!state->output) state->output = std::make_unique<Output>();
          sample->voices.reserve(static_cast<size_t>(voices));
          for (int64_t n = 0; n < voices; ++n) {
            IXAudio2SourceVoice* voice = nullptr;
            check_hresult(state->output->engine->CreateSourceVoice(&voice, sample->format.get()));
            sample->voices.push_back(voice);
          }
          state->samples[id] = sample;
          result(std::nullopt);
        } catch (const winrt::hresult_error& e) {
          sample->ReleaseVoices();
          result(FlutterError("output", winrt::to_string(e.message())));
        } catch (const std::exception& e) {
          sample->ReleaseVoices();
          result(FlutterError("output", e.what()));
        }
      });
    }
  }
};

WindowsAudioEffects::WindowsAudioEffects(flutter::BinaryMessenger* messenger)
    : messenger_(messenger) {
  SetUp(messenger_, this);
}
WindowsAudioEffects::~WindowsAudioEffects() {
  SetUp(messenger_, nullptr);
  if (state_) {
    state_->dispatcher.Close();
    state_->ReleaseOutput();
  }
}
void WindowsAudioEffects::Load(const std::string& id, const std::string&,
    int64_t voices, const std::vector<uint8_t>* bytes, Completion result) {
  if (!bytes || bytes->empty() || bytes->size() > UINT32_MAX || voices < 1 || voices > 32)
    return result(FlutterError("argument", "Invalid audio effect"));
  try {
    if (!state_) state_ = std::make_shared<State>();
    state_->CheckDevice();
    if (state_->samples.count(id)) return result(std::nullopt);
    auto sample = std::make_shared<Sample>();
    state_->loading[id] = sample;
    State::LoadAsync(state_, id, sample, voices, *bytes, result);
  } catch (const std::exception& e) { result(FlutterError("load", e.what())); }
}
void WindowsAudioEffects::Trigger(const std::string& id, double volume,
    std::function<void(ErrorOr<EffectStart>)> result) {
  if (!state_) return result(EffectStart::kNeedsLoad);
  state_->CheckDevice();
  auto it = state_->samples.find(id);
  if (it == state_->samples.end()) return result(EffectStart::kNeedsLoad);
  result(it->second->Trigger(static_cast<float>(volume)) ? EffectStart::kAccepted : EffectStart::kDropped);
}
void WindowsAudioEffects::Stop(const std::string& id, Completion result) {
  if (state_ && state_->samples.count(id)) state_->samples.at(id)->Stop();
  result(std::nullopt);
}
void WindowsAudioEffects::Dispose(const std::string& id, Completion result) {
  if (state_) {
    state_->loading.erase(id);
    auto sample = state_->samples.find(id);
    if (sample != state_->samples.end()) {
      sample->second->ReleaseVoices();
      state_->samples.erase(sample);
    }
    if (state_->samples.empty()) state_->output.reset();
  }
  result(std::nullopt);
}
}  // namespace musaic_audio
