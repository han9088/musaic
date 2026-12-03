import 'installed_extension.dart';

class ExtensionFiles {
  Future<List<InstalledExtension>> load() async => const [];

  Future<InstalledExtension> install(String name, String path) =>
      throw UnsupportedError('Extension packages require local storage');
}
