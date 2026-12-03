import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import 'app/bottom_sheet_host.dart';
import 'l10n/generated/app_localizations.dart';
import 'pages/clip/clip_page.dart';
import 'services/mock_album_cache.dart';
import 'ui/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  final albums = await MockAlbumCache().load();
  runApp(
    MaterialApp(
      localizationsDelegates: const [
        ...AppLocalizations.localizationsDelegates,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildAppTheme(),
      home: AppBottomSheetHost(child: ClipPage(albums: albums)),
    ),
  );
}
