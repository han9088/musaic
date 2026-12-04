import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

class CatalogExtension implements MusicSourceExtension, SearchCapability {
  late ExtensionContext _context;
  @override
  Future<void> initialize(ExtensionContext context) async {
    _context = context;
  }

  @override
  Future<SearchResult> search(String query) async {
    final dto = {'id': 'sample', 'name': query, 'catalog': 'demo'};
    final track = Track(
      ResourceId('catalog_music', MusicResourceKind.track, dto['id']!),
      dto['name']!,
      extra: {'catalog': dto['catalog']},
    );
    return SearchResult(Page<Track>([track]));
  }

  Future<String> fetch(String url) async {
    final response = await _context.request('GET', url);
    return response.body;
  }

  @override
  Future<void> dispose() async {}
}
