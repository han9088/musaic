#include "include/musaic_audio_linux/musaic_audio_linux_plugin.h"

#include <map>
#include <memory>
#include <string>

#include "audio_effects.h"
#include "audio_player_messages.g.h"
#include "audio_player.h"

namespace {
struct Players {
  explicit Players(FlBinaryMessenger* messenger)
      : events(msa_player_events_new(messenger, nullptr)) {}
  ~Players() { g_object_unref(events); }
  MsaPlayerEvents* events;
  std::map<std::string, std::unique_ptr<Player>> players;
};

Player* Find(gpointer data, const char* id) {
  auto& players = static_cast<Players*>(data)->players;
  auto it = players.find(id);
  return it == players.end() ? nullptr : it->second.get();
}

void EventDelivered(GObject* object, GAsyncResult* result, gpointer) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(MsaPlayerEventsUpdateResponse) response =
      msa_player_events_update_finish(MSA_PLAYER_EVENTS(object), result,
                                      &error);
  if (error) g_debug("Audio event delivery: %s", error->message);
}

MsaPlayerHostCreateResponse* Create(const gchar* id, gpointer data) {
  auto* self = static_cast<Players*>(data);
  if (Find(data, id))
    return msa_player_host_create_response_new_error(
        "duplicate", "Player already exists", nullptr);
  g_autoptr(GError) error = nullptr;
  if (!gst_init_check(nullptr, nullptr, &error)) {
    return msa_player_host_create_response_new_error("audio", error->message,
                                                     nullptr);
  }
  self->players.emplace(
      id, std::make_unique<Player>([self, key = std::string(id)](
                                       int64_t generation, TrackState state,
                                       int64_t pos, int64_t buffered,
                                       int64_t duration, const char* error) {
        msa_player_events_update(self->events, key.c_str(), generation,
                                 static_cast<MsaTrackState>(state), pos,
                                 buffered, duration < 0 ? nullptr : &duration,
                                 error, nullptr, EventDelivered, nullptr);
      }));
  return msa_player_host_create_response_new();
}

MsaPlayerHostDisposeResponse* Dispose(const gchar* id, gpointer data) {
  static_cast<Players*>(data)->players.erase(id);
  return msa_player_host_dispose_response_new();
}

MsaPlayerHostDisposeAllResponse* DisposeAll(gpointer data) {
  static_cast<Players*>(data)->players.clear();
  return msa_player_host_dispose_all_response_new();
}

MsaPlayerHostOpenResponse* Open(const gchar* id, int64_t generation,
                                const gchar* uri, FlValue* headers,
                                int64_t start, int64_t* end, int64_t position,
                                gpointer data) {
  auto* player = Find(data, id);
  if (!player)
    return msa_player_host_open_response_new_error("abort", "Player disposed",
                                                   nullptr);
  GstStructure* fields = gst_structure_new_empty("headers");
  for (size_t i = 0; i < fl_value_get_length(headers); ++i) {
    gst_structure_set(
        fields, fl_value_get_string(fl_value_get_map_key(headers, i)),
        G_TYPE_STRING, fl_value_get_string(fl_value_get_map_value(headers, i)),
        nullptr);
  }
  player->Open(generation, uri, fields, start, end ? *end : -1, position);
  return msa_player_host_open_response_new();
}

MsaPlayerHostClearResponse* Clear(const gchar* id, gpointer data) {
  if (auto* player = Find(data, id)) player->Clear();
  return msa_player_host_clear_response_new();
}

MsaPlayerHostSetPlayingResponse* Playing(const gchar* id, gboolean playing,
                                         gpointer data) {
  if (auto* player = Find(data, id)) player->Play(playing);
  return msa_player_host_set_playing_response_new();
}

MsaPlayerHostSetVolumeResponse* Volume(const gchar* id, double volume,
                                       gpointer data) {
  if (auto* player = Find(data, id)) player->Volume(volume);
  return msa_player_host_set_volume_response_new();
}

MsaPlayerHostSetSpeedResponse* Speed(const gchar* id, double speed,
                                     gpointer data) {
  auto* player = Find(data, id);
  if (player && !player->Speed(speed))
    return msa_player_host_set_speed_response_new_error(
        "speed", "Unsupported playback rate", nullptr);
  return msa_player_host_set_speed_response_new();
}

MsaPlayerHostSeekResponse* Seek(const gchar* id, int64_t position,
                                gpointer data) {
  auto* player = Find(data, id);
  if (player && !player->Seek(position))
    return msa_player_host_seek_response_new_error(
        "seek", "Source is not seekable", nullptr);
  return msa_player_host_seek_response_new();
}
}  // namespace

void musaic_audio_linux_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  auto* messenger = fl_plugin_registrar_get_messenger(registrar);
  static const MsaPlayerHostVTable handlers = {
      Create, Dispose, DisposeAll, Open, Clear, Playing, Volume, Speed, Seek};
  msa_player_host_set_method_handlers(
      messenger, nullptr, &handlers, new Players(messenger),
      [](gpointer data) { delete static_cast<Players*>(data); });
  RegisterEffects(messenger);
}
