# 画布性能测试

在仓库根目录运行。选择接好且已解锁的 Android 或 iOS 真机。Flutter 会将测试目标安装到所选设备。

```sh
flutter drive --profile -d <device-id> \
  --driver=test/features/canvas/performance/driver.dart \
  --target=test/features/canvas/performance/canvas_benchmark.dart
```

每个样本先用 30 帧从 1 倍缩至 0.4 倍，再以相同的斜向轨迹平移 300 帧，最后注入双指放大和单指拖动事件。测试使用实际画布、封面管线和切源动画包装组件。网络由设备回环服务器提供，本地媒体读取由测试替身提供，运行不需要 Audius 账号或私人曲库。

| 样本 | 条件 |
| --- | --- |
| cached | 应用内专辑图已预热 |
| localMissing | 64 张明确没有图片地址的本地专辑 |
| mediaStore | 64 张本地封面，读取延迟 200 毫秒，混合成功、首次空值和持续空值 |
| onlineSlow | 64 张网络封面，分别延迟 600 毫秒和 6 秒 |
| onlineRetry | 同一张封面在画布重复出现，服务器首次返回 503，随后返回有效图片 |
| corruptFile | 首次 HTTP 200 返回损坏图片，随后返回有效图片 |
| onlineMissing | 64 张封面持续返回 503 |
| mixed | 64 张封面，快慢响应混排，三分之一成功，其余返回 503 |

结果写入 `build/canvas-performance.json`。每段轨迹分别报告 UI 与光栅耗时的 P50、P95、P99（微秒）、超过当前刷新周期的帧数，以及相邻 VSync 间隔超过 1.5 个刷新周期的次数。网络恢复用例还会验证当前视口自动显示封面。比较两次结果时，使用相同设备、刷新率、系统无障碍设置和电源模式。
