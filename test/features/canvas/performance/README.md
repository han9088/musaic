# 画布性能测试

[统一性能测试说明](../../../performance/README.md) 收录画布、Cover Flow 和首页转场的样本、运行命令、指标及回归阈值。

旧命令仍将画布报告写入 `build/canvas-performance.json`。

```sh
flutter drive --profile -d <device-id> \
  --driver=test/features/canvas/performance/driver.dart \
  --target=test/features/canvas/performance/canvas_benchmark.dart
```
