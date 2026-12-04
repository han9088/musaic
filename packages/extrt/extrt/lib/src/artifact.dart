import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart'
    show Ed25519, KeyPair, Signature, SimplePublicKey;
import 'package:extrt_sdk/configuration.dart';
import 'network.dart';

const defaultExtensionFormat = ExtensionFormat<Never>(
  suffix: '.extrt',
  magic: 'EXTRT',
  signatureDomain: 'Extension Runtime Package v1\x00',
  capabilities: [],
);

const _maxMetadata = 65536;
const maxSourceIconBytes = 48 * 1024;
const _iconMetadataVersion = 6;
const _maxCode = 8 * 1024 * 1024;
const maxExtensionPackageBytes = _maxMetadata + _maxCode + 200;

class ArtifactDescriptor {
  const ArtifactDescriptor(this.format, this.formatVersion, this.compiler);
  final String format, compiler;
  final int formatVersion;
}

class ExtensionArtifact<C extends Enum> {
  ExtensionArtifact._(this.config, this.descriptor, this.code, this.iconBytes);
  final Uint8List? iconBytes;
  final ExtensionConfig<C> config;
  final ArtifactDescriptor descriptor;
  final Uint8List code;
}

class ExtensionFormat<C extends Enum> {
  const ExtensionFormat({
    required this.suffix,
    required this.magic,
    required this.signatureDomain,
    required this.capabilities,
    this.accountCapability,
  });
  final String suffix, magic, signatureDomain;
  final List<C> capabilities;

  /// Optional domain capability that must accompany account metadata.
  final C? accountCapability;

  Future<ExtensionArtifact<C>> read(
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
  Future<ExtensionArtifact<C>> verify(
    Uint8List bytes,
    SimplePublicKey trustedBuilder,
  ) async {
    if (bytes.length > maxExtensionPackageBytes)
      throw const FormatException('Package too large');
    final input = _Reader(Uint8List.fromList(bytes));
    if (input.string() != magic || input.number() != 1)
      throw const FormatException('Unsupported package');
    final metadataHash = input.take(32),
        codeHash = input.take(32),
        signature = input.take(64);
    final metadata = input.block(_maxMetadata), code = input.block(_maxCode);
    input.end();
    if (!await Ed25519().verify([
      ...ascii.encode(signatureDomain),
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
    final metadataVersion = reader.number();
    final hasIcon = metadataVersion == _iconMetadataVersion;
    final accountFormat = hasIcon ? reader.number() : metadataVersion;
    if (!const {1, 2, 3, 5}.contains(accountFormat))
      throw const FormatException('Unsupported metadata');
    final descriptor = ArtifactDescriptor(
      reader.string(),
      reader.number(),
      reader.string(),
    );
    final config = ExtensionConfig<C>(
      id: reader.string(),
      name: reader.string(),
      version: reader.string(),
      author: reader.string(),
      entrypoint: reader.string(),
      apiVersion: reader.number(),
      capabilities: reader.list(() => capabilities.byName(reader.string())),
      permissions: reader.list(
        () => NetworkPermission(
          origin: reader.string(),
          methods: reader.list(() => HttpMethod.values.byName(reader.string())),
          paths: reader.list(reader.string),
        ),
      ),
      account: switch (accountFormat) {
        2 => ExtensionAccountConfig(
          apiOrigin: reader.string(),
          authorizationEndpoint: reader.string(),
          tokenEndpoint: reader.string(),
          clientId: reader.string(),
          scopes: reader.list(reader.string),
        ),
        3 => TokenAccountConfig(
          apiOrigin: reader.string(),
          header: reader.string(),
          scheme: reader.string(),
        ),
        5 => CookieAccountConfig(
          apiOrigin: reader.string(),
          loginOrigin: reader.string(),
          loginPath: reader.string(),
          sessionPath: reader.string(),
          cookieNames: reader.list(reader.string),
        ),
        _ => null,
      },
      icon: hasIcon ? reader.string() : null,
    );
    final icon = hasIcon ? reader.block(maxSourceIconBytes) : null;
    reader.end();
    if (icon != null) validateSourceIcon(icon);
    validateConfig(config);
    return ExtensionArtifact<C>._(
      config,
      descriptor,
      code.asUnmodifiableView(),
      // Installed source lists retain the icon independently of the bytecode.
      icon == null ? null : Uint8List.fromList(icon).asUnmodifiableView(),
    );
  }

  Future<Uint8List> sign(
    ExtensionConfig<C> config,
    ArtifactDescriptor descriptor,
    Uint8List code,
    KeyPair key, {
    Uint8List? iconBytes,
  }) async {
    validateConfig(config);
    if ((config.icon == null) != (iconBytes == null)) {
      throw const FormatException(
        'Declared icon and PNG bytes must be supplied together',
      );
    }
    if (iconBytes != null) validateSourceIcon(iconBytes);
    final account = config.account;
    final accountFormat = switch (account) {
      null => 1,
      CookieAccountConfig() => 5,
      TokenAccountConfig() => 3,
      _ => 2,
    };
    final meta = _Writer();
    if (iconBytes != null) meta.number(_iconMetadataVersion);
    meta
      ..number(accountFormat)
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
    if (account is CookieAccountConfig) {
      meta
        ..string(account.apiOrigin)
        ..string(account.loginOrigin)
        ..string(account.loginPath)
        ..string(account.sessionPath)
        ..list(account.cookieNames, (writer, name) => writer.string(name));
    } else if (account is TokenAccountConfig) {
      meta
        ..string(account.apiOrigin)
        ..string(account.header)
        ..string(account.scheme);
    } else if (account != null) {
      meta
        ..string(account.apiOrigin)
        ..string(account.authorizationEndpoint)
        ..string(account.tokenEndpoint)
        ..string(account.clientId)
        ..list(account.scopes, (w, scope) => w.string(scope));
    }
    if (iconBytes != null) {
      meta
        ..string(config.icon!)
        ..block(iconBytes);
    }
    final metadata = meta.bytes.takeBytes();
    if (metadata.length > _maxMetadata ||
        code.isEmpty ||
        code.length > _maxCode)
      throw const FormatException('Package size');
    final codeSnapshot = Uint8List.fromList(code);
    final hashes = [
      ...sha256.convert(metadata).bytes,
      ...sha256.convert(codeSnapshot).bytes,
    ];
    final sig = await Ed25519().sign([
      ...ascii.encode(signatureDomain),
      ...hashes,
    ], keyPair: key);
    final out = _Writer()
      ..string(magic)
      ..number(1);
    out.bytes
      ..add(hashes)
      ..add(sig.bytes);
    out
      ..block(metadata)
      ..block(codeSnapshot);
    return out.bytes.takeBytes();
  }

  void validateConfig(ExtensionConfig<C> config) {
    final icon = config.icon;
    if (icon != null &&
        !RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]{0,119}\.png$').hasMatch(icon)) {
      throw const FormatException(
        'Expected a PNG filename next to config.dart',
      );
    }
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
    final account = config.account;
    if (config.capabilities.any((c) => !capabilities.contains(c))) {
      throw const FormatException('Unsupported capability');
    }
    if (accountCapability != null &&
        config.capabilities.contains(accountCapability) != (account != null)) {
      throw const FormatException(
        'Authentication capability requires account configuration',
      );
    }
    if (account is CookieAccountConfig) {
      validatePermission(
        NetworkPermission(
          origin: account.apiOrigin,
          methods: [HttpMethod.get],
          paths: [account.sessionPath],
        ),
      );
      validatePermission(
        NetworkPermission(
          origin: account.loginOrigin,
          methods: [HttpMethod.get],
          paths: [account.loginPath],
        ),
      );
      if ([
            account.loginPath,
            account.sessionPath,
          ].any((p) => p.contains('*')) ||
          account.cookieNames.isEmpty ||
          account.cookieNames.length > 12 ||
          account.cookieNames.toSet().length != account.cookieNames.length ||
          account.cookieNames.any(
            (name) =>
                !RegExp(r"^[!#$%&'*+.^_`|~A-Za-z0-9-]{1,128}$").hasMatch(name),
          ) ||
          !config.permissions.any(
            (r) =>
                r.origin == account.apiOrigin &&
                r.methods.contains(HttpMethod.get) &&
                r.paths.any(
                  (p) =>
                      p == account.sessionPath ||
                      p.endsWith('/**') &&
                          account.sessionPath.startsWith(
                            p.substring(0, p.length - 2),
                          ),
                ),
          )) {
        throw const FormatException(
          'Invalid cookie account scope or session check',
        );
      }
    } else if (account is TokenAccountConfig) {
      if (!config.permissions.any((p) => p.origin == account.apiOrigin) ||
          !{
            'Authorization',
            'X-Api-Key',
            'X-Auth-Token',
          }.contains(account.header) ||
          (account.scheme.isNotEmpty &&
              !RegExp(
                r'^[A-Za-z][A-Za-z0-9_-]{0,30}$',
              ).hasMatch(account.scheme))) {
        throw const FormatException('Invalid personal token configuration');
      }
    } else if (account != null) {
      for (final endpoint in [
        account.authorizationEndpoint,
        account.tokenEndpoint,
      ]) {
        final uri = Uri.parse(endpoint);
        if (uri.hasQuery || uri.hasFragment || uri.path.isEmpty)
          throw const FormatException('Invalid OAuth endpoint');
        validatePermission(
          NetworkPermission(
            origin: uri.origin,
            methods: [HttpMethod.post],
            paths: [uri.path],
          ),
        );
        if (endpoint != '${uri.origin}${uri.path}')
          throw const FormatException('Invalid OAuth authority');
      }
      if (!config.permissions.any((p) => p.origin == account.apiOrigin) ||
          account.clientId.trim().isEmpty ||
          account.scopes.any((s) => !RegExp(r'^[!-~]+$').hasMatch(s))) {
        throw const FormatException(
          'Invalid OAuth client, scope or API origin',
        );
      }
    }
    for (final p in config.permissions) {
      validatePermission(p);
    }
  }
}

void validateSourceIcon(Uint8List bytes) {
  if (bytes.length < 33 || bytes.length > maxSourceIconBytes) {
    throw const FormatException('Expected a PNG icon of at most 48 KiB');
  }
  final header = ByteData.sublistView(bytes);
  // The PNG starts with a 13-byte IHDR containing the canvas dimensions.
  final width = header.getUint32(16), height = header.getUint32(20);
  if (header.getUint32(0) != 0x89504e47 ||
      header.getUint32(4) != 0x0d0a1a0a ||
      header.getUint32(8) != 13 ||
      header.getUint32(12) != 0x49484452 ||
      width == 0 ||
      height == 0 ||
      width > 512 ||
      height > 512) {
    throw const FormatException('Expected a PNG icon up to 512 x 512 pixels');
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
