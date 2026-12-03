import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';

class SecureExtensionSessions implements ExtensionSessionStore {
  const SecureExtensionSessions();
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(
      accountName: 'com.deskbtm.musaic.extensions',
      label: 'Musaic Extensions',
      usesDataProtectionKeychain: false,
    ),
  );
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: value);
}
