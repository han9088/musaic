import 'dart:io';
import 'package:extrt_compiler/cli.dart';
import 'package:musaic_extension_api/configuration.dart';
import 'package:musaic_extension_runtime/file_music_source_storage.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/compiler.dart';
import 'lab_compiler.dart';

Future<void> main(List<String> args) => runExtensionCli<MusicCapability>(
  args,
  format: musaicFormat,
  sourcesFor: labSources,
  compile: compileXvc,
  createRuntime: () => FlutterEvalRuntime(timeout: const Duration(seconds: 20)),
  createHost: (artifact) => ExtensionHost(
    ExtensionArtifact(artifact),
    logger: (id, msg) => stderr.writeln('[$id] $msg'),
    openStorage: (scope) =>
        FileMusicSourceStorage(() async => Directory('.lab'), scope),
  ),
);
