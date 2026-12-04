import 'package:material_ui/material_ui.dart';

import 'audius_controller.dart';

Future<void> editPermissions(
  BuildContext context,
  AudiusController controller,
) async {
  final rules = controller.config?.permissions;
  if (rules == null) return;
  final marked = {
    for (var i = 0; i < rules.length; i++)
      if (controller.granted(i)) i,
  };
  final result = await showDialog<Set<int>>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        title: const Text('网络权限'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('选择允许此扩展访问的地址。播放需要同时授权曲库和两个音频节点。'),
                for (final (i, rule) in rules.indexed)
                  CheckboxListTile(
                    key: ValueKey('rule-$i'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: marked.contains(i),
                    onChanged: (on) => refresh(() {
                      if (on == true) {
                        marked.add(i);
                      } else {
                        marked.remove(i);
                      }
                    }),
                    title: Text(switch (rule.origin) {
                      'https://api.audius.co' => '曲库与搜索',
                      'https://creatornode.audius.co' => '音频节点',
                      _ => '媒体存储',
                    }),
                    subtitle: Text(
                      '${rule.origin}\n${rule.methods.map((m) => m.name.toUpperCase()).join(", ")} ${rule.paths.join(", ")}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('apply'),
            onPressed: () => Navigator.pop(dialog, marked),
            child: const Text('应用权限'),
          ),
        ],
      ),
    ),
  );
  if (result != null) await controller.authorize(result);
}
