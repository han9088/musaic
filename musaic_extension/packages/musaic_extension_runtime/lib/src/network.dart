import 'dart:typed_data';
import 'package:extrt/extrt.dart' as core;
import 'package:musaic_extension_api/playlist.dart';
export 'package:extrt/extrt.dart'
    show
        NetworkTransport,
        AccountTransport,
        NetworkReply,
        validatePermission,
        isPublicIpv4;

class ExtensionNetwork extends core.ExtensionNetwork {
  ExtensionNetwork(super.rules, {super.transport, super.accountTransport});
  ({Future<void> done, void Function() cancel}) downloadAudio(
    String url, {
    required void Function(int?, String) onHeaders,
    required Future<void> Function(List<int>) onChunk,
  }) => download(
    url,
    maxBytes: 32 * 1024 * 1024,
    accepts: (type) =>
        type.startsWith('audio/') || type == 'application/octet-stream',
    defaultContentType: 'audio/mpeg',
    onHeaders: onHeaders,
    onChunk: onChunk,
  );
  ({Future<Uint8List> bytes, void Function() cancel}) loadAudio(String url) {
    final bytes = BytesBuilder(copy: false);
    final transfer = downloadAudio(
      url,
      onHeaders: (_, _) {},
      onChunk: (chunk) async {
        bytes.add(chunk);
      },
    );
    return (
      bytes: transfer.done.then((_) => bytes.takeBytes()),
      cancel: transfer.cancel,
    );
  }

  Future<Uint8List> loadArtwork(String url) async {
    final bytes = BytesBuilder(copy: false);
    final transfer = download(
      url,
      maxBytes: PlaylistItem.maxArtworkBytes,
      accepts: (type) =>
          type.startsWith('image/') || type == 'application/octet-stream',
      defaultContentType: 'image/png',
      onHeaders: (_, _) {},
      onChunk: (chunk) async => bytes.add(chunk),
    );
    await transfer.done;
    return bytes.takeBytes();
  }
}
