import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:extrt/extrt.dart' as core;
import 'package:musaic_extension_api/configuration.dart';
export 'package:extrt/extrt.dart'
    show
        ArtifactDescriptor,
        maxExtensionPackageBytes,
        maxSourceIconBytes,
        validateSourceIcon;

const extensionPackageSuffix = '.musaic';
const musaicFormat = core.ExtensionFormat<MusicCapability>(
  suffix: extensionPackageSuffix,
  magic: 'MUSAIC',
  signatureDomain: 'Musaic Extension Package v1\x00',
  capabilities: MusicCapability.values,
  accountCapability: MusicCapability.authentication,
);

void validateConfig(ExtensionConfig config) =>
    musaicFormat.validateConfig(config);

extension type ExtensionArtifact(
  core.ExtensionArtifact<MusicCapability> verified
)
    implements core.ExtensionArtifact<MusicCapability> {
  static Future<ExtensionArtifact> verify(
    Uint8List bytes,
    SimplePublicKey trustedBuilder,
  ) async =>
      ExtensionArtifact(await musaicFormat.verify(bytes, trustedBuilder));
  static Future<ExtensionArtifact> read(
    File file,
    SimplePublicKey trustedBuilder,
  ) async => ExtensionArtifact(await musaicFormat.read(file, trustedBuilder));
}

Future<Uint8List> signExtension(
  ExtensionConfig config,
  core.ArtifactDescriptor descriptor,
  Uint8List code,
  KeyPair key, {
  Uint8List? iconBytes,
}) => musaicFormat.sign(config, descriptor, code, key, iconBytes: iconBytes);
