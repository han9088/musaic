export 'cache_size_stub.dart' if (dart.library.io) 'cache_size_io.dart';

enum CacheKind { music, artwork }

typedef CacheSizes = ({int music, int artwork});
