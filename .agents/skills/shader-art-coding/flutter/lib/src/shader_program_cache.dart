import 'dart:ui' as ui;

/// 合并同一资源的并发加载；只共享程序，不共享可变 uniform 状态。
class ShaderProgramCache {
  ShaderProgramCache({this.maximumEntries = 32})
      : assert(maximumEntries > 0);

  static final ShaderProgramCache shared = ShaderProgramCache();

  final int maximumEntries;
  final Map<String, Future<ui.FragmentProgram>> _programs = {};

  Future<ui.FragmentProgram> load(String asset) {
    // 重新插入使最近访问的资源留在末尾，限制长期使用时的缓存数量。
    final cached = _programs.remove(asset);
    if (cached != null) {
      _programs[asset] = cached;
      return cached;
    }

    late final Future<ui.FragmentProgram> future;
    future = ui.FragmentProgram.fromAsset(asset).catchError(
      (Object error, StackTrace stackTrace) {
        // 失败不能永久污染缓存；只删除本次请求，避免误删后续重试。
        if (identical(_programs[asset], future)) _programs.remove(asset);
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _programs[asset] = future;
    while (_programs.length > maximumEntries) {
      _programs.remove(_programs.keys.first);
    }
    return future;
  }

  /// FragmentProgram 没有公开的 dispose；释放缓存引用即可。
  void evict(String asset) => _programs.remove(asset);
  void clear() => _programs.clear();
}
