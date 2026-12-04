import 'dart:typed_data';
import 'package:extrt_dart_eval/compiler.dart' as core;
import 'src/abi.dart';
export 'package:extrt_dart_eval/compiler.dart' show xvcDescriptor;

Uint8List compileXvc(Map<String, Map<String, String>> packages) =>
    core.compileXvc(packages, bridgeUri: bridgeUri);
