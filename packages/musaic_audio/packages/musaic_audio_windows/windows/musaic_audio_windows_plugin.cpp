// Forked from bdlukaa/just_audio_windows. See LICENSE.

#include "include/musaic_audio_windows/musaic_audio_windows_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>
#include <windows.h>

#include <memory>
#include <unordered_map>

#include "audio_effects.h"
#include "audio_player.hpp"

namespace {

namespace api = musaic_audio_windows;

class MusaicAudioWindowsPlugin final : public flutter::Plugin,
                                       public api::PlayersHost {
public:
  explicit MusaicAudioWindowsPlugin(flutter::BinaryMessenger *messenger)
      : messenger_(messenger), effects_(messenger) {
    SetUp(messenger_, this);
  }

  ~MusaicAudioWindowsPlugin() override {
    // The registrar has already removed the engine's message handlers.
    for (auto &[id, player] : players_)
      player->Dispose(true);
    if (dispatcher_)
      dispatcher_->Close();
  }

  std::optional<api::FlutterError> Create(const std::string &id,
                                          const double *peak) override {
    if (id.empty())
      return api::FlutterError("argument_error", "Player ID is missing.");
    if (players_.count(id))
      return api::FlutterError("error", "Platform player already exists.");
    try {
      if (!dispatcher_)
        dispatcher_ = std::make_shared<PlatformThreadDispatcher>();
      auto player = std::make_shared<musaic_audio::AudioPlayer>(
          id, messenger_, dispatcher_, peak);
      player->RegisterChannels();
      players_.emplace(id, std::move(player));
      return std::nullopt;
    } catch (const std::exception &error) {
      return api::FlutterError("error", error.what());
    }
  }

  std::optional<api::FlutterError> Dispose(const std::string &id) override {
    players_.erase(id);
    return std::nullopt;
  }

  std::optional<api::FlutterError> DisposeAll() override {
    players_.clear();
    return std::nullopt;
  }

private:
  flutter::BinaryMessenger *messenger_;
  musaic_audio::WindowsAudioEffects effects_;
  std::shared_ptr<PlatformThreadDispatcher> dispatcher_;
  std::unordered_map<std::string, std::shared_ptr<musaic_audio::AudioPlayer>>
      players_;
};

} // namespace

void MusaicAudioWindowsPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  auto *windows_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows_registrar->AddPlugin(std::make_unique<MusaicAudioWindowsPlugin>(
      windows_registrar->messenger()));
}
