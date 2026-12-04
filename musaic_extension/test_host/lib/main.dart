import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'scenario.dart';

void main() => runApp(const MaterialApp(home: LabHost()));

class LabHost extends StatefulWidget {
  const LabHost({super.key});
  @override
  State<LabHost> createState() => _LabHostState();
}

class _LabHostState extends State<LabHost> {
  String status = '';
  bool busy = false;
  @override
  void initState() {
    super.initState();
    run();
  }

  Future<void> run() async {
    if (busy) return;
    setState(() {
      busy = true;
      status = '';
    });
    final checks = <String>[];
    void append(String text) {
      if (mounted) setState(() => status += '$text\n');
    }

    try {
      final base = Platform.isAndroid
          ? (await getExternalStorageDirectory())!
          : await getApplicationDocumentsDirectory();
      final inbox = Directory.fromUri(base.uri.resolve('extension-lab/'))
        ..createSync(recursive: true);
      append(inbox.path);
      final report = File.fromUri(inbox.uri.resolve('report.json'));
      final marker = File.fromUri(inbox.uri.resolve('run-id.txt'));
      final runId = await marker.exists() ? await marker.readAsString() : null;
      String? error;
      try {
        await runScenario(
          inbox,
          await rootBundle.loadString('assets/trust.pub'),
          (s) {
            checks.add(s);
            append(s);
          },
        );
      } catch (e, trace) {
        error = '$e\n$trace';
        append(error);
      }
      final result = {
        'run': runId,
        'platform': Platform.operatingSystem,
        'release': kReleaseMode,
        'passed': error == null,
        'checks': checks,
        'error': error,
      };
      await report.writeAsString(jsonEncode(result), flush: true);
      append(error == null ? 'PASS' : 'FAIL');
      debugPrint('MUSAIC_EXTENSION_LAB ${jsonEncode(result)}');
    } catch (e) {
      append(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Musaic Extension Lab')),
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: SingleChildScrollView(child: SelectableText(status))),
          TextButton(onPressed: busy ? null : run, child: const Text('重新验证')),
        ],
      ),
    ),
  );
}
