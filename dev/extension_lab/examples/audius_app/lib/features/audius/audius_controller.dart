import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime/file_music_source_storage.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';
import 'package:path_provider/path_provider.dart';

import 'downloading_audio_source.dart';

class AudiusController extends ChangeNotifier {
  AudiusController({
    this.transport,
    Future<Directory> Function()? documentsDirectory,
  }) : _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory;
  final NetworkTransport? transport;
  final Future<Directory> Function() _documentsDirectory;
  final player = AudioPlayer();
  final _runtime = FlutterEvalRuntime(timeout: const Duration(seconds: 20));
  ExtensionInstance? _instance;
  ExtensionHost? _host;
  Future<Directory>? _audioDirectory;
  final _playOperations = <Future<void>>{};
  DownloadingAudioSource? _source;
  int get downloadedAudioBytes => _source?.downloadedBytes ?? 0;
  int? get audioContentLength => _source?.contentLength;
  Future<void> Function()? _retry;
  Future<void> retry() async {
    await _retry?.call();
  }

  bool _closed = false;
  int _loadId = 0, _searchId = 0, _playId = 0;
  String query = '', origin = '', error = '';
  bool loadingExtension = false,
      loadingPage = false,
      preparingAudio = false,
      hasSearched = false;
  Future<SearchResult>? _activeSearch;
  String? cursor;
  Track? current;
  List<Track> tracks = [];
  ExtensionConfig? get config => _instance?.config;
  bool granted(int index) => _host?.network.isGranted(index) ?? false;
  bool get catalogGranted => _permitted(api: true);
  bool get mediaGranted => _permitted(api: false);
  bool _permitted({required bool api}) {
    final rules = config?.permissions ?? [];
    final indexes = [
      for (var i = 0; i < rules.length; i++)
        if ((rules[i].origin == 'https://api.audius.co') == api) i,
    ];
    return indexes.isNotEmpty && indexes.every(granted);
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  Future<void> reload() async {
    final generation = ++_loadId;
    loadingExtension = true;
    error = '';
    _changed();
    ExtensionInstance? candidate;
    try {
      await _runtime.initialize();
      final documents = await _documentsDirectory();
      final file = File.fromUri(documents.uri.resolve('audius.musaic'));
      final public = SimplePublicKey(
        base64Decode((await rootBundle.loadString('assets/trust.pub')).trim()),
        type: KeyPairType.ed25519,
      );
      final external = await file.exists();
      final artifact = external
          ? await ExtensionArtifact.read(file, public)
          : await ExtensionArtifact.verify(
              Uint8List.sublistView(
                await rootBundle.load('assets/audius.musaic'),
              ),
              public,
            );
      if (artifact.config.id != 'audius' ||
          !artifact.config.capabilities.contains(MusicCapability.search) ||
          !artifact.config.capabilities.contains(MusicCapability.pagedSearch) ||
          !artifact.config.capabilities.contains(MusicCapability.playback))
        throw const FormatException('Incompatible Audius extension');
      final host = ExtensionHost(
        artifact,
        logger: (_, _) {},
        openStorage: (scope) => FileMusicSourceStorage(_documentsDirectory, scope),
        transport: transport,
      );
      candidate = await _runtime.load(artifact, host);
      if (_closed || generation != _loadId) return;
      final previous = _instance;
      _instance = candidate;
      candidate = null;
      _host = host;
      origin = external ? '文档目录' : '随附示例';
      _resetList();
      await stop();
      if (previous != null) await previous.dispose();
    } catch (e) {
      if (generation == _loadId) {
        _retry = reload;
        error = '扩展加载失败。请检查文件、公钥及版本。';
      }
    } finally {
      if (candidate != null) await candidate.dispose();
      if (generation == _loadId) {
        loadingExtension = false;
        _changed();
      }
    }
  }

  Future<void> authorize(Set<int> selection) async {
    final host = _host;
    if (host == null) return;
    final revoked = host.artifact.config.permissions.indexed.any(
      (rule) => granted(rule.$1) && !selection.contains(rule.$1),
    );
    // 先使旧的播放回调失效，主动撤权不会被显示为下载故障。
    final stopping = revoked ? stop() : null;
    for (var i = 0; i < host.artifact.config.permissions.length; i++) {
      if (selection.contains(i)) {
        if (!granted(i)) host.network.grant(i);
      } else if (granted(i)) {
        host.network.revoke(i);
      }
    }
    if (!catalogGranted) _resetList();
    if (stopping != null) await stopping;
    _changed();
    if (catalogGranted && !hasSearched && !loadingPage) await search(query);
  }

  void _resetList() {
    _searchId++;
    _activeSearch = null;
    tracks = [];
    cursor = null;
    loadingPage = false;
    hasSearched = false;
  }

  Future<void> search(String text, {bool more = false}) async {
    final instance = _instance;
    if (instance == null ||
        !catalogGranted ||
        more && (loadingPage || cursor == null))
      return;
    final generation = ++_searchId;
    if (!more) {
      query = text.trim();
      tracks = [];
      cursor = null;
      hasSearched = false;
    }
    loadingPage = true;
    error = '';
    _changed();
    final previous = _activeSearch;
    Future<SearchResult>? operation;
    try {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {
          /* 前一笔查询独立处理错误。 */
        }
        if (_closed || generation != _searchId) return;
      }
      operation = instance.searchMusicPage(
        SearchPageRequest(query, limit: 10, cursor: more ? cursor : null),
      );
      _activeSearch = operation;
      final page = await operation;
      if (_closed || generation != _searchId) return;
      final known = tracks.map((t) => t.ref.id).toSet();
      tracks = [
        ...tracks,
        ...page.tracks.items.where((t) => known.add(t.ref.id)),
      ];
      final next = page.tracks.nextCursor;
      cursor = more && next == cursor ? null : next;
      hasSearched = true;
    } catch (e) {
      if (generation == _searchId)
        error = _message(e, () => search(text, more: more));
    } finally {
      if (identical(_activeSearch, operation)) _activeSearch = null;
      if (generation == _searchId) {
        loadingPage = false;
        _changed();
      }
    }
  }

  Future<void> playTrack(Track track) {
    if (_closed) return Future.value();
    final operation = _playTrack(track);
    _playOperations.add(operation);
    return operation.whenComplete(() => _playOperations.remove(operation));
  }

  Future<Directory> _createAudioDirectory() async {
    final base = await getTemporaryDirectory();
    await base.create(recursive: true);
    return base.createTemp('audius-session-');
  }

  Future<void> _playTrack(Track track) async {
    final host = _host, instance = _instance;
    if (host == null ||
        instance == null ||
        !catalogGranted ||
        !mediaGranted ||
        track.extra['playable'] != true)
      return;
    if (preparingAudio && current?.ref.id == track.ref.id) return;
    if (current?.ref.id == track.ref.id && _source != null) {
      try {
        if (player.playing &&
            player.processingState != ProcessingState.completed) {
          await player.pause();
        } else {
          if (player.processingState == ProcessingState.completed)
            await player.seek(Duration.zero);
          _play(_playId);
        }
      } catch (e) {
        error = _message(e, () => playTrack(track));
      }
      _changed();
      return;
    }
    final generation = ++_playId;
    final previous = _source;
    _source = null;
    current = track;
    preparingAudio = true;
    error = '';
    _changed();
    try {
      await Future.wait([
        player.stop(),
        if (previous != null) previous.close(),
      ]);
      if (generation != _playId) return;
      final resource = await instance.resolveTrack(track.ref);
      if (generation != _playId) return;
      final temp = await (_audioDirectory ??= _createAudioDirectory()
          .catchError((Object e) {
            _audioDirectory = null;
            throw e;
          }));
      if (generation != _playId) return;
      final source = await DownloadingAudioSource.open(
        File.fromUri(temp.uri.resolve('$generation.mp3')),
        host.network,
        resource.url,
      );
      if (generation != _playId) {
        await source.close();
        return;
      }
      _source = source;
      unawaited(
        source.done.catchError((Object e) async {
          if (generation == _playId) {
            final message = _message(e, () => playTrack(track));
            await stop();
            if (generation + 1 == _playId) {
              error = message;
              _changed();
            }
          }
        }),
      );
      await player.setUrl(source.uri.toString());
      if (generation != _playId) return;
      _play(generation);
    } catch (e) {
      if (generation == _playId) {
        error = _message(e, () => playTrack(track));
        current = null;
        final failed = _source;
        _source = null;
        await failed?.close();
      }
    } finally {
      if (generation == _playId) {
        preparingAudio = false;
        _changed();
      }
    }
  }

  void _play(int generation) {
    final track = current!;
    unawaited(
      player.play().catchError((Object e) {
        if (generation == _playId) {
          error = _message(e, () => playTrack(track));
          _changed();
        }
      }),
    );
  }

  String _message(Object e, Future<void> Function() retry) {
    _retry = retry;
    final text = e.toString();
    if (kDebugMode) {
      final detail = text.replaceAll(RegExp(r'https?://[^\s]+'), '[URL]');
      debugPrint('Audius ${e.runtimeType}: ${detail.split("\n").first}');
    }
    if (e is FileSystemException) return '无法创建播放缓存，请检查可用空间和文件权限。';
    if (e is PlayerException) return '播放器无法解码这首曲目，请尝试其他歌曲。';
    if (text.contains('429')) return 'Audius 请求过于频繁，请稍后重试。';
    if (text.contains('denied') || text.contains('revoked'))
      return '网络权限不足，或音频节点未列入扩展声明。';
    if (text.contains('Invocation timed out') ||
        text.contains('Instance unloaded')) {
      _retry = reload;
      return '扩展会话已结束，请重新加载并授权。';
    }
    if (text.contains('unavailable') || text.contains('403'))
      return '这首曲目目前无法公开播放。';
    if (text.contains('too large')) return '音频超过本示例的 32 MiB 单曲上限。';
    if (text.contains('timed out') || text.contains('Timeout'))
      return '连接超时，请重试。';
    return '请求失败，请检查网络后重试。';
  }

  Future<void> stop() async {
    ++_playId;
    final previous = _source;
    _source = null;
    current = null;
    preparingAudio = false;
    _changed();
    await Future.wait([player.stop(), if (previous != null) previous.close()]);
  }

  Future<void> shutdown() async {
    if (_closed) return;
    _closed = true;
    _loadId++;
    _searchId++;
    await stop();
    await _runtime.dispose();
    await Future.wait(_playOperations.toList());
    await player.dispose();
    final dir = await _audioDirectory;
    if (dir != null && await dir.exists()) await dir.delete(recursive: true);
  }

  @override
  void dispose() {
    unawaited(shutdown());
    super.dispose();
  }
}
