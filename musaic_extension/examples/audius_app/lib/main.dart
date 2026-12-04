import 'package:material_ui/material_ui.dart';

import 'features/audius/audius_controller.dart';
import 'pages/audius_page.dart';

void main() => runApp(const AudiusApp());

class AudiusApp extends StatelessWidget {
  const AudiusApp({super.key, this.controller});
  final AudiusController? controller;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Audius · Musaic',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xffc20040))
          .copyWith(primary: const Color(0xffc20040)),
      scaffoldBackgroundColor: const Color(0xfffcfaf8),
    ),
    home: AudiusPage(controller: controller),
  );
}
