import 'dart:convert';
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

class ShelfWeb
    implements MusicSourceExtension, AccountCapability, PlaylistsCapability {
  late ExtensionContext _host;
  @override
  Future<void> initialize(ExtensionContext context) async {
    _host = context;
  }

  @override
  Future<void> dispose() async {}
  Future<Map> _get(String path) async {
    final response = await _host.requestAuthenticated(
      'GET',
      'https://api.records.example.org/web/session/$path',
    );
    if (response.status != 200)
      throw StateError('Record Shelf session unavailable');
    return jsonDecode(response.body) as Map;
  }

  @override
  Future<ExtensionUser> currentUser() async {
    final row = await _get('me');
    return ExtensionUser(row['uid'] as String, row['display_name'] as String);
  }

  @override
  Future<Page<Playlist>> queryPlaylists(CatalogQuery query) async {
    final rows = (await _get('playlists'))['results'] as List;
    final items = <Playlist>[];
    for (final r in rows) {
      final id = r['key'] as String, label = r['label'] as String;
      if (query.parent == null &&
          (query.item == null || query.item!.id == id) &&
          label.toLowerCase().contains(query.text.toLowerCase())) {
        items.add(
          Playlist(
            ResourceId('record_shelf_cookie', MusicResourceKind.playlist, id),
            label,
          ),
        );
        if (items.length == query.limit) break;
      }
    }
    return Page<Playlist>(items);
  }
}
