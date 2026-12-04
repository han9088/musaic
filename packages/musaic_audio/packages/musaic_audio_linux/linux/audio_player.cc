#include "audio_player.h"

#include <algorithm>
#include <cmath>
#include <utility>

namespace {
void SetHeaders(GstElement*, GstElement* source, gpointer data) {
  if (g_object_class_find_property(G_OBJECT_GET_CLASS(source),
                                   "extra-headers")) {
    g_object_set(source, "extra-headers", data, nullptr);
  }
}
}  // namespace

Player::Player(Notify notify) : notify_(std::move(notify)) {}
Player::~Player() { Clear(); }

void Player::Clear() {
  if (watch_) g_source_remove(watch_);
  watch_ = 0;
  if (pipeline_) {
    gst_element_set_state(pipeline_, GST_STATE_NULL);
    gst_clear_object(&pipeline_);
  }
  phase_ = Phase::idle;
  live_ = buffering_ = false;
}

void Player::Open(int64_t generation, const char* uri, GstStructure* headers,
                  int64_t start, int64_t end, int64_t position) {
  Clear();
  generation_ = generation;
  local_file_ = gst_uri_has_protocol(uri, "file");
  start_ = std::max<int64_t>(0, start);
  end_ = end;
  position_ = std::max<int64_t>(0, position);
  pipeline_ = gst_element_factory_make("playbin", nullptr);
  if (!pipeline_) {
    gst_structure_free(headers);
    Fail("GStreamer playbin is unavailable");
    return;
  }
  g_signal_connect_data(
      pipeline_, "source-setup", G_CALLBACK(SetHeaders), headers,
      [](gpointer data, GClosure*) {
        gst_structure_free(static_cast<GstStructure*>(data));
      },
      G_CONNECT_DEFAULT);
  guint flags = 0;
  g_object_get(pipeline_, "flags", &flags, nullptr);
  // Disable the video and text streams while keeping the default audio flags.
  g_object_set(pipeline_, "uri", uri, "volume", volume_, "flags",
               flags & ~(1u | 4u), nullptr);
  GstBus* bus = gst_element_get_bus(pipeline_);
  watch_ = gst_bus_add_watch(bus, BusMessage, this);
  gst_object_unref(bus);
  phase_ = Phase::preroll;
  const auto state = gst_element_set_state(pipeline_, GST_STATE_PAUSED);
  live_ = state == GST_STATE_CHANGE_NO_PREROLL;
  if (state == GST_STATE_CHANGE_FAILURE)
    Fail("Could not open audio source");
  else if (live_ || state == GST_STATE_CHANGE_SUCCESS)
    Prerolled();
}

void Player::Prerolled() {
  if (position_ || start_ || end_ >= 0 || speed_ != 1.0) {
    phase_ = Phase::ready;
    if (!Seek(position_))
      Fail("Audio source does not support this seek or rate");
  } else {
    Ready();
  }
}

void Player::Ready() {
  phase_ = Phase::ready;
  ApplyIntent();
  if (phase_ != Phase::failed) {
    Emit(buffering_ ? TrackState::buffering : TrackState::ready);
  }
}

void Player::ApplyIntent() {
  if (phase_ != Phase::ready) return;
  const auto state =
      playing_ && !buffering_ ? GST_STATE_PLAYING : GST_STATE_PAUSED;
  if (gst_element_set_state(pipeline_, state) == GST_STATE_CHANGE_FAILURE) {
    Fail("Could not change playback state");
  }
}

void Player::Play(bool playing) {
  playing_ = playing;
  ApplyIntent();
  if (phase_ == Phase::ready) {
    Emit(buffering_ ? TrackState::buffering : TrackState::ready);
  }
}

void Player::Volume(double volume) {
  volume_ = volume;
  if (pipeline_) g_object_set(pipeline_, "volume", volume_, nullptr);
}

bool Player::Speed(double speed) {
  if (!std::isfinite(speed) || speed <= 0) return false;
  if (speed_ == speed) return true;
  const auto previous = speed_;
  speed_ = speed;
  if (phase_ != Phase::ready && phase_ != Phase::seeking) return true;
  if (Seek(Position())) return true;
  speed_ = previous;
  return false;
}

bool Player::Seek(int64_t position) {
  position = std::max<int64_t>(0, position);
  if (phase_ == Phase::idle || phase_ == Phase::preroll) {
    position_ = position;
    return true;
  }
  if (phase_ == Phase::failed) return false;
  const int64_t duration = Duration();
  if (duration >= 0) position = std::min(position, duration);
  if (!gst_element_seek(pipeline_, speed_, GST_FORMAT_TIME,
                        static_cast<GstSeekFlags>(GST_SEEK_FLAG_ACCURATE |
                                                  GST_SEEK_FLAG_FLUSH),
                        GST_SEEK_TYPE_SET, (start_ + position) * GST_USECOND,
                        end_ < 0 ? GST_SEEK_TYPE_NONE : GST_SEEK_TYPE_SET,
                        end_ < 0 ? -1 : end_ * GST_USECOND))
    return false;
  position_ = position;
  phase_ = Phase::seeking;
  return true;
}

int64_t Player::Duration() const {
  gint64 ns = 0;
  int64_t end = end_;
  if (pipeline_ &&
      gst_element_query_duration(pipeline_, GST_FORMAT_TIME, &ns) && ns >= 0) {
    const int64_t us = ns / GST_USECOND;
    end = end < 0 ? us : std::min(end, us);
  }
  return end < 0 ? -1 : std::max<int64_t>(0, end - start_);
}

int64_t Player::Position() const {
  gint64 ns = 0;
  if (phase_ == Phase::ready &&
      gst_element_query_position(pipeline_, GST_FORMAT_TIME, &ns) && ns >= 0) {
    return std::max<int64_t>(0, ns / GST_USECOND - start_);
  }
  return position_;
}

int64_t Player::Buffered(int64_t duration) const {
  if (local_file_ && duration >= 0) return duration;
  if (!pipeline_ || phase_ == Phase::failed) return position_;
  g_autoptr(GstQuery) query = gst_query_new_buffering(GST_FORMAT_TIME);
  if (!gst_element_query(pipeline_, query)) return position_;
  const int64_t absolute = (start_ + position_) * GST_USECOND;
  for (guint i = 0; i < gst_query_get_n_buffering_ranges(query); ++i) {
    gint64 first, last;
    if (gst_query_parse_nth_buffering_range(query, i, &first, &last) &&
        first <= absolute && absolute <= last) {
      const int64_t buffered = last / GST_USECOND - start_;
      return duration < 0 ? buffered : std::min(buffered, duration);
    }
  }
  return position_;
}

void Player::Emit(TrackState state, const char* error) {
  position_ = Position();
  const int64_t duration = Duration();
  notify_(generation_, state, position_, Buffered(duration), duration, error);
}

void Player::Fail(const char* message) {
  if (phase_ == Phase::failed) return;
  phase_ = Phase::failed;
  if (pipeline_) gst_element_set_state(pipeline_, GST_STATE_NULL);
  Emit(TrackState::failed, message);
}

gboolean Player::BusMessage(GstBus*, GstMessage* message, gpointer data) {
  static_cast<Player*>(data)->Handle(message);
  return G_SOURCE_CONTINUE;
}

void Player::Handle(GstMessage* message) {
  if (phase_ == Phase::failed) return;
  switch (GST_MESSAGE_TYPE(message)) {
    case GST_MESSAGE_ERROR: {
      g_autoptr(GError) error = nullptr;
      gst_message_parse_error(message, &error, nullptr);
      Fail(error->message);
      break;
    }
    case GST_MESSAGE_ASYNC_DONE:
      if (GST_MESSAGE_SRC(message) != GST_OBJECT(pipeline_)) break;
      if (phase_ == Phase::preroll)
        Prerolled();
      else if (phase_ == Phase::seeking)
        Ready();
      break;
    case GST_MESSAGE_DURATION_CHANGED:
      if (phase_ == Phase::ready && !buffering_) Emit(TrackState::ready);
      break;
    case GST_MESSAGE_BUFFERING: {
      if (live_) break;
      gint percent;
      gst_message_parse_buffering(message, &percent);
      if (buffering_ == (percent < 100)) break;
      buffering_ = percent < 100;
      if (phase_ == Phase::ready) Ready();
      break;
    }
    case GST_MESSAGE_EOS:
      if (phase_ != Phase::ended) {
        const int64_t duration = Duration();
        position_ = duration >= 0 ? duration : Position();
        phase_ = Phase::ended;
        Emit(TrackState::ended);
      }
      break;
    default:
      break;
  }
}
