# Musaic 扩展使用手册

## 第一次运行

所需环境为 Dart 3.14 和 Flutter 3.50.1，仓库根目录的 `mise.toml` 固定了版本。iOS 模拟器需要 Xcode，Android 需要 Android SDK 和已启动的模拟器。

```sh
# 在 Musaic 仓库根目录执行
mise install
cd dev/extension_lab
dart pub get
dart run bin/prepare.dart
dart run bin/extension.dart inspect .lab/inbox/audius.musaic .lab/trust.pub
```

生成的扩展在 `.lab/inbox/`。文件使用 **.musaic** 后缀，例如 `hello.musaic` 和 `audius.musaic`。第一次准备时会创建本地 Ed25519 签名私钥 `.lab/builder.key` 和公钥 `.lab/trust.pub`，后续构建复用它们。Flutter 应用仅打包公钥和已签名的示例。移动或删除私钥前应有自己的备份；更换信任公钥需要重建宿主。

```sh
cd examples/audius_app
flutter pub get
flutter devices
flutter run -d <模拟器ID>
```

在桌面可用 `flutter run -d macos`。界面的实际操作和播放器验收命令见 [Audius 示例](../examples/audius_app/README.md)。

## 写自己的第一个扩展

回到 `dev/extension_lab` 目录。下面的命令把最小的 Hello 扩展复制到独立开发目录，校验 Dart 配置、编译产物并调用它。该例不需要网络权限。

```sh
mkdir -p .lab/my-source
cp examples/hello_extension/config.dart examples/hello_extension/extension.dart .lab/my-source/
dart run bin/extension.dart analyze .lab/my-source
dart run bin/extension.dart build .lab/my-source .lab/my-source.musaic .lab/builder.key
dart run bin/extension.dart inspect .lab/my-source.musaic .lab/trust.pub
dart run bin/extension.dart call .lab/my-source.musaic .lab/trust.pub hello
```

最后一条命令的标准输出为 `"Hello from MUSAIC Extension"`。把 `extension.dart` 里的问候语改成自己的文字，修改 `config.dart` 中的版本号，再执行 build 和 call，即可看到新版本的结果。分发物是签名后的文件；私钥由构建者保管。

编写音乐源时，先看 [最小搜索扩展](../examples/music_source_extension)，再看 [Audius 扩展](../examples/audius_extension)。按下面的对应关系修改这两个文件。

| 在 config.dart 声明 | 在入口类实现 | 宿主收到的内容 |
| --- | --- | --- |
| `MusicCapability.search` | `SearchCapability.search(String)` | 版本化曲目列表，曲目标识包含来源和实体类型 |
| `search` 与 `pagedSearch` | `PagedSearchCapability.searchPage(SearchPageRequest)` 与 `search` | 本页和可选的下一页游标；游标为空表示结束 |
| `MusicCapability.playback` | `PlaybackCapability.resolve(ResourceId)` | 与请求 ID 一致的 HTTPS 播放地址，可带过期时间 |
| `NetworkPermission` | 通过初始化时收到的 `context.request(method, url)` 访问服务 | 状态码和文本响应；请求须匹配一条已授权的规则 |

入口类实现 `MusicSourceExtension`，保留 `initialize` 和 `dispose`。一般扩展直接导入公开 SDK。Audius 的编译配置额外开放一个窄接口 `tracksFor(context)`，编译器从仓库的 [audius_sdk](../../../packages/audius_sdk) 取得曲目 API、模型和解析源码，一起编入字节码。SDK 的传输在这里接到 Host API。Flutter 示例只依赖 Musaic 契约、Runtime 和本地播放器。新增第三方 Dart 包时，构建者需要明确支持其依赖和运行能力。[静态配置与导入规则](dart-configuration.md)

## 通过命令行调试 Audius

在 `dev/extension_lab` 运行。每次 `call` 都是新实例，默认授权为空。先用 `inspect` 获取可信配置内的规则顺序，再用 `--grant=N` 逐条授权。

```sh
dart run bin/extension.dart call .lab/inbox/audius.musaic .lab/trust.pub searchPage '{"query":"","limit":2}' --grant=0
dart run bin/extension.dart call .lab/inbox/audius.musaic .lab/trust.pub searchPage '{"query":"disclosure","limit":2}' --grant=0
dart run bin/extension.dart call .lab/inbox/audius.musaic .lab/trust.pub searchPage '{"query":"disclosure","limit":2,"cursor":"[\"disclosure\",2]"}' --grant=0
```

不传 `--grant=0` 会得到网络拒绝。空查询表示本周热门，非空查询搜索曲目。分页应原样传回上一页的 `nextCursor`，并保留原查询。曲目的 `extra` 包含艺人、秒数和可播放状态。可以把搜索结果中一条可播放曲目的 `id` 代入下面命令；获得的是临时媒体地址，请勿把含签名的查询串写入公开日志。

```sh
dart run bin/extension.dart call .lab/inbox/audius.musaic .lab/trust.pub resolve '{"sourceId":"audius","kind":"track","id":"替换为曲目ID"}' --grant=0
```

示例包的规则 0 用于 Audius 曲库，规则 1 用于音频节点，规则 2 用于当前媒体存储域。宿主逐跳检查域名、方法和路径，播放器通过仅绑定 127.0.0.1 的临时地址按区间读取文件。曲目只从公网下载一次，已写入的部分可以立即播放或重复读取。切歌或撤权会关闭该地址并移除临时文件。服务将媒体迁移到新域名时，开发者需要核实新节点、更新配置、签名并由用户重新授权。

## 在 iOS 模拟器动态换包

先启动一次示例。下面的命令从 `dev/extension_lab` 执行，适用于只有一个已启动 iOS 模拟器的环境。也可以把 `booted` 换成指定模拟器 UDID。

```sh
mkdir -p .lab/audius-update
cp examples/audius_extension/config.dart examples/audius_extension/extension.dart .lab/audius-update/
# 编辑 .lab/audius-update/config.dart，把版本改成 1.0.1
dart run bin/extension.dart build .lab/audius-update .lab/audius-update.musaic .lab/builder.key
app_data="$(xcrun simctl get_app_container booted com.deskbtm.extensionlab.audiusExample data)"
cp .lab/audius-update.musaic "$app_data/Documents/audius.next"
mv "$app_data/Documents/audius.next" "$app_data/Documents/audius.musaic"
```

回到 UI 点右上角「重新加载扩展」。来源切换为「文档目录」，版本显示新值，重新勾选所需权限后即可播放。外部包必须使用受信任的公钥对应的密钥签名，ID 为 `audius`，并实现搜索、分页和播放。覆盖文件验签或初始化失败时，当前已运行的实例可以继续使用。若应用冷启动时发现无效文件，界面会显示加载失败。将覆盖文件改名为 `audius.disabled`，再点重载，就会恢复随附示例。

## 验证与排错

| 现象 | 检查方式 |
| --- | --- |
| 构建找不到 assets | 在实验根目录执行 `dart pub get` 和 `dart run bin/prepare.dart`，再进入 Flutter 示例运行。 |
| 扩展加载失败 | 用同一个 trust.pub 执行 inspect，检查 ID、能力和 XVC/107 格式。模拟器文档目录中的文件优先于 assets。 |
| 可以搜歌但点歌无法播放 | 在盾牌里查看两条媒体规则；确认曲目对公众开放，或换另一首较短的公开曲目。 |
| 首次播放等待、网络失败或超时 | 可以边下载边播放，跳到尚未下载的部分时需要等待。下载时可切歌或停止。宿主限制单曲 32 MiB，要求公网 IPv4、受信任的 TLS 和允许的重定向。遇到 429 请稍后重试。若实例调用已超时终止，用右上角重载并重新授权。 |
| 想离线验证逻辑 | 在实验根目录执行 `dart test test --reporter expanded`。覆盖签名、Runtime、会话授权、游标、受限曲目和服务异常。 |
| 想验证真实网络与播放 | 在 Flutter 示例目录执行 `flutter test -d <设备ID> integration_test/live_audius_test.dart --reporter expanded`。需要可连接公网的设备或模拟器。 |

独立测试宿主的三平台安装命令和已有验收数据在 [平台验证记录](platform-compatibility.md)。实验针对本地签名包验证，正式分发前还需评估商店审核、密钥生命周期和外部扩展发布策略。[分发评估](runtime-evaluation.md)
