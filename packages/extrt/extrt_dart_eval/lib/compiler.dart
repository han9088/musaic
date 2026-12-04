import 'dart:typed_data';
import 'package:dart_eval/dart_eval.dart';
import 'package:dart_eval/dart_eval_bridge.dart';
import 'package:extrt/extrt.dart';
import 'src/abi.dart';

const xvcDescriptor = ArtifactDescriptor(
  'xvc',
  Runtime.versionCode,
  'dart_eval@1.0.1',
);
Uint8List compileXvc(
  Map<String, Map<String, String>> packages, {
  String bridgeUri = defaultBridgeUri,
}) {
  const string = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.string));
  final compiler = Compiler()
    ..defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        bridgeUri,
        'hostCall',
        const BridgeFunctionDef(
          returns: BridgeTypeAnnotation(
            BridgeTypeRef(CoreTypes.future, [string]),
          ),
          params: [
            BridgeParameter('operation', string, false),
            BridgeParameter('payload', string, false),
          ],
        ),
      ),
    );
  return compiler.compile(packages).write();
}
