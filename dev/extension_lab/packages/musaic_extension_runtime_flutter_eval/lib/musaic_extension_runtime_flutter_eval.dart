import 'package:extrt_dart_eval/extrt_dart_eval.dart';
import 'package:musaic_extension_api/configuration.dart';
import 'src/abi.dart' as abi;

class FlutterEvalRuntime extends DartEvalRuntime<MusicCapability> {
  FlutterEvalRuntime({super.timeout}) : super(bridgeUri: abi.bridgeUri);
}
