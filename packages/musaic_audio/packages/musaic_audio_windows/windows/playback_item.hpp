#pragma once

// Forked from bdlukaa/just_audio_windows at
// 82314554ca96a1b872e8388a8c9e951366ccb399. Copyright (c) 2022 Bruno D'Luka and
// the project contributors. See LICENSE.

#include "adaptive_source.hpp"
#include "audio_player_messages.g.h"
#include "uri_utils.hpp"

#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <chrono>
#include <limits>
#include <stdexcept>

namespace musaic_audio {
namespace api = ::musaic_audio_windows;
using winrt::Windows::Foundation::TimeSpan;
using winrt::Windows::Foundation::Uri;
using winrt::Windows::Media::Core::MediaSource;
using winrt::Windows::Media::Playback::MediaPlaybackItem;

inline TimeSpan ToTimeSpan(int64_t micros) {
  return std::chrono::microseconds(
      std::clamp<int64_t>(micros, 0, std::numeric_limits<int64_t>::max() / 10));
}

inline int64_t Micros(TimeSpan time) {
  return std::chrono::duration_cast<std::chrono::microseconds>(time).count();
}

struct Entry {
  int64_t id;
  MediaPlaybackItem item;
  TimeSpan start;
  std::optional<TimeSpan> end;
  bool local = false;
  std::shared_ptr<AdaptiveSourceSettings> adaptive;
  bool opened = false;
  std::optional<std::pair<int32_t, std::string>> failure = std::nullopt;
};

inline winrt::fire_and_forget
BindLocalFile(winrt::Windows::Media::Core::MediaBindingEventArgs args,
              winrt::hstring path) {
  try {
    const auto deferral = args.GetDeferral();
    try {
      const auto operation =
          winrt::Windows::Storage::StorageFile::GetFileFromPathAsync(path);
      const auto canceled =
          args.Canceled(winrt::auto_revoke,
                        [operation](auto &&, auto &&) { operation.Cancel(); });
      args.SetStorageFile(co_await operation);
    } catch (const winrt::hresult_error &) {
      // The playback list reports an item error for an unresolved binding.
    }
    deferral.Complete();
  } catch (const winrt::hresult_error &) {
    // WinRT can cancel the binding when an item is removed.
  }
}

inline MediaSource
createMediaSource(const api::Track &source, bool &local,
                  const std::shared_ptr<AdaptiveSourceSettings> &adaptive) {
  const auto *path = source.file_path();
  local = path != nullptr;
  if (local) {
    winrt::Windows::Media::Core::MediaBinder binder;
    binder.Binding(
        [path = winrt::to_hstring(*path)](auto &&, const auto &args) {
          BindLocalFile(args, path);
        });
    return MediaSource::CreateFromMediaBinder(binder);
  }

  const auto *address = source.uri();
  if (!address)
    throw std::invalid_argument("This audio source is unavailable on Windows.");
  const Uri uri(winrt::to_hstring(EncodeSpacesInUri(*address)));
  if (uri.SchemeName() != L"http" && uri.SchemeName() != L"https") {
    throw std::invalid_argument("Unsupported Windows media URL scheme.");
  }
  const auto *headers = source.headers();
  if (adaptive) {
    RequestHeaders request_headers;
    if (headers) {
      for (const auto &[key, value] : *headers) {
        request_headers.emplace_back(
            winrt::to_hstring(std::get<std::string>(key)),
            winrt::to_hstring(std::get<std::string>(value)));
      }
    }
    return CreateAdaptiveSource(uri, std::move(request_headers), adaptive);
  }
  if (headers && !headers->empty()) {
    throw std::invalid_argument(
        "Windows request headers require the Dart HTTP proxy.");
  }

  return MediaSource::CreateFromUri(uri);
}

inline Entry createMediaPlaybackItem(const api::Track &track,
                                     std::optional<uint32_t> peak) {
  const auto id = track.id();
  const auto start = ToTimeSpan(track.start_us() ? *track.start_us() : 0);
  const auto end_us = track.end_us();
  const auto end = end_us ? std::optional(ToTimeSpan(*end_us)) : std::nullopt;
  if (end && *end <= start) {
    throw std::invalid_argument("The clip end must be later than its start.");
  }
  auto adaptive = track.adaptive()
                      ? std::make_shared<AdaptiveSourceSettings>(peak)
                      : nullptr;
  bool local = false;
  const auto source = createMediaSource(track, local, adaptive);
  if (end)
    return {id,    MediaPlaybackItem(source, start, *end - start),
            start, end,
            local, std::move(adaptive)};
  if (start != TimeSpan::zero()) {
    return {id,    MediaPlaybackItem(source, start),
            start, end,
            local, std::move(adaptive)};
  }
  return {id,    MediaPlaybackItem(source), start, end,
          local, std::move(adaptive)};
}

} // namespace musaic_audio
