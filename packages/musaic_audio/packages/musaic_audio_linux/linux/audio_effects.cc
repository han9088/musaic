#include "audio_effects.h"

#define AL_ALEXT_PROTOTYPES
#include <AL/al.h>
#include <AL/alc.h>
#include <AL/alext.h>
#include <gst/app/gstappsink.h>
#include <gst/app/gstappsrc.h>

#include <algorithm>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "audio_effect_messages.g.h"

namespace {
using Handle = MseAudioEffectHostApiResponseHandle;
using Pcm = std::vector<uint8_t>;
constexpr int kSampleRate = 48000;

// Only the plugin thread issues AL commands. Leave other OpenAL clients'
// current context intact, including during concurrent music playback.
class CurrentContext {
 public:
  explicit CurrentContext(ALCcontext* context)
      : previous_(alcGetThreadContext()),
        valid_(context && alcSetThreadContext(context)) {}
  ~CurrentContext() {
    if (valid_) alcSetThreadContext(previous_);
  }
  bool valid() const { return valid_; }

 private:
  ALCcontext* previous_;
  bool valid_;
};

struct Device {
  ALCdevice* device = alcOpenDevice(nullptr);
  ALCcontext* context = device ? alcCreateContext(device, nullptr) : nullptr;
  ~Device() {
    if (context) alcDestroyContext(context);
    if (device) alcCloseDevice(device);
  }
};

struct Effect {
  Effect(Handle* reply, int voices, std::shared_ptr<Device> device)
      : reply(static_cast<Handle*>(g_object_ref(reply))),
        voices(voices),
        device(std::move(device)) {}

  ~Effect() {
    g_cancellable_cancel(cancel);
    g_object_unref(cancel);
    if (reply) Finish("Effect disposed during preparation");
    CurrentContext context(device->context);
    if (context.valid()) {
      if (sources.front()) alDeleteSources(voices, sources.data());
      if (buffer) alDeleteBuffers(1, &buffer);
    }
  }

  void Finish(const char* error) {
    if (error)
      mse_audio_effect_host_api_respond_error_load(reply, "audio", error,
                                                   nullptr);
    else
      mse_audio_effect_host_api_respond_load(reply);
    g_clear_object(&reply);
  }

  void Prepare(const Pcm& pcm) {
    CurrentContext context(device->context);
    if (!context.valid())
      return Finish("OpenAL Soft could not open an output device");
    alGetError();
    alGenBuffers(1, &buffer);
    alBufferData(buffer, AL_FORMAT_STEREO16, pcm.data(), pcm.size(),
                 kSampleRate);
    alGenSources(voices, sources.data());
    for (auto source : sources) alSourcei(source, AL_BUFFER, buffer);
    ready = alGetError() == AL_NO_ERROR;
    Finish(ready ? nullptr : "OpenAL Soft could not allocate effect voices");
  }

  MseEffectStart Trigger(double volume) {
    if (!ready) return MUSAIC_AUDIO_EFFECT_START_NEEDS_LOAD;
    CurrentContext context(device->context);
    if (!context.valid()) return MUSAIC_AUDIO_EFFECT_START_NEEDS_LOAD;
    alGetError();
    const ALuint source = sources[next];
    alSourcef(source, AL_GAIN, volume);
    // Playing an active static source restarts it at the beginning.
    alSourcePlay(source);
    if (alGetError() != AL_NO_ERROR)
      return MUSAIC_AUDIO_EFFECT_START_NEEDS_LOAD;
    next = (next + 1) % sources.size();
    return MUSAIC_AUDIO_EFFECT_START_ACCEPTED;
  }

  void Stop() {
    CurrentContext context(device->context);
    if (ready && context.valid()) alSourceStopv(voices, sources.data());
  }

  Handle* reply;
  int voices;
  std::shared_ptr<Device> device;
  std::vector<ALuint> sources = std::vector<ALuint>(voices);
  ALuint buffer = 0;
  size_t next = 0;
  bool ready = false;
  GCancellable* cancel = g_cancellable_new();
};

struct DecodeJob {
  std::weak_ptr<Effect> effect;
  GstBuffer* encoded;
  size_t size;
  size_t offset = 0;
  ~DecodeJob() { gst_buffer_unref(encoded); }
};

struct Effects {
  std::map<std::string, std::shared_ptr<Effect>> entries;
  std::weak_ptr<Device> device;
};

// Demuxers can seek within the original encoded asset without another Dart
// call or a temporary file. Buffer slices share the original GstMemory.
void ReadAsset(GstAppSrc* source, guint requested, gpointer data) {
  auto* job = static_cast<DecodeJob*>(data);
  size_t count = std::min<size_t>(requested, job->size - job->offset);
  if (count == 0) {
    gst_app_src_end_of_stream(source);
    return;
  }
  GstBuffer* chunk = gst_buffer_copy_region(
      job->encoded, GST_BUFFER_COPY_MEMORY, job->offset, count);
  GST_BUFFER_OFFSET(chunk) = job->offset;
  job->offset += count;
  gst_app_src_push_buffer(source, chunk);
}

gboolean SeekAsset(GstAppSrc*, guint64 offset, gpointer data) {
  auto* job = static_cast<DecodeJob*>(data);
  if (offset > job->size) return FALSE;
  job->offset = offset;
  return TRUE;
}

void AttachAsset(GstElement*, GstElement* source, gpointer data) {
  auto* job = static_cast<DecodeJob*>(data);
  auto* src = GST_APP_SRC(source);
  gst_app_src_set_size(src, job->size);
  gst_app_src_set_stream_type(src, GST_APP_STREAM_TYPE_RANDOM_ACCESS);
  GstAppSrcCallbacks callbacks = {};
  callbacks.need_data = ReadAsset;
  callbacks.seek_data = SeekAsset;
  gst_app_src_set_callbacks(src, &callbacks, job, nullptr);
}

// Decode the bundled sample once on a worker. No Dart or OpenAL calls occur on
// this thread. Incremental pulls let disposal interrupt a decoder during
// preroll.
void Decode(GTask* task, gpointer, gpointer data, GCancellable* cancel) {
  g_autoptr(GstElement) pipeline = gst_element_factory_make("playbin", nullptr);
  g_autoptr(GstElement) sink = gst_element_factory_make("appsink", nullptr);
  if (!pipeline || !sink) {
    g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_FAILED,
                            "Missing GStreamer playback or app plugin");
    return;
  }
  gst_object_ref_sink(sink);
  g_autoptr(GstCaps) caps = gst_caps_new_simple(
      "audio/x-raw", "format", G_TYPE_STRING, "S16LE", "layout", G_TYPE_STRING,
      "interleaved", "rate", G_TYPE_INT, kSampleRate, "channels", G_TYPE_INT, 2,
      nullptr);
  g_object_set(sink, "caps", caps, "sync", FALSE, "max-buffers", 4u, nullptr);
  g_signal_connect(pipeline, "source-setup", G_CALLBACK(AttachAsset), data);
  g_object_set(pipeline, "uri", "appsrc://", "audio-sink", sink, "flags", 2u,
               nullptr);
  g_autoptr(GstBus) bus = gst_element_get_bus(pipeline);
  auto pcm = std::make_unique<Pcm>();
  g_autoptr(GError) error = nullptr;
  if (gst_element_set_state(pipeline, GST_STATE_PLAYING) ==
      GST_STATE_CHANGE_FAILURE) {
    g_set_error_literal(&error, G_IO_ERROR, G_IO_ERROR_FAILED,
                        "Cannot start effect decoder");
  }
  while (!error && !g_cancellable_is_cancelled(cancel)) {
    g_autoptr(GstSample) sample =
        gst_app_sink_try_pull_sample(GST_APP_SINK(sink), 100 * GST_MSECOND);
    if (sample) {
      GstBuffer* buffer = gst_sample_get_buffer(sample);
      const size_t size = gst_buffer_get_size(buffer);
      // Bound fully decoded one-shot samples to 64 MiB (almost six minutes).
      if (pcm->size() + size > 64 * 1024 * 1024) {
        g_set_error_literal(&error, G_IO_ERROR, G_IO_ERROR_NO_SPACE,
                            "Sound effect is too large");
        break;
      }
      const size_t offset = pcm->size();
      pcm->resize(offset + size);
      gst_buffer_extract(buffer, 0, pcm->data() + offset, size);
    } else {
      // The sink can still be disconnected while playbin detects the stream.
      // Only a pipeline EOS establishes that decoding has actually finished.
      g_autoptr(GstMessage) message = gst_bus_timed_pop_filtered(
          bus, 10 * GST_MSECOND,
          static_cast<GstMessageType>(GST_MESSAGE_ERROR | GST_MESSAGE_EOS));
      if (!message) continue;
      if (GST_MESSAGE_TYPE(message) == GST_MESSAGE_EOS) break;
      gst_message_parse_error(message, &error, nullptr);
    }
  }
  gst_element_set_state(pipeline, GST_STATE_NULL);
  if (g_task_return_error_if_cancelled(task)) return;
  if (error)
    g_task_return_error(task, g_steal_pointer(&error));
  else if (pcm->empty())
    g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                            "Empty or undecodable sound effect");
  else
    g_task_return_pointer(task, pcm.release(),
                          [](gpointer p) { delete static_cast<Pcm*>(p); });
}

void Decoded(GObject*, GAsyncResult* result, gpointer) {
  auto* task = G_TASK(result);
  auto effect =
      static_cast<DecodeJob*>(g_task_get_task_data(task))->effect.lock();
  if (!effect) return;
  g_autoptr(GError) error = nullptr;
  std::unique_ptr<Pcm> pcm(
      static_cast<Pcm*>(g_task_propagate_pointer(task, &error)));
  if (error)
    effect->Finish(error->message);
  else
    effect->Prepare(*pcm);
}

void Load(const gchar* id, const gchar*, int64_t voices, const uint8_t* bytes,
          size_t size, Handle* reply, gpointer data) {
  auto* effects = static_cast<Effects*>(data);
  if (!bytes || !size || voices < 1 || voices > 32) {
    return mse_audio_effect_host_api_respond_error_load(
        reply, "asset", "Missing asset or invalid voice count", nullptr);
  }
  g_autoptr(GError) error = nullptr;
  if (!gst_init_check(nullptr, nullptr, &error)) {
    return mse_audio_effect_host_api_respond_error_load(
        reply, "audio", error->message, nullptr);
  }
  auto device = effects->device.lock();
  if (!device) effects->device = device = std::make_shared<Device>();
  if (!device->context) {
    return mse_audio_effect_host_api_respond_error_load(
        reply, "audio", "OpenAL Soft could not open an output device", nullptr);
  }
  auto effect = std::make_shared<Effect>(reply, voices, device);
  effects->entries[id] = effect;
  g_autoptr(GTask) task = g_task_new(nullptr, effect->cancel, Decoded, nullptr);
  auto* job = new DecodeJob{
      effect, gst_buffer_new_allocate(nullptr, size, nullptr), size};
  gst_buffer_fill(job->encoded, 0, bytes, size);
  g_task_set_task_data(task, job,
                       [](gpointer p) { delete static_cast<DecodeJob*>(p); });
  g_task_run_in_thread(task, Decode);
}

void Trigger(const gchar* id, double volume, Handle* reply, gpointer data) {
  auto& entries = static_cast<Effects*>(data)->entries;
  auto it = entries.find(id);
  mse_audio_effect_host_api_respond_trigger(
      reply, it == entries.end() ? MUSAIC_AUDIO_EFFECT_START_NEEDS_LOAD
                                 : it->second->Trigger(volume));
}

void Stop(const gchar* id, Handle* reply, gpointer data) {
  auto& entries = static_cast<Effects*>(data)->entries;
  auto it = entries.find(id);
  if (it != entries.end()) it->second->Stop();
  mse_audio_effect_host_api_respond_stop(reply);
}

void Dispose(const gchar* id, Handle* reply, gpointer data) {
  static_cast<Effects*>(data)->entries.erase(id);
  mse_audio_effect_host_api_respond_dispose(reply);
}
}  // namespace

void RegisterEffects(FlBinaryMessenger* messenger) {
  static const MseAudioEffectHostApiVTable handlers = {Load, Trigger, Stop,
                                                       Dispose};
  mse_audio_effect_host_api_set_method_handlers(
      messenger, nullptr, &handlers, new Effects(),
      [](gpointer data) { delete static_cast<Effects*>(data); });
}
