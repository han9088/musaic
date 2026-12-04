/// Durable JSON values in one host-assigned namespace.
abstract interface class ExtensionStorage {
  Future<Object?> read(String key);
  Future<void> write(String key, Object? value);
  Future<void> remove(String key);
  Future<List<String>> keys();
}
