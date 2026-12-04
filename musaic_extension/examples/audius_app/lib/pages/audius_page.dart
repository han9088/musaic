import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/audius/audius_controller.dart';
import '../features/audius/permissions.dart';
import '../features/audius/player_bar.dart';

class AudiusPage extends StatefulWidget {
  const AudiusPage({super.key, this.controller});
  final AudiusController? controller;
  @override
  State<AudiusPage> createState() => _AudiusPageState();
}

class _AudiusPageState extends State<AudiusPage> {
  late final model = widget.controller ?? AudiusController();
  final input = TextEditingController();
  @override
  void initState() {
    super.initState();
    model.reload();
  }

  @override
  void dispose() {
    input.dispose();
    if (widget.controller == null) model.dispose();
    super.dispose();
  }

  Future<void> submit(String query) async {
    FocusScope.of(context).unfocus();
    await model.search(query);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final theme = Theme.of(context);
      final config = model.config;
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Audius',
                            style: theme.textTheme.headlineLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1.4,
                            ),
                          ),
                        ),
                        IconButton(
                          key: const Key('permissions'),
                          tooltip: '网络权限',
                          onPressed: config == null || model.loadingExtension
                              ? null
                              : () => editPermissions(context, model),
                          icon: const Icon(PhosphorIconsRegular.shieldCheck),
                        ),
                        IconButton(
                          key: const Key('reload'),
                          tooltip: '重新加载扩展',
                          onPressed: model.loadingExtension
                              ? null
                              : model.reload,
                          icon: const Icon(PhosphorIconsRegular.arrowClockwise),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                    child: Text(
                      config == null
                          ? '正在读取扩展'
                          : '${config.version}  ·  ${model.origin}  ·  audius.musaic',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      key: const Key('query'),
                      controller: input,
                      enabled: model.catalogGranted,
                      textInputAction: TextInputAction.search,
                      maxLength: 256,
                      onSubmitted: submit,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: '搜索歌曲或艺人',
                        prefixIcon: const Icon(
                          PhosphorIconsRegular.magnifyingGlass,
                        ),
                        suffixIcon: IconButton(
                          tooltip: '返回热门',
                          onPressed: !model.catalogGranted
                              ? null
                              : () {
                                  input.clear();
                                  submit('');
                                },
                          icon: const Icon(PhosphorIconsRegular.x),
                        ),
                        border: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(14)),
                        ),
                      ),
                    ),
                  ),
                  if (model.loadingPage || model.loadingExtension)
                    const LinearProgressIndicator(minHeight: 2),
                  if (model.error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              model.error,
                              key: const Key('error'),
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                          TextButton(
                            onPressed: config == null
                                ? model.reload
                                : model.retry,
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  if (!model.catalogGranted)
                    Expanded(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                '授权访问 Audius 曲库后，即可浏览热门歌曲和搜索。',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 16),
                              FilledButton(
                                key: const Key('grant'),
                                onPressed: config == null
                                    ? null
                                    : () => editPermissions(context, model),
                                child: const Text('设置网络权限'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                      child: Text(
                        model.query.isEmpty ? '本周热门' : '搜索结果',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (model.tracks.isEmpty && model.hasSearched)
                      const Expanded(child: Center(child: Text('没有找到歌曲')))
                    else
                      Expanded(
                        child: ListView.separated(
                          key: ValueKey(model.query),
                          itemCount:
                              model.tracks.length +
                              (model.cursor != null ? 1 : 0),
                          separatorBuilder: (_, _) => const Divider(
                            height: 1,
                            indent: 20,
                            endIndent: 20,
                          ),
                          itemBuilder: (context, i) {
                            if (i == model.tracks.length)
                              return TextButton(
                                key: const Key('more'),
                                onPressed: model.loadingPage
                                    ? null
                                    : () =>
                                          model.search(model.query, more: true),
                                child: const Text('加载更多'),
                              );
                            final track = model.tracks[i];
                            final available = track.extra['playable'] == true;
                            final artist = track.extra['artist'] as String?;
                            final seconds =
                                track.extra['durationSeconds'] as int?;
                            final selected =
                                model.current?.ref.id == track.ref.id;
                            return ListTile(
                              key: ValueKey('track-$i'),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              selected: selected,
                              enabled: available,
                              leading: SizedBox(
                                width: 26,
                                child: Center(
                                  child: selected
                                      ? Icon(
                                          PhosphorIconsRegular.musicNotes,
                                          color: theme.colorScheme.primary,
                                        )
                                      : Text(
                                          '${i + 1}'.padLeft(2, '0'),
                                          style: theme.textTheme.bodySmall,
                                        ),
                                ),
                              ),
                              title: Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                [
                                  if (artist != null && artist.isNotEmpty)
                                    artist,
                                  if (!available) '暂不可播放',
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: seconds == null
                                  ? null
                                  : Text(
                                      clockTime(seconds),
                                      style: theme.textTheme.bodySmall,
                                    ),
                              onTap: available
                                  ? () async {
                                      if (!model.mediaGranted)
                                        await editPermissions(context, model);
                                      if (mounted && model.mediaGranted)
                                        await model.playTrack(track);
                                    }
                                  : null,
                            );
                          },
                        ),
                      ),
                  ],
                  PlayerBar(model),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
