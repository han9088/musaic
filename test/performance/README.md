# Musaic 交互性能测试

在仓库根目录运行。全套测试共用一个设备端入口、同一套 Flutter 引擎帧统计和一个 JSON 报告。将测试用手机解锁、竖屏放置，并启用系统动画。Flutter 会把测试目标安装到所选设备。

```sh
flutter drive --profile -d <device-id> \
  --target=test/performance/benchmark.dart \
  --driver=test/performance/driver.dart
```

默认运行画布、Cover Flow、首页和 Audius 四组。单测一组时，在同一条命令里加 `--dart-define=PERF_SUITE=audius`，也可选 `canvas`、`coverflow` 或 `home`。测试使用应用内专辑、回环 HTTP 服务和可控的本地媒体数据，生成的手势经过应用的实际手势识别器。首次使用引导使用测试进程的内存偏好设置。

要在设备当前网络上使用 Audius 公共热门专辑及其原始封面，可单跑 `--dart-define=PERF_SUITE=audiusLive`，或给全套命令加 `--dart-define=PERF_INCLUDE_LIVE_AUDIUS=true`。在线目录或服务访问失败会使该项失败。对比代码版本时，使用默认的可重复样本。

## 样本

| 功能 | 样本 | 采样内容 |
| --- | --- | --- |
| 画布 | `cached`、`localMissing` | 一张预热封面反复出现，或 64 张本地专辑全无封面 |
| 画布 | `mediaStore` | 64 张本地封面，读取延迟 200 ms，覆盖成功、首次为空、持续为空 |
| 画布 | `onlineSlow`、`mixed`、`onlineMissing` | 64 张网络封面，600 ms / 6 s 快慢混排、三分之一成功或持续返回 503 |
| 画布 | `onlineRetry`、`corruptFile` | 首次返回 503 或损坏图片，验证原视口重新请求并成功解码 |
| 画布 | `largeLibrary`、`xerox` | 512 条专辑记录复用内置封面，以及 Xerox 模式下的内置曲库 |
| Cover Flow | `original`、`missing`、`mixed`、`xerox` | 原图、全无封面、慢速网络混合失败和 Xerox 四种条件下，分别测量同一手势急反向、三次连续短扫、快速拖动和松手后 500 ms 的惯性 |
| Cover Flow | `trackList` | 竖屏上推中央专辑翻面、滚动 80 首曲目的列表、下拉翻回，检查翻面终点与实际滚动偏移 |
| 首页 | `layoutDefault`、`layoutMinimum` | 分别从 1 倍及 0.4 倍画布开始，点击首页布局按钮，往返四轮，分别记录画布进入 Cover Flow 和返回画布的转场 |
| 首页画布 | `minimumZoomPan` | 0.4 倍下手指拖动后急反向，松手后测量首页画布真实惯性漂移的前 450 ms |
| 首页 | `settingsSheet` | 从播放胶囊上拉设置到第一档，随后关闭面板；分别测开合动画 |
| Audius 切源 | `coldMixed` | 从首页音乐源选择器切到 24 张热门专辑。四分之一没有封面地址，四分之一的请求一直挂起到最小缩放拖动与惯性结束，四分之一先返回 503 再成功，其余正常 |
| Audius 切源 | `failedCovers` | 同样从首页切源，所有封面持续返回 503，检查发生重试时的拖动、缩放和布局切换 |
| Audius 公网 | `trending`（可选） | 使用应用的默认 Audius 提供器访问公共热门专辑，在当时的网络和缓存条件下执行同一组交互 |

Audius 各样本分别记录切源转场、双指缩到 0.4 倍、最小缩放急反向拖动、松手后 450 ms 惯性、进入 Cover Flow、横扫换封面。报告还包含点击到切换完成的总耗时和专辑数。可重复样本只替换测试域名的 HTTP 响应，实际走 Audius SDK、专辑映射、封面缓存、解码和重试。混合样本校验拖动时仍有未完成的请求，并确认首次 503 的封面在同一音乐源内重新收到成功响应。

画布独立组每个样本都先用 30 个显示帧从 1 倍缩至 0.4 倍，再以同一条斜向轨迹平移 300 帧，最后注入双指放大和单指拖动。前两段直接驱动相机，可在不同版本间复用相同轨迹。封面恢复、翻面、滚动、惯性和布局切换都有状态断言。

## 报告与回归阈值

全套报告写入 `build/performance/all.json`。单组报告使用对应组名，例如 `build/performance/coverflow.json`。控制台逐段输出摘要。每段统计都以引擎的 VSync 起点归入对应手势时间窗口，并等待光栅线程上报完毕。同一阶段多次测量时合并各轮的帧，轮次之间的空档不计入 VSync 间隔。

| 指标 | 含义 |
| --- | --- |
| `frames`、`refreshHz`、`budgetUs` | 实际采到的总帧数、设备报告的刷新率和每帧预算。每轮必须有帧，合计少于 8 帧会令该阶段失败 |
| `uiUs`、`rasterUs` | UI 与光栅线程耗时的 P50 / P95 / P99，单位为微秒 |
| `overBudgetFrames` | UI 或光栅耗时超出一个刷新周期的帧数，同一帧只计一次 |
| `vsyncGapsOver1_5Budgets` | 相邻采样帧的 VSync 间隔超过 1.5 个刷新周期的次数；含有意停顿的手势也可能产生间隔 |

默认保存测量值并检查采样和交互。固定设备的回归任务可以按团队基线设置 `PERF_MAX_OVER_BUDGET_PERCENT`，例如在上述命令前加 `PERF_MAX_OVER_BUDGET_PERCENT=10`。若任一阶段的超预算帧占比高于 10%，驱动会在报告落盘后返回失败并列出阶段。这个数值仅为用法示例。前后对比应使用同一台真机、同一 Profile 构建模式、刷新率和无障碍设置。

## 其他性能工具

- Android 同进程渲染器对照入口为 `test/performance/canvas/renderer_comparison.dart`。用 `flutter run --profile -d <device-id> -t test/performance/canvas/renderer_comparison.dart` 启动，按日志中的坐标输入点击、长按和拖动。它比较 widget 网格与精灵图渲染器，包含像素差异、惯性和漂移，需单独运行。
- 原画布专用命令仍可使用 `test/features/canvas/performance/` 下的入口，并继续写入 `build/canvas-performance.json`。
- 扩展实验室的验签和加载耗时使用独立 Dart 工具及依赖，见 [扩展实验室](../../dev/extension_lab/README.md) 和 [加载基准](../../dev/extension_lab/tool/benchmark_load.dart)。
