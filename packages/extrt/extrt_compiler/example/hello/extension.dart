import 'package:extrt_sdk/extrt_sdk.dart';

class HelloExtension implements Extension {
  late ExtensionContext _context;
  int _count = 0;

  @override
  Future<void> initialize(ExtensionContext context) async {
    _context = context;
  }

  String greeting() => 'Hello from extrt';
  int count() => ++_count;

  Future<String> fetch(String url) async {
    final response = await _context.request('GET', url);
    return response.body;
  }

  @override
  Future<void> dispose() async {}
}
