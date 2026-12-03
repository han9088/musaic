#pragma once

#include "audio_effect_messages.g.h"
#include <memory>

namespace musaic_audio {

class WindowsAudioEffects final : public AudioEffectHostApi {
 public:
  explicit WindowsAudioEffects(flutter::BinaryMessenger* messenger);
  ~WindowsAudioEffects() override;
  using Completion = std::function<void(std::optional<FlutterError>)>;
  void Load(const std::string& id, const std::string& asset, int64_t max_voices,
            const std::vector<uint8_t>* encoded, Completion result) override;
  void Trigger(const std::string& id, double volume,
               std::function<void(ErrorOr<EffectStart>)> result) override;
  void Stop(const std::string& id, Completion result) override;
  void Dispose(const std::string& id, Completion result) override;

 private:
  struct State;
  flutter::BinaryMessenger* messenger_;
  std::shared_ptr<State> state_;
};

}  // namespace musaic_audio
