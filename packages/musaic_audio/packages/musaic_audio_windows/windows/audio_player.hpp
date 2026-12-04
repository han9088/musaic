#pragma once

// Forked from bdlukaa/just_audio_windows at
// 82314554ca96a1b872e8388a8c9e951366ccb399. Copyright (c) 2022 Bruno D'Luka and
// the project contributors. See LICENSE.

#include <chrono>
#include <functional>
#include <memory>
#include <stdexcept>

// This must be included before many other Windows headers.
#include <windows.h>

#include "platform_thread.hpp"
#include "playback_item.hpp"
#include "playlist_order.hpp"

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Media.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <optional>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace musaic_audio {
using namespace winrt::Windows::Media::Playback;
using State = api::PlaybackState;
using Completion = std::function<void(std::optional<api::FlutterError>)>;

inline std::optional<uint32_t> ReadPeakBitrate(double rate) {
  if (!std::isfinite(rate) || rate < 0 ||
      rate > std::numeric_limits<uint32_t>::max()) {
    throw std::invalid_argument("Invalid peak bitrate.");
  }
  return rate == 0 ? std::nullopt
                   : std::optional(static_cast<uint32_t>(std::max(1.0, rate)));
}

inline void Complete(Completion &pending,
                     std::optional<api::FlutterError> error = std::nullopt) {
  if (auto reply = std::exchange(pending, {}))
    reply(std::move(error));
}

inline void Abort(Completion &pending) {
  Complete(pending, api::FlutterError("abort", "Audio operation interrupted."));
}

class AudioPlayer final : public api::PlayerHost,
                          public std::enable_shared_from_this<AudioPlayer> {
public:
  AudioPlayer(const std::string &id, flutter::BinaryMessenger *messenger,
              std::shared_ptr<PlatformThreadDispatcher> dispatcher,
              const double *peak)
      : id_(id), messenger_(messenger), events_(messenger, id),
        dispatcher_(std::move(dispatcher)),
        peak_bitrate_(ReadPeakBitrate(peak ? *peak : 0)) {}

  void RegisterChannels() { SetUp(messenger_, this, id_); }

  ~AudioPlayer() override { Dispose(false); }

  void Dispose(bool engine_shutting_down) {
    if (disposed_)
      return;
    disposed_ = true;
    listening_ = false;
    if (!engine_shutting_down) {
      SetUp(messenger_, nullptr, id_);
      Abort(load_result_);
      Abort(seek_result_);
      Abort(queued_seek_result_);
      Complete(play_result_);
    }
    CloseMedia();
  }

  void Load(const api::Playlist &playlist, int64_t index, int64_t position,
            std::function<void(api::ErrorOr<std::optional<int64_t>>)> reply)
      override {
    OpenPlaylist(playlist, index, position,
                 [this, reply = std::move(reply)](auto error) {
                   if (error)
                     reply(*error);
                   else
                     reply(duration_);
                 });
  }

  void SetPlaylist(const api::Playlist &playlist, Completion result) override {
    CatchPlaybackError([&] { UpdatePlaylist(playlist, result); },
                       [&](int32_t code, const std::string &message) {
                         if (!mediaPlaybackList)
                           Failed(code, message, index_);
                         Complete(result, PlaybackError(code, message));
                       });
    Complete(result);
  }

  void Seek(const api::SeekTarget &target, Completion result) override {
    CatchPlaybackError([&] { StartSeek(target, result); },
                       [&](int32_t code, const std::string &message) {
                         if (result)
                           Complete(result, PlaybackError(code, message));
                         else
                           Failed(code, message, index_);
                       });
  }

  void Play(Completion result) override {
    if (playing_)
      return Complete(result);
    const auto error = Command([&] {
      if (mediaPlayer && state_ != State::kCompleted && !target_ &&
          !resume_after_seek_ && !failed_)
        StartPlayback();
      playing_ = true;
    });
    if (error || state_ == State::kCompleted)
      return Complete(result, error);
    play_result_ = std::move(result);
  }

  std::optional<api::FlutterError> Pause() override {
    return Command([&] {
      if (mediaPlayer)
        mediaPlayer.Pause();
      playing_ = false;
      Refresh(true);
      Complete(play_result_);
    });
  }

  std::optional<api::FlutterError> SetVolume(double volume) override {
    return Command([&] {
      if (!std::isfinite(volume))
        throw std::invalid_argument("Invalid volume.");
      if (mediaPlayer)
        mediaPlayer.Volume(volume);
      volume_ = volume;
    });
  }

  std::optional<api::FlutterError> SetSpeed(double speed) override {
    return Command([&] {
      if (!std::isfinite(speed) || speed <= 0)
        throw std::invalid_argument("Invalid playback speed.");
      if (mediaPlayer && !target_)
        mediaPlayer.PlaybackSession().PlaybackRate(speed);
      speed_ = speed;
      Refresh(true);
    });
  }

  std::optional<api::FlutterError>
  SetRepeat(const api::RepeatMode &mode) override {
    return Command([&] {
      loop_mode_ = mode;
      ApplyLoop();
    });
  }

  std::optional<api::FlutterError> SetShuffle(bool enabled) override {
    return Command([&] {
      shuffle_ = enabled;
      setShuffleOrder();
    });
  }

  std::optional<api::FlutterError>
  SetPreferredPeakBitRate(double rate) override {
    return Command([&] {
      const auto peak = ReadPeakBitrate(rate);
      for (const auto &entry : entries_) {
        if (entry.adaptive)
          entry.adaptive->SetPeakBitrate(peak);
      }
      peak_bitrate_ = peak;
    });
  }

  std::optional<api::FlutterError> SetListening(bool enabled) override {
    listening_ = enabled;
    if (enabled)
      broadcastPlaybackEvent();
    return std::nullopt;
  }

private:
  // Preserve the integer error code and Dart's public PlayerException.index.
  api::FlutterError PlaybackError(int32_t code,
                                  const std::string &message) const {
    using flutter::EncodableValue;
    return api::FlutterError(
        std::to_string(code), message,
        EncodableValue(flutter::EncodableMap{
            {EncodableValue("index"),
             index_ ? EncodableValue(static_cast<int64_t>(*index_))
                    : EncodableValue()}}));
  }

  template <typename Action, typename OnError>
  static void CatchPlaybackError(Action action, OnError on_error) {
    try {
      action();
    } catch (const winrt::hresult_error &error) {
      on_error(static_cast<int32_t>(error.code()),
               winrt::to_string(error.message()));
    } catch (const std::exception &error) {
      on_error(4, error.what());
    }
  }

  template <typename Action>
  std::optional<api::FlutterError> Command(Action action) {
    std::optional<api::FlutterError> result;
    CatchPlaybackError(action, [&](int32_t code, const std::string &message) {
      result = PlaybackError(code, message);
    });
    return result;
  }

  // Only a queued platform-thread callback can lock the player. A full load
  // invalidates callbacks from the previous MediaPlayer and MediaPlaybackList.
  auto Dispatch() {
    return [weak = weak_from_this(), dispatcher = std::weak_ptr(dispatcher_),
            generation = generation_](auto action) {
      const auto thread = dispatcher.lock();
      if (!thread)
        return;
      thread->Post([weak, generation, action = std::move(action)] {
        const auto player = weak.lock();
        if (!player || player->generation_ != generation)
          return;
        try {
          action(*player);
        } catch (const winrt::hresult_error &error) {
          player->Failed(static_cast<int32_t>(error.code()),
                         winrt::to_string(error.message()), player->index_);
        }
      });
    };
  }

  void WatchMedia() {
    const auto dispatch = Dispatch();
    const auto refresh = [dispatch](const auto &, const auto &) {
      dispatch([](AudioPlayer &player) { player.Refresh(); });
    };
    const auto session = mediaPlayer.PlaybackSession();
    session.PlaybackStateChanged(refresh);
    session.NaturalDurationChanged(refresh);
    session.BufferedRangesChanged(refresh);
    session.PositionChanged([dispatch](const auto &, const auto &) {
      dispatch([](AudioPlayer &player) {
        if (player.playback_start_ ||
            player.loop_mode_ == api::RepeatMode::kOne)
          player.Refresh();
      });
    });
    session.SeekCompleted([dispatch](const auto &, const auto &) {
      dispatch([](AudioPlayer &player) { player.SeekCompleted(); });
    });
    mediaPlayer.MediaOpened(refresh);
    mediaPlaybackList.ItemOpened([dispatch](const auto &, const auto &args) {
      dispatch([item = args.Item()](AudioPlayer &player) {
        if (const auto index = player.FindItem(item)) {
          auto &entry = player.entries_[*index];
          entry.opened = true;
          entry.failure.reset();
          player.Refresh();
        }
      });
    });
    mediaPlayer.MediaEnded([dispatch](const auto &, const auto &) {
      dispatch([](AudioPlayer &player) { player.Ended(); });
    });
    mediaPlaybackList.CurrentItemChanged([dispatch](const auto &,
                                                    const auto &args) {
      const auto reason = args.Reason();
      auto failed = reason == MediaPlaybackItemChangedReason::Error
                        ? args.OldItem()
                        : nullptr;
      const bool ended = !args.NewItem() &&
                         reason == MediaPlaybackItemChangedReason::EndOfStream;
      dispatch([ended, failed = std::move(failed)](AudioPlayer &player) {
        if (ended)
          return player.Ended();
        if (failed) {
          if (const auto index = player.FindItem(failed)) {
            const auto &entry = player.entries_[*index];
            player.error_transition_item_ = entry.id;
            if (entry.failure) {
              return player.Failed(entry.failure->first, entry.failure->second,
                                   index);
            }
          }
        }
        player.Refresh();
      });
    });
    mediaPlaybackList.ItemFailed([dispatch](const auto &, const auto &args) {
      auto item = args.Item();
      const auto error = args.Error();
      const auto code = static_cast<int32_t>(error.ErrorCode());
      auto message = winrt::to_string(
          winrt::hresult_error(error.ExtendedError()).message());
      dispatch([item = std::move(item), code,
                message = std::move(message)](AudioPlayer &player) {
        const auto index = player.FindItem(item);
        if (index)
          player.ItemFailed(*index, code, message);
      });
    });
    mediaPlayer.MediaFailed([dispatch](const auto &, const auto &args) {
      const auto code = static_cast<int32_t>(args.Error());
      auto message = winrt::to_string(args.ErrorMessage());
      dispatch([code, message = std::move(message)](AudioPlayer &player) {
        player.Failed(code, message, player.index_);
      });
    });
  }

  void CloseMedia() {
    ++generation_;
    playback_start_.reset();
    reported_seek_.reset();
    error_transition_item_.reset();
    resume_after_seek_ = false;
    end_after_seek_ = false;
    clip_offset_.reset();
    if (mediaPlayer) {
      try {
        mediaPlayer.Close();
      } catch (const winrt::hresult_error &) {
        // The projections still release their references on destruction.
      }
    }
    mediaPlayer = nullptr;
    mediaPlaybackList = nullptr;
  }

  std::vector<Entry> ReadEntries(const api::Playlist &playlist) const {
    std::unordered_map<int64_t, const Entry *> old;
    for (const auto &entry : entries_)
      old.emplace(entry.id, &entry);
    std::vector<Entry> entries;
    entries.reserve(playlist.items().size());
    for (const auto &value : playlist.items()) {
      const auto &item = std::any_cast<const api::Track &>(
          std::get<flutter::CustomEncodableValue>(value));
      const auto id = item.id();
      const auto found = old.find(id);
      entries.push_back(found == old.end()
                            ? createMediaPlaybackItem(item, peak_bitrate_)
                            : *found->second);
    }
    return entries;
  }

  static std::vector<uint32_t> ReadOrder(const api::Playlist &playlist,
                                         size_t count) {
    const auto &values = playlist.shuffle_order();
    if (values.size() != count)
      throw std::invalid_argument("Invalid shuffle order.");
    std::vector<uint32_t> order;
    std::vector<bool> seen(count);
    order.reserve(count);
    for (const auto index : values) {
      if (index < 0 || static_cast<size_t>(index) >= count ||
          seen[static_cast<size_t>(index)])
        throw std::invalid_argument("Invalid shuffle index.");
      seen[static_cast<size_t>(index)] = true;
      order.push_back(static_cast<uint32_t>(index));
    }
    return order;
  }

  void OpenPlaylist(const api::Playlist &playlist, int64_t index,
                    int64_t position, Completion result) {
    Abort(load_result_);
    Abort(seek_result_);
    Abort(queued_seek_result_);
    CloseMedia();
    entries_.clear();
    order_.clear();
    index_.reset();
    target_.reset();
    duration_.reset();
    position_ = 0;
    buffered_ = 0;
    failed_ = false;
    load_result_ = std::move(result);
    CatchPlaybackError([&] { OpenMedia(playlist, index, position); },
                       [&](int32_t code, const std::string &message) {
                         CloseMedia();
                         entries_.clear();
                         order_.clear();
                         Failed(code, message, index_);
                       });
  }

  void OpenMedia(const api::Playlist &playlist, int64_t requested,
                 int64_t position) {
    auto entries = ReadEntries(playlist);
    auto order = ReadOrder(playlist, entries.size());
    if (!entries.empty() &&
        (requested < 0 || static_cast<size_t>(requested) >= entries.size()))
      throw std::invalid_argument("Initial index is outside the playlist.");
    entries_ = std::move(entries);
    order_ = std::move(order);
    if (entries_.empty()) {
      state_ = State::kIdle;
      broadcastPlaybackEvent();
      Complete(load_result_);
      Complete(play_result_);
      return;
    }

    index_ = static_cast<uint32_t>(requested);
    target_ = entries_[*index_].id;
    target_position_ = position;
    position_ = position;
    state_ = State::kLoading;
    broadcastPlaybackEvent();

    mediaPlaybackList = MediaPlaybackList();
    mediaPlaybackList.MaxPlayedItemsToKeepOpen(2);
    const auto items = mediaPlaybackList.Items();
    for (const auto &entry : entries_)
      items.Append(entry.item);
    setShuffleOrder();
    mediaPlaybackList.StartingItem(entries_[*index_].item);

    mediaPlayer = MediaPlayer();
    mediaPlayer.CommandManager().IsEnabled(false);
    mediaPlayer.Volume(volume_);
    ApplyLoop();
    WatchMedia();
    mediaPlayer.Source(mediaPlaybackList);
  }

  void StartSeek(const api::SeekTarget &target, Completion &result) {
    if (entries_.empty())
      return Complete(result);
    const auto requested = target.index()
                               ? *target.index()
                               : static_cast<int64_t>(index_.value_or(0));
    if (requested < 0 || static_cast<size_t>(requested) >= entries_.size()) {
      throw std::invalid_argument("Seek index is outside the playlist.");
    }
    const auto index = static_cast<uint32_t>(requested);
    if (result && reported_seek_) {
      Abort(queued_seek_result_);
      queued_seek_ = target;
      queued_seek_result_ = std::exchange(result, {});
      return;
    }
    playback_start_.reset();
    Abort(seek_result_);
    seek_result_ = std::exchange(result, {});
    const auto current = CurrentIndex();
    const bool changing = current != index || failed_;
    const auto position = target.position_us()
                              ? std::optional(*target.position_us())
                              : std::nullopt;
    if (!changing && !target_ && ReadyToSeek()) {
      const bool resume = state_ == State::kCompleted;
      if (resume)
        state_ = State::kReady;
      seekToPosition(position);
      resume_after_seek_ = resume;
      Refresh(true);
      return;
    }

    failed_ = false;
    target_ = entries_[index].id;
    target_position_ = position;
    reported_seek_.reset();
    clip_offset_.reset();
    index_ = index;
    state_ = load_result_ ? State::kLoading : State::kBuffering;
    position_ = position.value_or(0);
    duration_ = std::nullopt;
    buffered_ = 0;
    broadcastPlaybackEvent();
    if (changing)
      mediaPlaybackList.MoveTo(index);
    Refresh();
  }

  void SeekCompleted() {
    const bool reached_end = std::exchange(end_after_seek_, false);
    reported_seek_.reset();
    Refresh(true);
    if (!queued_seek_result_) {
      if (reached_end)
        Ended();
      return;
    }
    auto pending = std::exchange(queued_seek_result_, {});
    Seek(queued_seek_, std::move(pending));
  }

  bool ReadyToSeek() const {
    using NativeState = MediaPlaybackState;
    const auto state = mediaPlayer.PlaybackSession().PlaybackState();
    return state == NativeState::Paused || state == NativeState::Playing;
  }

  void seekToPosition(std::optional<int64_t> position) {
    const auto session = mediaPlayer.PlaybackSession();
    if (!session.CanSeek() || !index_)
      return;
    const auto offset = ClipOffset();
    auto destination = TimeSpan::max();
    if (position) {
      destination =
          offset + std::min(TimeSpan::max() - offset,
                            ToTimeSpan(std::min(
                                *position, duration_.value_or(*position))));
    } else if (duration_) {
      destination = offset + ToTimeSpan(*duration_);
    } else {
      const auto ranges = session.GetSeekableRanges();
      if (ranges.Size() == 0)
        return;
      destination = ranges.GetAt(ranges.Size() - 1).End;
    }
    if (session.Position() != destination) {
      session.Position(destination);
      reported_seek_ = std::max<int64_t>(0, Micros(destination - offset));
    }
  }

  std::optional<uint32_t> CurrentIndex() const {
    const auto current = mediaPlaybackList.CurrentItemIndex();
    return current < entries_.size() ? std::optional(current) : std::nullopt;
  }

  std::optional<uint32_t> FindItem(const MediaPlaybackItem &item) const {
    const auto found =
        std::find_if(entries_.begin(), entries_.end(),
                     [&](const Entry &entry) { return entry.item == item; });
    if (found == entries_.end())
      return std::nullopt;
    return static_cast<uint32_t>(found - entries_.begin());
  }

  TimeSpan ClipOffset() {
    const auto start = entries_[*index_].start;
    if (start == TimeSpan::zero())
      return start;
    if (!clip_offset_) {
      const auto position = mediaPlayer.PlaybackSession().Position();
      clip_offset_ = position >= start ? start : TimeSpan::zero();
    }
    return *clip_offset_;
  }

  void StartPlayback() {
    const auto session = mediaPlayer.PlaybackSession();
    const auto current = CurrentIndex();
    if (current && session.PlaybackState() == MediaPlaybackState::Paused &&
        session.CanSeek()) {
      const auto start = session.Position();
      if (start > TimeSpan::zero())
        playback_start_.emplace(entries_[*current].id, start);
    }
    mediaPlayer.Play();
  }

  // WinRT can confirm a seek while paused, then start its render clock at zero.
  // Check the first advancing timestamp of this item and restore the native
  // position once if playback started behind the confirmed seek.
  void CheckPlaybackStart(const MediaPlaybackSession &session,
                          const Entry &entry, TimeSpan position,
                          TimeSpan clip_offset) {
    if (!playback_start_)
      return;
    const auto [item, start] = *playback_start_;
    if (item != entry.id) {
      playback_start_.reset();
      return;
    }
    const auto state = session.PlaybackState();
    const bool just_paused = !playing_ && state == MediaPlaybackState::Paused;
    if (position == start ||
        (state != MediaPlaybackState::Playing && !just_paused))
      return;
    playback_start_.reset();
    if (position < start && session.CanSeek()) {
      session.Position(start);
      reported_seek_ = std::max<int64_t>(0, Micros(start - clip_offset));
    }
  }

  void ReadTimeline() {
    const auto session = mediaPlayer.PlaybackSession();
    const auto &entry = entries_[*index_];
    const auto offset = ClipOffset();
    const auto natural = entry.item.Source().Duration();
    const auto native_duration = session.NaturalDuration();
    auto length =
        natural ? natural.Value() - entry.start : native_duration - offset;
    if (entry.end) {
      const auto limit = *entry.end - entry.start;
      length = length > TimeSpan::zero() ? std::min(length, limit) : limit;
    }
    duration_ = length > TimeSpan::zero() && native_duration != TimeSpan::max()
                    ? std::optional(Micros(length))
                    : std::nullopt;
    const auto position = session.Position();
    CheckPlaybackStart(session, entry, position, offset);
    position_ = reported_seek_.value_or(
        std::max<int64_t>(0, Micros(position - offset)));
    if (duration_)
      position_ = std::min(position_, *duration_);

    buffered_ = position_;
    if (entry.local && duration_) {
      buffered_ = *duration_;
      return;
    }
    try {
      for (const auto &range : session.GetBufferedRanges()) {
        if (range.Start <= position && range.End >= position) {
          buffered_ = std::max(buffered_, Micros(range.End - offset));
        }
      }
    } catch (const winrt::hresult_error &) {
      // Some sources do not expose buffered ranges.
    }
    if (duration_)
      buffered_ = std::min(buffered_, *duration_);
  }

  void Refresh(bool force = false) {
    if (!mediaPlayer || failed_ || state_ == State::kCompleted)
      return;
    const auto old_state = state_;
    const auto old_index = index_;
    const auto old_duration = duration_;
    const auto old_buffered = buffered_;
    const auto old_position = position_;

    const auto current = CurrentIndex();
    if (!current || (target_ && entries_[*current].id != *target_))
      return;
    index_ = current;
    if (index_ != old_index) {
      reported_seek_.reset();
      clip_offset_.reset();
    }
    const auto session = mediaPlayer.PlaybackSession();
    const auto native = session.PlaybackState();
    using NativeState = MediaPlaybackState;
    if (native == NativeState::None || native == NativeState::Opening) {
      if (!load_result_)
        state_ = State::kBuffering;
      if (index_ != old_index) {
        position_ = 0;
        duration_ = std::nullopt;
        buffered_ = 0;
      }
    } else if (native == NativeState::Buffering && !entries_[*current].opened) {
      state_ = load_result_ ? State::kLoading : State::kBuffering;
      if (!target_ && index_ == old_index)
        ReadTimeline();
    } else {
      state_ =
          native == NativeState::Buffering ? State::kBuffering : State::kReady;
      ReadTimeline();
      if (target_) {
        if (!load_result_ || target_position_.value_or(0) > 0) {
          seekToPosition(target_position_);
          ReadTimeline();
        }
        target_.reset();
        if (session.PlaybackRate() != speed_)
          session.PlaybackRate(speed_);
        resume_after_seek_ = true;
        force = true;
      }
    }
    if (force || old_state != state_ || old_index != index_ ||
        (loop_mode_ == api::RepeatMode::kOne && position_ < old_position) ||
        old_duration != duration_ || old_buffered != buffered_) {
      broadcastPlaybackEvent();
    }
    if (!target_ && !reported_seek_) {
      if (resume_after_seek_) {
        resume_after_seek_ = false;
        if (playing_)
          StartPlayback();
      }
      Complete(load_result_);
      Complete(seek_result_);
    }
  }

  void Ended() {
    if (!mediaPlayer || target_ || failed_ || !index_ ||
        loop_mode_ != api::RepeatMode::kOff || state_ == State::kCompleted)
      return;
    const auto last =
        shuffle_ ? order_.back() : static_cast<uint32_t>(entries_.size() - 1);
    if (index_ != last)
      return;
    if (reported_seek_) {
      end_after_seek_ = true;
      return;
    }
    position_ = duration_.value_or(position_);
    buffered_ = std::max(buffered_, position_);
    playback_start_.reset();
    state_ = State::kCompleted;
    broadcastPlaybackEvent();
    Complete(play_result_);
  }

  void ApplyLoop() {
    if (mediaPlayer)
      mediaPlayer.IsLoopingEnabled(loop_mode_ == api::RepeatMode::kOne);
    if (mediaPlaybackList)
      mediaPlaybackList.AutoRepeatEnabled(loop_mode_ == api::RepeatMode::kAll);
  }

  void setShuffleOrder() {
    if (!mediaPlaybackList)
      return;
    if (mediaPlaybackList.ShuffleEnabled() != shuffle_)
      mediaPlaybackList.ShuffleEnabled(shuffle_);
    if (shuffle_ && !order_.empty()) {
      std::vector<MediaPlaybackItem> items;
      for (const auto index : order_)
        items.push_back(entries_[index].item);
      mediaPlaybackList.SetShuffledItems(std::move(items));
    }
  }

  void ReloadEditedPlaylist(const api::Playlist &playlist, uint32_t index,
                            int64_t position, Completion &result) {
    // Both the original load and this edit wait for the replacement to open.
    auto previous = std::exchange(load_result_, {});
    auto edit = std::exchange(result, {});
    OpenPlaylist(playlist, index, position,
                 [previous = std::move(previous),
                  edit = std::move(edit)](auto error) mutable {
                   Complete(previous, error);
                   Complete(edit, error);
                 });
  }

  void UpdatePlaylist(const api::Playlist &playlist, Completion &result) {
    if (!mediaPlaybackList) {
      if (!playlist.items().empty())
        OpenPlaylist(playlist, 0, 0, std::exchange(result, {}));
      return;
    }
    auto entries = ReadEntries(playlist);
    auto order = ReadOrder(playlist, entries.size());
    if (entries.empty()) {
      Abort(load_result_);
      Abort(seek_result_);
      Abort(queued_seek_result_);
      Complete(play_result_);
      CloseMedia();
      entries_.clear();
      order_.clear();
      index_.reset();
      target_.reset();
      state_ = State::kIdle;
      duration_.reset();
      position_ = 0;
      buffered_ = 0;
      broadcastPlaybackEvent();
      return;
    }

    auto active = target_ ? index_ : CurrentIndex();
    if (!active)
      active = index_;
    const auto current = active && *active < entries_.size()
                             ? std::optional(entries_[*active].id)
                             : std::nullopt;
    std::optional<uint32_t> anchor;
    std::unordered_set<int64_t> retained;
    std::vector<MediaPlaybackItem> desired;
    desired.reserve(entries.size());
    for (size_t i = 0; i < entries.size(); ++i) {
      retained.insert(entries[i].id);
      desired.push_back(entries[i].item);
      if (current == entries[i].id)
        anchor = static_cast<uint32_t>(i);
    }

    size_t removed_before_current = 0;
    for (size_t i = 0; active && i < *active; ++i) {
      if (!retained.count(entries_[i].id))
        ++removed_before_current;
    }
    const auto next_index = std::min(
        active.value_or(0) - removed_before_current, entries.size() - 1);
    const bool settled = active == index_ && !target_ && !reported_seek_ &&
                         !failed_ && state_ != State::kCompleted &&
                         ReadyToSeek();
    if (anchor && settled)
      ReadTimeline();
    const auto previous_position =
        target_ ? target_position_.value_or(0) : position_;
    // WinRT can asynchronously restart a retained item when its index changes.
    // Reopen it at the saved position before acknowledging the edit.
    if (anchor && anchor != active && settled && previous_position > 0) {
      ReloadEditedPlaylist(playlist, *anchor, previous_position, result);
      return;
    }
    try {
      const auto items = mediaPlaybackList.Items();
      for (uint32_t i = items.Size(); i > 0; --i) {
        if (!retained.count(entries_[i - 1].id))
          items.RemoveAt(i - 1);
      }
      ReorderPlaylist(items, desired, anchor);
      entries_ = std::move(entries);
      order_ = std::move(order);
      setShuffleOrder();
    } catch (const winrt::hresult_error &) {
      // A partially edited native list can no longer be indexed by entries_.
      ReloadEditedPlaylist(playlist,
                           anchor.value_or(static_cast<uint32_t>(next_index)),
                           anchor ? previous_position : int64_t{0}, result);
      return;
    }

    if (anchor) {
      index_ = anchor;
      Refresh(true);
      if (state_ == State::kCompleted || failed_)
        broadcastPlaybackEvent();
    } else {
      api::SeekTarget next;
      next.set_index(static_cast<int64_t>(next_index));
      next.set_position_us(int64_t{0});
      Seek(next, std::exchange(result, {}));
    }
  }

  void ItemFailed(uint32_t index, int32_t code, const std::string &message) {
    auto &entry = entries_[index];
    entry.failure.emplace(code, message);
    if (index == index_ || entry.id == target_ ||
        entry.id == error_transition_item_) {
      Failed(code, message, index);
      return;
    }
  }

  void Failed(int32_t code, const std::string &message,
              std::optional<uint32_t> index) {
    if (failed_)
      return;
    if (mediaPlayer) {
      try {
        mediaPlayer.Pause();
      } catch (const winrt::hresult_error &) {
        // Keep the original playback error.
      }
    }
    playback_start_.reset();
    failed_ = true;
    target_.reset();
    reported_seek_.reset();
    resume_after_seek_ = false;
    end_after_seek_ = false;
    index_ = index;
    state_ = State::kIdle;
    broadcastPlaybackEvent(code, message);
    const auto error = PlaybackError(code, message);
    Complete(load_result_, error);
    Complete(seek_result_, error);
    Complete(queued_seek_result_, error);
    Complete(play_result_);
  }

  void broadcastPlaybackEvent(std::optional<int32_t> code = {},
                              const std::string &message = "") {
    if (!listening_)
      return;
    const auto now = std::chrono::duration_cast<std::chrono::milliseconds>(
                         std::chrono::system_clock::now().time_since_epoch())
                         .count();
    api::PlaybackEvent event(state_, now, position_, buffered_);
    if (duration_)
      event.set_duration_us(*duration_);
    if (index_)
      event.set_current_index(*index_);
    if (code) {
      event.set_error_code(*code);
      event.set_error_message(message);
    }
    events_.PlaybackChanged(event, [] {}, [](const api::FlutterError &) {});
  }

  const std::string id_;
  flutter::BinaryMessenger *messenger_;
  api::PlayerEvents events_;
  bool listening_ = false;
  bool disposed_ = false;
  std::shared_ptr<PlatformThreadDispatcher> dispatcher_;
  uint64_t generation_ = 0;

  MediaPlayer mediaPlayer{nullptr};
  MediaPlaybackList mediaPlaybackList{nullptr};
  std::vector<Entry> entries_;
  std::vector<uint32_t> order_;
  std::optional<uint32_t> index_;
  std::optional<int64_t> target_;
  std::optional<int64_t> error_transition_item_;
  std::optional<int64_t> target_position_;
  std::optional<int64_t> reported_seek_;
  std::optional<std::pair<int64_t, TimeSpan>> playback_start_;
  std::optional<TimeSpan> clip_offset_;
  Completion load_result_;
  Completion seek_result_;
  api::SeekTarget queued_seek_;
  Completion queued_seek_result_;
  Completion play_result_;

  State state_ = State::kIdle;
  std::optional<int64_t> duration_;
  int64_t position_ = 0;
  int64_t buffered_ = 0;
  double volume_ = 1.0;
  std::optional<uint32_t> peak_bitrate_;
  double speed_ = 1.0;
  api::RepeatMode loop_mode_ = api::RepeatMode::kOff;
  bool shuffle_ = false;
  bool playing_ = false;
  bool resume_after_seek_ = false;
  bool end_after_seek_ = false;
  bool failed_ = false;
};

} // namespace musaic_audio
