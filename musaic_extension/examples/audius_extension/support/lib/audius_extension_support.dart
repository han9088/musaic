import 'dart:convert';

import 'package:audius_sdk/src/apis/tracks_api.dart';
import 'package:audius_sdk/src/audius_stream.dart';
import 'package:audius_sdk/src/audius_transport.dart';
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';
export 'package:audius_sdk/src/models.dart' show AudiusTrack;
export 'package:audius_sdk/src/apis/tracks_api.dart' show AudiusTracksApi;

AudiusTracksApi tracksFor(ExtensionContext context) =>
    AudiusTracksApi(_Transport(context));

class _Transport implements AudiusTransport {
  _Transport(this.context);
  final ExtensionContext context;
  @override
  Map<String, String> get headers => const {};
  @override
  Map<String, String> get streamHeaders => const {};
  @override
  void close() {}
  @override
  Uri buildUri(String path, {Map<String, Object?> query = const {}}) {
    final params = <String, dynamic>{'app_name': 'MusaicLab'};
    for (final entry in query.entries) {
      final value = entry.value;
      if (value is Iterable) {
        params[entry.key] = value.map((v) => v.toString()).toList();
      } else if (value != null) {
        params[entry.key] = value.toString();
      }
    }
    return Uri.https('api.audius.co', '/v1/$path', params);
  }

  Future<Map<String, Object?>> _read(Uri uri) async {
    final reply = await context.request('GET', uri.toString());
    if (reply.status != 200) throw StateError('Audius HTTP ${reply.status}');
    final data = jsonDecode(reply.body);
    if (data is! Map) throw const FormatException('Invalid Audius response');
    return Map<String, Object?>.from(data);
  }

  @override
  Future<Map<String, Object?>> getJson(
    String path, {
    Map<String, Object?> query = const {},
  }) => _read(buildUri(path, query: query));
  @override
  Future<Uri> resolveStream(AudiusStream stream) async {
    if (stream.uri.origin != 'https://api.audius.co')
      throw const FormatException('Invalid stream origin');
    final data = await _read(
      stream.uri.replace(
        queryParameters: {...stream.uri.queryParameters, 'no_redirect': 'true'},
      ),
    );
    final value = data['data'];
    if (value is! String) throw const FormatException('Missing stream URL');
    final uri = Uri.parse(value);
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty)
      throw const FormatException('Invalid stream URL');
    return uri;
  }
}
