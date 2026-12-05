import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../services/app_icon_service.dart';
import '../../services/app_updates.dart';
import '../../services/diagnostics/diagnostic_log.dart';
import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_theme.dart';
import '../../ui/thinking_orbs/thinking_orb.dart';
import '../app_updates/appcast_update_preview.dart';
import 'developer_options_unlock.dart';
import 'legal_document_view.dart';

String _displayVersion(PackageInfo info) => info.buildNumber.isEmpty
    ? info.version
    : '${info.version} (${info.buildNumber})';

class AboutSettings extends StatefulWidget {
  const AboutSettings({
    super.key,
    required this.onOpenDetail,
    required this.onOpenDeveloperOptions,
    required this.checkForUpdate,
  });

  final void Function(
    BuildContext context,
    String title,
    Widget body, {
    required bool scrollable,
  })
  onOpenDetail;
  final ValueChanged<BuildContext> onOpenDeveloperOptions;
  final Future<MusaicAppUpdate?> Function(PackageInfo) checkForUpdate;

  @override
  State<AboutSettings> createState() => _AboutSettingsState();
}

class AboutCopyrightFooter extends StatelessWidget {
  const AboutCopyrightFooter({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      settingsContentInset,
      24,
      settingsContentInset,
      24,
    ),
    child: Text(
      '© ${DateTime.now().year} deskbtm',
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.white38, fontSize: 12),
    ),
  );
}

class _AboutSettingsState extends State<AboutSettings> {
  late final _packageInfo = PackageInfo.fromPlatform();
  bool _checking = false;

  void _openDetail(String title, String text) => widget.onOpenDetail(
    context,
    title,
    SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          settingsContentInset,
          16,
          settingsContentInset,
          24,
        ),
        child: SelectableText(
          text,
          style: const TextStyle(color: Colors.white70, height: 1.5),
        ),
      ),
    ),
    scrollable: true,
  );

  void _openLegalDocument(String title, String path) {
    final language = Localizations.localeOf(context).languageCode;
    final url = Uri.https('indiebase-musaic.deskbtm.workers.dev', path, {
      'lang': language,
    });
    widget.onOpenDetail(
      context,
      title,
      SliverFillRemaining(
        hasScrollBody: false,
        child: LegalDocumentView(url: url),
      ),
      scrollable: false,
    );
  }

  Future<void> _checkUpdate(PackageInfo installed) async {
    if (_checking) return;
    setState(() => _checking = true);
    final l10n = AppLocalizations.of(context);
    MusaicAppUpdate? update;
    var failed = false;
    try {
      update = await widget.checkForUpdate(installed);
      diagnosticLog.record(
        update == null
            ? DiagnosticEvent.updateNoRelease
            : update.available
            ? DiagnosticEvent.updateFound
            : DiagnosticEvent.updateCurrent,
      );
    } catch (error) {
      diagnosticLog.record(DiagnosticEvent.updateCheckFailed, error: error);
      failed = true;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    if (update?.available == true) return;
    showAppNotification(
      context,
      message: failed
          ? l10n.settingsUpdateFailed
          : update == null
          ? l10n.settingsNoRelease
          : l10n.settingsUpToDate,
      type: failed ? AppNotificationType.error : AppNotificationType.info,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const arrow = Icon(PhosphorIcons.caretLeft, size: settingsItemArrowSize);
    const tagline = 'Music in Mosaic';
    const taglineStyle = TextStyle(fontFamily: 'Italianno', fontSize: 24);
    return Column(
      children: [
        const SizedBox(height: 30),
        DeveloperOptionsUnlock(
          onUnlock: () => widget.onOpenDeveloperOptions(context),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Image.asset(
              AppIconChoice.vinylPrimary.previewAsset,
              width: 75,
              height: 75,
              excludeFromSemantics: true,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Stack(
          alignment: Alignment.center,
          children: [
            Text(
              tagline,
              textAlign: TextAlign.center,
              style: taglineStyle.copyWith(color: AppColors.settingsAccent),
            ),
            // Trim the edge of the regular-weight glyphs against the black page.
            ExcludeSemantics(
              child: Text(
                tagline,
                textAlign: TextAlign.center,
                style: taglineStyle.copyWith(
                  foreground: Paint()
                    ..color = Colors.black
                    ..style = PaintingStyle.stroke
                    ..strokeJoin = StrokeJoin.round
                    ..strokeWidth = 0.3,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        FutureBuilder<PackageInfo>(
          future: _packageInfo,
          builder: (context, snapshot) {
            final info = snapshot.data;
            return ListTile(
              title: Text(l10n.settingsVersion),
              trailing: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width / 2,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        info == null
                            ? (snapshot.hasError
                                  ? l10n.settingsVersionUnavailable
                                  : '…')
                            : _displayVersion(info),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white60,
                        ),
                      ),
                    ),
                    if (_checking) ...[
                      const SizedBox(width: 8),
                      ThinkingOrb(
                        state: ThinkingOrbState.working,
                        size: ThinkingOrbSize.inline,
                        theme: ThinkingOrbTheme.dark,
                        semanticLabel: l10n.settingsCheckUpdate,
                      ),
                    ],
                  ],
                ),
              ),
              onTap: info == null || _checking
                  ? null
                  : () => _checkUpdate(info),
            );
          },
        ),
        if (kDebugMode)
          ListTile(
            title: Text('${l10n.settingsCheckUpdate} · Appcast Mock'),
            onTap: () => showAppcastUpdatePreview(context),
          ),
        ListTile(
          title: Text(l10n.settingsPrivacyPolicy),
          trailing: arrow,
          onTap: () => _openLegalDocument(
            l10n.settingsPrivacyPolicy,
            '/privacy-policy.html',
          ),
        ),
        ListTile(
          title: Text(l10n.settingsTermsOfService),
          trailing: arrow,
          onTap: () => _openLegalDocument(
            l10n.settingsTermsOfService,
            '/terms-of-service.html',
          ),
        ),
        ListTile(
          title: Text(l10n.settingsWhatsNew),
          trailing: arrow,
          onTap: () =>
              _openDetail(l10n.settingsWhatsNew, l10n.settingsWhatsNewDetails),
        ),
      ],
    );
  }
}
