import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:musaic_extension_api/playlist.dart';
import 'package:musaic_extension_api/music.dart';
import 'package:musaic_extension_api/storage.dart';
import 'package:musaic_extension_api/storage_scope.dart';
import 'artifact.dart';
import 'account.dart';
import 'network.dart';

class ExtensionHost {
  ExtensionHost(
    this.artifact, {
    required this.logger,
    NetworkTransport? transport,
    AccountTransport? accountTransport,
    this.account,
    this.openStorage,
    this.publishCanvas,
    this.removeCanvas,
  }) : network = ExtensionNetwork(
         artifact.config.permissions,
         transport: transport,
         accountTransport: accountTransport,
       ) {
    if (account != null &&
        (account!.sourceId != artifact.config.id ||
            !identical(account!.config, artifact.config.account))) {
      throw StateError('Mismatched extension account');
    }
  }
  final ExtensionArtifact artifact;
  final void Function(String id, String message) logger;
  final ExtensionNetwork network;
  final ExtensionAccount? account;
  final MusicSourceStorage Function(MusicSourceStorageScope scope)? openStorage;
  final Future<void> Function(PlaylistItem, Uint8List?)? publishCanvas;
  final Future<void> Function(ResourceId)? removeCanvas;
  bool _closed = false, _bound = false;
  bool get isClosed => _closed;

  void bind(ExtensionArtifact verified) {
    if (_closed || _bound || !identical(artifact, verified))
      throw StateError('Host already used or mismatched');
    _bound = true;
  }

  Future<String> call(String operation, String payload) async {
    if (_closed) throw StateError('Host closed');
    if (operation == 'storageRead' ||
        operation == 'storageWrite' ||
        operation == 'storageRemove' ||
        operation == 'storageKeys') {
      return _storageCall(operation, payload);
    }
    if (operation == 'canvasPublish') return _publishPlaylistItem(payload);
    if (payload.length > 16384) throw StateError('Host payload too large');
    switch (operation) {
      case 'canvasRemove':
        final remove = removeCanvas;
        if (remove == null) throw UnsupportedError('Source playlist unavailable');
        await remove(
          PlaylistItem.readRef(artifact.config.id, jsonDecode(payload)),
        );
        return '';
      case 'platform':
        return Platform.operatingSystem;
      case 'log':
        logger(artifact.config.id, payload);
        return '';
      case 'accountStatus':
        return jsonEncode(account?.signedIn ?? false);
      case 'accountRequest':
      case 'network':
        final args = jsonDecode(payload) as List;
        if (args.length != 2)
          throw const FormatException('Expected method and URL');
        final method = args[0] as String, target = args[1] as String;
        final NetworkReply result;
        if (operation == 'accountRequest') {
          if (account == null) throw StateError('Account unavailable');
          result = await account!.request(network, method, target);
        } else {
          result = await network.request(method, target);
        }
        return jsonEncode({'status': result.status, 'body': result.body});
      default:
        throw UnsupportedError('Unknown host operation');
    }
  }

  Future<String> _publishPlaylistItem(String payload) async {
    final publish = publishCanvas;
    if (publish == null) throw UnsupportedError('Source playlist unavailable');
    const maxEncoded = ((PlaylistItem.maxArtworkBytes + 2) ~/ 3) * 4;
    if (payload.length > maxEncoded + 16384)
      throw StateError('Cover too large');
    final data = jsonDecode(payload) as Map;
    final encoded = data.remove('artworkBase64') as String?;
    if (jsonEncode(data).length > 16384)
      throw StateError('Playlist item metadata too large');
    final item = PlaylistItem.fromWire(artifact.config.id, data);
    final url = data['artworkUrl'] as String?;
    if (url != null && encoded != null)
      throw const FormatException('Expected one artwork source');
    final image = encoded != null
        ? base64Decode(encoded)
        : url == null
        ? null
        : await network.loadArtwork(url);
    if (image != null &&
        (image.isEmpty || image.length > PlaylistItem.maxArtworkBytes)) {
      throw const FormatException('Invalid artwork size');
    }
    if (_closed) throw StateError('Host closed');
    await publish(item, image);
    return '';
  }

  Future<String> _storageCall(String operation, String payload) async {
    final open = openStorage;
    if (open == null)
      throw UnsupportedError('Local storage unavailable in this host');
    const limit = 512 * 1024;
    if (payload.length > limit) throw StateError('Storage payload too large');
    final args = jsonDecode(payload);
    final length = switch (operation) {
      'storageKeys' => 1,
      'storageWrite' => 3,
      _ => 2,
    };
    if (args is! List ||
        args.length != length ||
        args.first is! bool ||
        (length > 1 && args[1] is! String)) {
      throw const FormatException('Invalid local storage call');
    }
    final scopedToAccount = args.first as bool;
    final login = account;
    final revision = login?.revision;
    final signedIn = login?.signedIn;
    final userId = login?.userId;
    var scope = MusicSourceStorageScope.extension(artifact.config.id);
    if (scopedToAccount) {
      if (signedIn == true && userId == null)
        throw StateError('Account identity not yet verified');
      scope = scope.account(userId, configuration: login?.storageKey ?? '');
    }
    final storage = open(scope);
    Object? result;
    switch (operation) {
      case 'storageKeys':
        result = await storage.keys();
      case 'storageRead':
        result = await storage.read(args[1] as String);
      case 'storageWrite':
        await storage.write(args[1] as String, args[2]);
      case 'storageRemove':
        await storage.remove(args[1] as String);
    }
    if (_closed ||
        (scopedToAccount &&
            (revision != login?.revision ||
                signedIn != login?.signedIn ||
                userId != login?.userId))) {
      throw StateError('Storage session changed');
    }
    final encoded = jsonEncode(result);
    if (encoded.length > limit) throw StateError('Storage result too large');
    return encoded;
  }

  void close() {
    _closed = true;
    network.close();
    account?.close();
  }
}
