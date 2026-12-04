import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

class HelloExtension implements MusicSourceExtension {
  late ExtensionContext _context;
  int _count = 0;
  @override
  Future<void> initialize(ExtensionContext context) async {
    _context = context;
    await context.log('initialized');
  }

  String greeting() => 'Hello from MUSAIC Extension';
  Future<String> hello() async => greeting();
  Future<String> platform() => _context.getPlatformInfo();
  int count() => ++_count;
  Future<String> fail() async {
    throw StateError('expected extension error');
  }

  @override
  Future<void> dispose() async {}
}
