import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart'
    show Ed25519, KeyPair, Signature, SimplePublicKey;
import 'package:musaic_extension_api/configuration.dart';
import 'network.dart';

const extensionPackageSuffix = '.musaic';
const _maxMetadata = 65536;
const _maxCode = 8 * 1024 * 1024;
const maxExtensionPackageBytes = _maxMetadata + _maxCode + 200;
final _signatureDomain = ascii.encode('Musaic Extension Package v1\x00');

class ArtifactDescriptor {
  const ArtifactDescriptor(this.format, this.formatVersion, this.compiler);
  final String format, compiler;
  final int formatVersion;
}

class ExtensionArtifact {
  ExtensionArtifact._(this.config, this.descriptor, this.code);
  final ExtensionConfig config;
  final ArtifactDescriptor descriptor;
  final Uint8List code;

  static Future<ExtensionArtifact> read(
    File file,
    SimplePublicKey trustedBuilder,
  ) async {
    final handle = await file.open();
    try {
      final length = await handle.length();
      if (length > maxExtensionPackageBytes)
        throw const FormatException('Package too large');
      final bytes = await handle.read(length);
      if (bytes.length != length || await handle.readByte() != -1)
        throw const FormatException('Package changed during read');
      return await verify(bytes, trustedBuilder);
    } finally {
      await handle.close();
    }
  }

  /// 在解析配置和启动解释器前验证可信构建器签名以及两段数据的摘要。
  static Future<ExtensionArtifact> verify(
    Uint8List bytes,
    SimplePublicKey trustedBuilder,
  ) async {
    if (bytes.length > maxExtensionPackageBytes)
      throw const FormatException('Package too large');
    final input = _Reader(Uint8List.fromList(bytes));
    if (input.string() != 'MUSAIC' || input.number() != 1)
      throw const FormatException('Unsupported package');
    final metadataHash = input.take(32),
        codeHash = input.take(32),
        signature = input.take(64);
    final metadata = input.block(_maxMetadata), code = input.block(_maxCode);
    input.end();
    if (!await Ed25519().verify([
      ..._signatureDomain,
      ...metadataHash,
      ...codeHash,
    ], signature: Signature(signature, publicKey: trustedBuilder))) {
      throw const FormatException('Untrusted package signature');
    }
    if (Digest(metadataHash) != sha256.convert(metadata) ||
        Digest(codeHash) != sha256.convert(code)) {
      throw const FormatException('Package integrity failed');
    }
    final reader = _Reader(metadata);
    if (reader.number() != 1)
      throw const FormatException('Unsupported metadata');
    final descriptor = ArtifactDescriptor(
      reader.string(),
      reader.number(),
      reader.string(),
    );
    final config = ExtensionConfig(
      id: reader.string(),
      name: reader.string(),
      version: reader.string(),
      author: reader.string(),
      entrypoint: reader.string(),
      apiVersion: reader.number(),
      capabilities: reader.list(
        () => MusicCapability.values.byName(reader.string()),
      ),
      permissions: reader.list(
        () => NetworkPermission(
          origin: reader.string(),
          methods: reader.list(() => HttpMethod.values.byName(reader.string())),
          paths: reader.list(reader.string),
        ),
      ),
    );
    reader.end();
    validateConfig(config);
    return ExtensionArtifact._(config, descriptor, code.asUnmodifiableView());
  }
}

Future<Uint8List> signExtension(
  ExtensionConfig config,
  ArtifactDescriptor descriptor,
  Uint8List code,
  KeyPair key,
) async {
  validateConfig(config);
  final meta = _Writer()
    ..number(1)
    ..string(descriptor.format)
    ..number(descriptor.formatVersion)
    ..string(descriptor.compiler)
    ..string(config.id)
    ..string(config.name)
    ..string(config.version)
    ..string(config.author)
    ..string(config.entrypoint)
    ..number(config.apiVersion)
    ..list(config.capabilities, (w, c) => w.string(c.name))
    ..list(config.permissions, (w, p) {
      w
        ..string(p.origin)
        ..list(p.methods, (w, m) => w.string(m.name))
        ..list(p.paths, (w, s) => w.string(s));
    });
  final metadata = meta.bytes.takeBytes();
  if (metadata.length > _maxMetadata || code.isEmpty || code.length > _maxCode)
    throw const FormatException('Package size');
  final codeSnapshot = Uint8List.fromList(code);
  final hashes = [
    ...sha256.convert(metadata).bytes,
    ...sha256.convert(codeSnapshot).bytes,
  ];
  final sig = await Ed25519().sign([
    ..._signatureDomain,
    ...hashes,
  ], keyPair: key);
  final out = _Writer()
    ..string('MUSAIC')
    ..number(1);
  out.bytes
    ..add(hashes)
    ..add(sig.bytes);
  out
    ..block(metadata)
    ..block(codeSnapshot);
  return out.bytes.takeBytes();
}

void validateConfig(ExtensionConfig config) {
  if (!RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(config.id) ||
      !RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(config.version) ||
      config.name.trim().isEmpty ||
      config.author.trim().isEmpty ||
      !RegExp(r'^[A-Z][A-Za-z0-9_]*$').hasMatch(config.entrypoint) ||
      config.apiVersion != 1 ||
      config.capabilities.toSet().length != config.capabilities.length) {
    throw const FormatException(
      'Invalid extension identity, entrypoint or API version',
    );
  }
  for (final p in config.permissions) {
    validatePermission(p);
  }
}

class _Writer {
  final bytes = BytesBuilder();
  void number(int value) =>
      bytes.add((ByteData(4)..setUint32(0, value)).buffer.asUint8List());
  void block(List<int> value) {
    number(value.length);
    bytes.add(value);
  }

  void string(String value) => block(utf8.encode(value));
  void list<T>(List<T> values, void Function(_Writer, T) write) {
    if (values.length > 256) throw const FormatException('Oversized list');
    number(values.length);
    for (final v in values) {
      write(this, v);
    }
  }
}

class _Reader {
  _Reader(this.data);
  final Uint8List data;
  int offset = 0;
  Uint8List take(int count) {
    if (count < 0 || count > data.length - offset)
      throw const FormatException('Truncated package');
    final value = Uint8List.sublistView(data, offset, offset + count);
    offset += count;
    return value;
  }

  int number() => ByteData.sublistView(take(4)).getUint32(0);
  Uint8List block(int max) {
    final n = number();
    if (n > max) throw const FormatException('Oversized field');
    return take(n);
  }

  String string() => utf8.decode(block(_maxMetadata));
  List<T> list<T>(T Function() read) {
    final n = number();
    if (n > 256) throw const FormatException('Oversized list');
    return List.unmodifiable(List.generate(n, (_) => read()));
  }

  void end() {
    if (offset != data.length)
      throw const FormatException('Unexpected trailing data');
  }
}
