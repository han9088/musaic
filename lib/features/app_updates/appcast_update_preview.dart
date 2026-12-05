import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic_updater/musaic_updater.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:xml/xml.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../ui/dialogs/app_alert_dialog.dart';
import '../../ui/dialogs/app_notification.dart';

const _mockAppcast = '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Musaic Test Updates</title>
    <item>
      <title>Musaic 1.1.0</title>
      <description><![CDATA[
        <h2>Musaic 1.1.0 更新内容</h2>
        <p>这次更新调整了<strong>专辑墙</strong>和播放控制。</p>
        <ul>
          <li>快速滚动时，专辑封面加载更流畅。</li>
          <li>播放暂停后，仍可从封面视图定位当前曲目。</li>
        </ul>
        <img src="assets/albums/50_fresh_air_only.jpg" alt="Fresh Air Only 专辑封面示例" />
        <a href="https://github.com/han9088/musaic/releases">查看版本记录</a>
      ]]></description>
      <enclosure url="https://example.com/musaic-1.1.0.zip"
        sparkle:version="1.1.0" type="application/octet-stream" />
    </item>
  </channel>
</rss>
''';

Future<void> showAppcastUpdatePreview(BuildContext context) async {
  final client = MockClient(
    (_) async => http.Response(
      _mockAppcast,
      200,
      headers: {'content-type': 'application/rss+xml; charset=utf-8'},
    ),
  );
  final checker = MusaicUpdateChecker(
    client: client,
    storeController: MusaicUpdateChecker.appcastController(
      appcastUrl: 'https://example.com/appcast.xml',
    ),
  );
  UpdateCheckResult? result;
  try {
    result = await checker.check(
      packageInfo: PackageInfo(
        appName: 'Musaic',
        packageName: 'com.deskbtm.musaic',
        version: '1.0.0',
        buildNumber: '1',
      ),
    );
  } finally {
    checker.dispose();
    client.close();
  }
  if (!context.mounted) return;

  final l10n = AppLocalizations.of(context);
  final notes = result.releaseNotesRaw;
  if (!result.updateAvailable || notes == null) {
    showAppNotification(context, message: l10n.settingsUpdateFailed);
    return;
  }
  final blocks = XmlDocument.parse('<notes>$notes</notes>').rootElement;
  await showAppDialog<void>(
    context: context,
    builder: (dialog) => AppAlertDialog(
      title: Text(l10n.settingsUpdateAvailable),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          for (final block in blocks.childElements) _previewBlock(block),
        ],
      ),
      scrollable: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: Text(MaterialLocalizations.of(dialog).closeButtonLabel),
        ),
      ],
    ),
  );
}

// The debug preview only renders markup from the bundled mock feed.
Widget _previewBlock(XmlElement block) {
  return switch (block.name.local) {
    'h2' => Text(
      block.innerText,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    ),
    'p' => Text.rich(
      TextSpan(
        children: [
          for (final child in block.children)
            TextSpan(
              text: child is XmlText ? child.value : child.innerText,
              style: child is XmlElement && child.name.local == 'strong'
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
        ],
      ),
    ),
    'ul' => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        for (final item in block.childElements) Text('• ${item.innerText}'),
      ],
    ),
    'img' => Image.asset(
      block.getAttribute('src')!,
      width: double.infinity,
      height: 160,
      fit: BoxFit.contain,
      semanticLabel: block.getAttribute('alt'),
    ),
    'a' => TextButton(
      onPressed: () => launchUrl(Uri.parse(block.getAttribute('href')!)),
      child: Text(block.innerText),
    ),
    _ => Text(block.innerText),
  };
}
