import 'dart:io';
import 'package:extrt_compiler/extrt_compiler.dart' as core;
import 'package:musaic_extension_api/configuration.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'config_reader.dart';
export 'config_reader.dart' show readConfig;

typedef ExtensionSources = core.ExtensionSources<MusicCapability>;

const _capabilityMethods = {
  'search': MusicCapability.search,
  'searchPage': MusicCapability.pagedSearch,
  'resolve': MusicCapability.playback,
  'queryAlbums': MusicCapability.albums,
  'queryArtists': MusicCapability.artists,
  'queryPlaylists': MusicCapability.playlists,
  'queryArtwork': MusicCapability.artwork,
  'queryTracks': MusicCapability.tracks,
  'currentUser': MusicCapability.authentication,
};

Future<ExtensionSources> analyzeExtension(
  Directory dir, {
  String? libraryImport,
  Future<Map<String, Map<String, String>>> Function()? loadLibraries,
}) => core.analyzeSources(
  dir,
  format: musaicFormat,
  sdkImport: publicSdk,
  capabilityEnum: 'MusicCapability',
  lifecycleInterface: 'MusicSourceExtension',
  capabilityMethods: _capabilityMethods,
  generateDispatch: _musicDispatch,
  sdkLibraries: [
    publicSdk,
    'package:musaic_extension_sdk/context.dart',
    'package:musaic_extension_api/musaic_extension_api.dart',
    'package:musaic_extension_api/music.dart',
    'package:musaic_extension_api/storage.dart',
    'package:musaic_extension_api/playlist.dart',
    'package:musaic_extension_api/canvas.dart',
    'package:musaic_extension_api/catalog.dart',
    'package:musaic_extension_api/configuration.dart',
  ],
  bridgeImport: 'package:musaic_extension_sdk/src/bridge.dart',
  libraryImport: libraryImport,
  loadLibraries: loadLibraries,
);

List<String> _musicDispatch(
  ExtensionConfig config,
  Set<MusicCapability> implementations,
) {
  final calls = <String>[];
  final declared = config.capabilities.toSet();
  if (!declared.containsAll(implementations) ||
      !implementations.containsAll(declared) ||
      declared.contains(MusicCapability.pagedSearch) &&
          !declared.contains(MusicCapability.search)) {
    throw const FormatException(
      'Capability declaration does not match exported methods',
    );
  }
  if (declared.contains(MusicCapability.search))
    calls.add(
      "case 'search': return (await (instance as SearchCapability).search(value as String)).toWire();",
    );
  if (declared.contains(MusicCapability.pagedSearch))
    calls.add(
      "case 'searchPage': return (await (instance as PagedSearchCapability).searchPage(SearchPageRequest.fromWire(value))).toWire();",
    );
  if (declared.contains(MusicCapability.playback))
    calls.add(
      "case 'resolve': return (await (instance as PlaybackCapability).resolve(ResourceId.fromWire('${config.id}',MusicResourceKind.track,value))).toWire();",
    );
  for (final (capability, type, kind) in [
    (MusicCapability.albums, 'Albums', 'album'),
    (MusicCapability.artists, 'Artists', 'artist'),
    (MusicCapability.playlists, 'Playlists', 'playlist'),
    (MusicCapability.artwork, 'Artwork', 'artwork'),
    (MusicCapability.tracks, 'Tracks', 'track'),
  ]) {
    if (declared.contains(capability)) {
      calls.add(
        "case 'query$type': return catalogPageToWire(await (instance as ${type}Capability).query$type(CatalogQuery.fromWire('${config.id}',MusicResourceKind.$kind,value)));",
      );
    }
  }
  if (declared.contains(MusicCapability.authentication)) {
    calls.add(
      "case 'currentUser': return (await (instance as AccountCapability).currentUser()).toWire();",
    );
  }
  return calls;
}
