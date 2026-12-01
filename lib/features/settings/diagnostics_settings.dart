import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/diagnostics/diagnostic_log.dart';
import '../../services/diagnostics/diagnostic_report.dart';
import '../../ui/dialogs/app_alert_dialog.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../ui/theme/app_radius.dart';
import '../../ui/theme/app_spacing.dart';
import '../../ui/theme/app_theme.dart';
import '../../ui/widgets/settings_section_heading.dart';
import 'settings_bottom_action.dart';

class DiagnosticsSettings extends StatefulWidget {
  const DiagnosticsSettings({super.key});

  @override
  State<DiagnosticsSettings> createState() => _DiagnosticsSettingsState();
}

class _DiagnosticsSettingsState extends State<DiagnosticsSettings> {
  final _description = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Future<void> _showReportContents() async {
    final l10n = AppLocalizations.of(context);
    FocusScope.of(context).unfocus();
    await showAppDialog<void>(
      context: context,
      builder: (dialog) => AppAlertDialog(
        title: Text(l10n.diagnosticsReportContents),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(dialog).height * 0.5,
          ),
          child: SingleChildScrollView(child: Text(l10n.diagnosticsPrivacy)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: Text(MaterialLocalizations.of(dialog).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  Future<void> _openReport({BuildContext? mailOrigin}) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final description = _description.text.trim();
    final renderObject = mailOrigin?.findRenderObject();
    final anchor = renderObject is RenderBox && renderObject.hasSize
        ? renderObject.localToGlobal(Offset.zero) & renderObject.size
        : null;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    String? message;
    try {
      final report = await DiagnosticReport.create();
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      if (mailOrigin == null) {
        if (await report.export() != null) message = l10n.diagnosticsExported;
      } else {
        final details = l10n.diagnosticsEmailDetails(
          report.device ?? l10n.diagnosticsUnavailableValue,
          report.system,
          report.appVersion ?? l10n.diagnosticsUnavailableValue,
        );
        final body = [
          if (description.isNotEmpty) description,
          details,
        ].join('\n\n');
        final result = await report.openEmail(
          subject: l10n.diagnosticsEmailSubject,
          body: body,
          anchor: anchor,
        );
        message = switch (result) {
          DiagnosticMailResult.handled => null,
          DiagnosticMailResult.unavailable => l10n.diagnosticsMailUnavailable,
          DiagnosticMailResult.failed => l10n.diagnosticsMailFailed,
        };
      }
    } catch (error) {
      diagnosticLog.record(
        mailOrigin == null
            ? DiagnosticEvent.reportExportFailed
            : DiagnosticEvent.reportMailFailed,
        error: error,
      );
      message = mailOrigin == null
          ? l10n.diagnosticsExportFailed
          : l10n.diagnosticsMailFailed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted &&
        message != null &&
        ModalRoute.of(context)?.isCurrent != false) {
      showAppNotification(context, message: message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    const descriptionBorder = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.medium)),
      borderSide: BorderSide(color: Colors.white24),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: settingsItemPadding.copyWith(top: AppSpacing.sm),
          child: Text(
            l10n.diagnosticsReportIntro,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: Colors.white70,
              height: 1.5,
            ),
          ),
        ),
        ListTile(
          title: Text(l10n.diagnosticsReportContents),
          trailing: const Icon(
            PhosphorIcons.caretRight,
            size: settingsItemArrowSize,
          ),
          minTileHeight: 48,
          onTap: _busy ? null : _showReportContents,
        ),
        SettingsSectionHeading(l10n.diagnosticsDescription),
        Padding(
          padding: settingsItemPadding,
          child: TextField(
            controller: _description,
            minLines: 3,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: l10n.diagnosticsDescriptionHint,
              hintMaxLines: 3,
              hintStyle: const TextStyle(color: Colors.white60),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.06),
              contentPadding: const EdgeInsets.all(AppSpacing.sm),
              enabledBorder: descriptionBorder,
              focusedBorder: descriptionBorder.copyWith(
                borderSide: const BorderSide(color: Colors.white70),
              ),
            ),
          ),
        ),
        SettingsSectionHeading(l10n.diagnosticsAttachment),
        ListTile(
          leading: const Icon(PhosphorIcons.downloadSimple),
          title: Text(l10n.diagnosticsExport),
          onTap: _busy ? null : _openReport,
        ),
      ],
    );
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: content),
        SettingsBottomAction(
          description: kIsWeb
              ? l10n.diagnosticsShareSubtitle
              : l10n.diagnosticsEmailSubtitle,
          onPressed: _busy ? null : (origin) => _openReport(mailOrigin: origin),
          child: Text(
            kIsWeb ? l10n.diagnosticsShare : l10n.diagnosticsEmail,
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}
