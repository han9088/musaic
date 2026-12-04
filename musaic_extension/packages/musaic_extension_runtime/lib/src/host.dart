import 'dart:convert';
import 'package:extrt/extrt.dart' as core;
import 'package:musaic_extension_api/configuration.dart';
import 'dart:typed_data';
import 'package:musaic_extension_api/playlist.dart';
import 'package:musaic_extension_api/music.dart';
import 'artifact.dart';
import 'account.dart';
import 'network.dart';

class ExtensionHost extends core.ExtensionHost<MusicCapability> {
  ExtensionHost(
    ExtensionArtifact artifact, {
    required super.logger,
    super.transport,
    super.accountTransport,
    ExtensionAccount? account,
    super.openStorage,
    this.publishCanvas,
    this.removeCanvas,
  }) : super(artifact, account: account, createNetwork: ExtensionNetwork.new);
  @override
  ExtensionArtifact get artifact => ExtensionArtifact(super.artifact);
  @override
  ExtensionNetwork get network => super.network as ExtensionNetwork;
  @override
  ExtensionAccount? get account =>
      super.account == null ? null : ExtensionAccount(super.account!);
  final Future<void> Function(PlaylistItem, Uint8List?)? publishCanvas;
  final Future<void> Function(ResourceId)? removeCanvas;
  @override
  int payloadLimit(String operation) => operation == 'canvasPublish'
      ? ((PlaylistItem.maxArtworkBytes + 2) ~/ 3) * 4 + 16384
      : super.payloadLimit(operation);

  @override
  Future<String> handleOperation(String operation, String payload) async {
    switch (operation) {
      case 'canvasPublish':
        return _publishPlaylistItem(payload);
      case 'canvasRemove':
        final remove = removeCanvas;
        if (remove == null)
          throw UnsupportedError('Source playlist unavailable');
        await remove(
          PlaylistItem.readRef(artifact.config.id, jsonDecode(payload)),
        );
        return '';
      default:
        return super.handleOperation(operation, payload);
    }
  }

  Future<String> _publishPlaylistItem(String payload) async {
    final publish = publishCanvas;
    if (publish == null) throw UnsupportedError('Source playlist unavailable');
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
    if (isClosed) throw StateError('Host closed');
    await publish(item, image);
    return '';
  }
}
