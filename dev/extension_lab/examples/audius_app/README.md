# Audius 音乐源示例

一个可以搜歌、翻页和播放的独立 Flutter 应用，支持 iOS、Android 和 macOS。曲库逻辑来自运行时加载的 `audius.musaic`。首次启动使用随附的签名包，之后可以从应用文档目录更换扩展。

<img src="../../docs/audius-example.png" width="320" alt="iPhone 模拟器中 Disclosure 的搜索结果和带进度条的播放器">

## 在模拟器上运行

从 Musaic 仓库根目录执行。先用 Xcode 启动一台 iPhone 模拟器，在 `flutter devices` 的结果中复制其 ID。

```sh
mise install
cd dev/extension_lab
dart pub get
dart run bin/prepare.dart
cd examples/audius_app
flutter pub get
flutter devices
flutter run -d <模拟器ID>
```

最后一个参数也可以换为 `macos` 或已启动的 Android 模拟器 ID。每次重新签发随附的示例包后，重新运行应用以更新 assets。替换文档目录里的包则只需在界面点「重新加载扩展」。

1. 点「设置网络权限」，勾选「曲库与搜索」并应用。首页会加载本周热门，底部可加载下一页。
2. 输入歌曲或艺人名，用键盘搜索键提交。试试 `disclosure`。点搜索框右侧的叉号可返回热门。
3. 点一首可播放的歌，勾选「音频节点」和「媒体存储」。等待载入后，可暂停、继续、拖动进度或切换歌曲。标有「暂不可播放」的条目无法播放。
4. 从右上角盾牌撤销媒体授权，当前下载或播放会停止。保留曲库授权仍可搜索。点击右上角重载会新建会话，并清空授权。

示例只访问公开曲目，无需 API key 或登录。宿主将已授权的音频分块写入会话临时文件，播放器可在下载期间起播。跳到尚未下载的部分时会等待相应数据到达。单曲上限 32 MiB，切歌或撤权会停止传输并移除临时文件。私人曲库、付费解锁和离线收藏未包含在这个示例中。

连续提交多个搜索时，已开始的一笔会结束，随后显示最新查询。重复读取同一曲目区间会使用本次下载的文件。[首播与搜索基准](../../docs/platform-compatibility.md#音频首播与连续搜索的性能对照)

## 重现播放器验收

在此目录执行。测试会访问实时 Audius 服务，从初始未授权状态操作 UI，检查热门、翻页、搜索、播放进度、暂停、恢复、跳转和撤权停播。公开曲库及节点可能随时间变化。

```sh
flutter analyze
flutter test -d <模拟器ID> integration_test/live_audius_test.dart integration_test/reload_test.dart --reporter expanded
```

构建 Android ARM64 和 macOS 的 Release 示例时，在本目录串行运行以下命令。使用普通构建命令会按当前模式刷新原生依赖注册表。

```sh
flutter build apk --release --target-platform android-arm64
flutter build macos --release
```

查看 [使用手册](../../docs/usage.md) 了解独立开发、签名、调试、换包和排错。扩展代码在 [audius_extension](../audius_extension)，播放器和权限交互在 [lib](lib)。
