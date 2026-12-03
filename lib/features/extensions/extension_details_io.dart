import 'dart:async';

import 'package:material_ui/material_ui.dart' hide Page;
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/extensions/extension_library.dart';
import '../../services/extensions/extension_session.dart';
import '../../storage/extensions/installed_extension.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../ui/widgets/settings_section_heading.dart';

void openExtensionDetails(
  BuildContext context,
  ExtensionLibrary library,
  InstalledExtension entry, {
  Future<ExtensionSession> Function(ExtensionLibrary, String) openSession =
      ExtensionSession.open,
}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _ExtensionDetails(
        library: library,
        entry: entry,
        openSession: openSession,
      ),
    ),
  );
}

class _ExtensionDetails extends StatefulWidget {
  const _ExtensionDetails({
    required this.library,
    required this.entry,
    required this.openSession,
  });
  final ExtensionLibrary library;
  final InstalledExtension entry;
  final Future<ExtensionSession> Function(ExtensionLibrary, String) openSession;
  @override
  State<_ExtensionDetails> createState() => _ExtensionDetailsState();
}

class _ExtensionDetailsState extends State<_ExtensionDetails> {
  ExtensionSession? _session;
  late final void Function() _stop;
  final _text = TextEditingController();
  bool _busy = true;
  MusicCapability? _kind;
  ExtensionUser? _user;
  Page<CatalogItem>? _page;
  CatalogQuery _query = const CatalogQuery();

  @override
  void initState() {
    super.initState();
    final id = widget.entry.id;
    final revision = widget.library.revisionOf(id);
    _stop = effect(() {
      if (!widget.library.enabled.value ||
          !widget.library.installed.value.any((entry) => entry.id == id) ||
          widget.library.revisionOf(id) != revision) {
        final session = _session;
        _session = null;
        if (session != null) unawaited(session.close());
        if (mounted) {
          setState(() {
            _user = null;
            _page = null;
          });
        }
      }
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final session = await widget.openSession(widget.library, widget.entry.id);
      if (!mounted) {
        await session.close();
        return;
      }
      _session = session;
      _kind = session.collections.firstOrNull;
    } catch (_) {
      // An inline retry remains available after a failed load.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    final wasSignedIn = _session?.account?.signedIn == true;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error, stack) {
      if (mounted) {
        assert(() {
          debugPrintStack(
            label: 'Extension action failed (${error.runtimeType})',
            stackTrace: stack,
            maxFrames: 12,
          );
          return true;
        }());
        showAppNotification(
          context,
          message: AppLocalizations.of(context).extensionActionFailed,
          type: AppNotificationType.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (wasSignedIn && _session?.account?.signedIn != true) {
            _user = null;
            _reset();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _stop();
    _text.dispose();
    final session = _session;
    if (session != null) unawaited(session.close());
    super.dispose();
  }

  String _label(AppLocalizations l, MusicCapability kind) => switch (kind) {
    MusicCapability.artists => l.extensionArtists,
    MusicCapability.playlists => l.extensionPlaylists,
    MusicCapability.tracks => l.extensionTracks,
    MusicCapability.artwork => l.extensionArtwork,
    _ => l.extensionAlbums,
  };
  Future<void> _fetch(CatalogQuery query) async {
    final session = _session!, kind = _kind!;
    final result = await session.query(kind, query);
    if (!mounted || session != _session) return;
    _query = query;
    _page = result;
  }

  Future<void> _connect(ExtensionAccount account) async {
    if (account.config is! TokenAccountConfig) {
      await account.signIn(network: _session!.host.network);
      return;
    }
    final l = AppLocalizations.of(context);
    var input = '';
    final token = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.extensionToken),
        content: TextField(
          autofocus: true,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(helperText: account.config.apiOrigin),
          onChanged: (value) => input = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, input.trim()),
            child: Text(l.extensionConnect),
          ),
        ],
      ),
    );
    if (token != null && mounted) await account.signInWithToken(token);
  }

  void _reset() {
    _page = null;
    _query = const CatalogQuery();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), session = _session;
    final account = session?.account;
    final settings = account?.config;
    final needsLoginGrant =
        settings is CookieAccountConfig &&
        account?.signedIn != true &&
        !session!.host.network.permits(
          'GET',
          settings.apiOrigin + settings.sessionPath,
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.entry.name),
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(PhosphorIcons.caretLeft),
          onPressed: () => Navigator.maybePop(context),
        ),
      ),
      body: SafeArea(
        child: ListView(
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (session == null && !_busy)
              ListTile(
                title: Text(l.extensionLoadFailed),
                trailing: IconButton(
                  tooltip: l.extensionRetry,
                  icon: const Icon(PhosphorIcons.arrowsClockwise),
                  onPressed: () => _run(_load),
                ),
              ),
            if (session != null) ...[
              if (account != null) ...[
                SettingsSectionHeading(l.extensionAccount),
                ListTile(
                  title: Text(
                    account.signedIn
                        ? (_user?.name ?? l.extensionSignedIn)
                        : l.extensionConnect,
                  ),
                  subtitle: Text(
                    [
                      if (settings is CookieAccountConfig &&
                          settings.loginOrigin != settings.apiOrigin)
                        l.extensionCookieOrigins(
                          settings.loginOrigin,
                          settings.apiOrigin,
                        )
                      else
                        account.config.apiOrigin,
                      if (settings is CookieAccountConfig)
                        l.extensionCookieNames(settings.cookieNames.join(', ')),
                      if (needsLoginGrant) l.extensionCookieGrant,
                      if (account.config.authorizationEndpoint.isNotEmpty &&
                          Uri.parse(account.config.authorizationEndpoint)
                                  .origin !=
                              account.config.apiOrigin)
                        Uri.parse(account.config.authorizationEndpoint).origin,
                      if (account.config.scopes.isNotEmpty)
                        account.config.scopes.join(' '),
                    ].join('\n'),
                  ),
                  onTap: _busy || needsLoginGrant
                      ? null
                      : () => _run(() async {
                          if (!account.signedIn) await _connect(account);
                          if (!account.signedIn) return;
                          if (session.host.network.rules.indexed.any(
                            (r) =>
                                r.$2.origin == account.config.apiOrigin &&
                                session.host.network.isGranted(r.$1),
                          )) {
                            _user = await session.instance.currentUser();
                          }
                        }),
                ),
                if (account.signedIn)
                  ListTile(
                    title: Text(l.extensionDisconnect),
                    onTap: _busy
                        ? null
                        : () => _run(() async {
                            await account.signOut();
                            _user = null;
                            _reset();
                          }),
                  ),
              ],
              if (session.host.network.rules.isNotEmpty)
                SettingsSectionHeading(l.extensionNetwork),
              for (final (index, rule) in session.host.network.rules.indexed)
                SwitchListTile(
                  key: ValueKey('extension-network-rule-$index'),
                  title: Text(rule.origin),
                  subtitle: Text(
                    '${rule.methods.map((m) => m.name.toUpperCase()).join(', ')}  ${rule.paths.join(', ')}',
                  ),
                  value: session.host.network.isGranted(index),
                  onChanged: _busy
                      ? null
                      : (allow) => setState(() {
                          if (allow) {
                            session.host.network.grant(index);
                          } else {
                            session.host.network.revoke(index);
                            _user = null;
                            _reset();
                          }
                        }),
                ),
              if (_kind != null) ...[
                SettingsSectionHeading(l.extensionCatalog),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final kind in session.collections)
                        ChoiceChip(
                          label: Text(_label(l, kind)),
                          selected: kind == _kind,
                          onSelected: _busy
                              ? null
                              : (_) => setState(() {
                                  _kind = kind;
                                  _reset();
                                }),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    controller: _text,
                    enabled: !_busy,
                    decoration: InputDecoration(
                      labelText: l.extensionQuery,
                      suffixIcon: IconButton(
                        tooltip: l.extensionBrowse,
                        icon: const Icon(PhosphorIcons.magnifyingGlass),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => _fetch(CatalogQuery(text: _text.text)),
                              ),
                      ),
                    ),
                    onSubmitted: (text) =>
                        _run(() => _fetch(CatalogQuery(text: text))),
                  ),
                ),
                if (_page?.items.isEmpty == true)
                  ListTile(title: Text(l.extensionNoResults)),
                for (final item in _page?.items ?? <CatalogItem>[])
                  ListTile(
                    title: Text(item is MusicEntity ? item.title : item.ref.id),
                    subtitle: Text(
                      item is ArtworkReference ? item.url : item.ref.id,
                    ),
                    onTap: _busy
                        ? null
                        : () {
                            final target = switch (item.ref.kind) {
                              MusicResourceKind.artist =>
                                MusicCapability.albums,
                              MusicResourceKind.album ||
                              MusicResourceKind.playlist =>
                                MusicCapability.tracks,
                              _ => MusicCapability.artwork,
                            };
                            if (!session.collections.contains(target) ||
                                item is ArtworkReference) {
                              return;
                            }
                            setState(() {
                              _kind = target;
                              _text.clear();
                              _reset();
                            });
                            _run(() => _fetch(CatalogQuery(parent: item.ref)));
                          },
                  ),
                if (_page?.nextCursor case final String cursor)
                  ListTile(
                    title: Text(l.extensionNextPage),
                    onTap: _busy
                        ? null
                        : () => _run(
                            () => _fetch(
                              CatalogQuery(
                                text: _query.text,
                                parent: _query.parent,
                                limit: _query.limit,
                                cursor: cursor,
                              ),
                            ),
                          ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
