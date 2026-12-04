#pragma once

#include <gst/gst.h>

#include <cstdint>
#include <functional>
#include <string>

enum class TrackState { ready, buffering, ended, failed };

class Player {
 public:
  using Notify = std::function<void(int64_t generation, TrackState state,
                                    int64_t position, int64_t buffered,
                                    int64_t duration, const char* error)>;
  explicit Player(Notify notify);
  ~Player();
  void Clear();
  // Takes ownership of headers. All times on the plugin boundary are
  // microseconds.
  void Open(int64_t generation, const char* uri, GstStructure* headers,
            int64_t start, int64_t end, int64_t position);
  void Play(bool playing);
  void Volume(double volume);
  bool Speed(double speed);
  bool Seek(int64_t position);

 private:
  enum class Phase { idle, preroll, seeking, ready, ended, failed };
  static gboolean BusMessage(GstBus*, GstMessage*, gpointer);
  void Handle(GstMessage* message);
  void Prerolled();
  void Ready();
  void ApplyIntent();
  int64_t Position() const;
  int64_t Duration() const;
  int64_t Buffered(int64_t duration) const;
  void Emit(TrackState state, const char* error = nullptr);
  void Fail(const char* message);

  Notify notify_;
  GstElement* pipeline_ = nullptr;
  guint watch_ = 0;
  Phase phase_ = Phase::idle;
  bool playing_ = false;
  bool buffering_ = false;
  bool live_ = false;
  bool local_file_ = false;
  double volume_ = 1.0;
  double speed_ = 1.0;
  int64_t generation_ = 0;
  int64_t start_ = 0;
  int64_t end_ = -1;
  int64_t position_ = 0;
};
