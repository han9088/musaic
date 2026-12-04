# 平台验证与复现

以下验收分别运行于 2026-12-02 和 2026-12-03。宿主使用 Flutter 3.50.1，扩展工具使用 Dart 3.14.0。执行器为 dart_eval 1.0.1，二进制格式 XVC/107。运行模式来自宿主的 kReleaseMode。投递工具要求结果携带本次唯一标识，防止把容器中的旧回执当作成功。

## Record Shelf 跨子域 Cookie 登录

2026-12-03，iPhone 18 Pro、iOS 27.2 模拟器运行主应用实验室。Maestro 在原生 WKWebView 连续完成以下三次网页登录。本机 Record Shelf 测试服务使用两个证书校验通过的 HTTPS 主机。

| 登录站点的响应 | WebView 为 API 匹配的指定 Cookie 数量 | 资料和私有歌单 |
| --- | ---: | --- |
| 同时设置父域会话和同名的登录主机专属 Cookie | 1 | 均返回 200，重新打开详情后仍可查询 |
| 只设置登录主机专属 Cookie | 0 | 保持未登录，私有 API 请求数为 0 |
| 303 跳转至 API 主机，由 API 设置 host-only Cookie | 1 | 均返回 200 |

测试还核对了使用相同域名和账号配置的另一插件仍处于未登录状态，退出后主应用的音源选择保持原值。[配置、签名包与自动化运行命令](catalog-and-accounts.md#运行非-audius-验收)

## Audius 独立示例

2026-12-02，使用真实 Audius 公开服务和随附的签名包，在三个平台的 Debug 示例上完成热门榜、翻页、搜索、解码、暂停、恢复及撤权停播。搜索词为 `disclosure`。当次返回的曲目是 Disclosure 的《Arachnids [Extended Mix]》，ID 为 `rEdqpyZ`。测试检查播放器实际进度推进，并在暂停后核对进度稳定。下列为实测值。

| 环境 | 播放器时长 | 播放开始后的采样位置 |
| --- | --- | --- |
| iPhone 18 Pro / iOS 27.2 模拟器 | 5:20.543 | 0.926 秒 |
| Android ARM64 / API 36.1 模拟器 | 5:20.568 | 0.977 秒 |
| macOS / Apple Silicon | 5:20.543 | 1.021 秒 |

iOS 模拟器还从 UI 操作进度条并核对播放器跳转。iOS 模拟器和 macOS 的换包测试覆盖随附包、损坏覆盖文件、恢复有效覆盖包及移走覆盖包。Mac 首次运行时，缓存根目录可能尚未创建，宿主现在会先创建目录再写入临时音频。

实验工程的 25 项离线测试全部通过，涵盖真实扩展编译与解释执行、在途请求撤权、并发卸载、服务异常、分页、受限曲目、音频重定向与切歌取消。另外 6 项播放器数据源测试覆盖提前读取、跳转、未知长度、断流、撤权和回环端点。公网查询另行验证了使用手册的热门、搜索和下一页命令。可直接从 [图文使用说明](../examples/audius_app/README.md) 复现。

Android 和 macOS 都构建了独立 Audius 示例的 Release 应用。另在 Android ARM64 模拟器安装正式入口的 Release APK，手动逐项授权，点击热门榜中的《Fer Bronckers - Drunken Banana》。播放器显示进度 2:26，曲长 4:58。[Android Release 实际播放画面](audius-android-release.png)

## 音频首播与连续搜索的性能对照

在同一台 iPhone 18 Pro 模拟器、同一条公开曲目 `rEdqpyZ` 上测量。计时从点「应用权限」开始，到原生播放器的播放位置超过 800 ms 为止，包含曲目解析、联网和启动解码；测试不统计编译或安装时间。音频文件共 12,823,994 字节。

| 测量 | 原实现 | 分块写入与播放 |
| --- | ---: | ---: |
| iOS 首播（优化前 1 次、优化后 2 次成功验收） | 16.605 秒 | 5.834 秒、7.204 秒 |
| 达到上述播放位置时已下载 | 12,823,994 字节 | 376,832 与 524,288 字节（2.9% 和 4.1%） |
| 12 次连续搜索实际执行的曲库请求 | 12 次 | 2 次 |

Android 模拟器和 macOS 也使用同一首歌完成了播放、暂停、恢复、跳转和撤权停播，首播分别为 4.747 秒和 6.083 秒。另在 Android 模拟器的 Release APK 中以正式入口播放了《Fer Bronckers - Drunken Banana》，观察到进度 0:58 / 4:58。公网时间会随节点与网络变化。可重复验证的行为是，文件后半段还未到达时，播放器已经可以读取前段。请求尚未下载的区间会等待相应字节。客户端读取与宿主写入都有背压，同一首歌只启动一次上游下载。

搜索采用受控传输，每笔响应延迟 25 ms，保留同一个已签名的 Audius 扩展和解释器。首笔进行中再提交 11 次，原实现逐一执行，计时 472 ms。优化后执行首笔和最后一笔，其余失效请求不会进入解释器，末次完整验收为 100 ms，此前复测为 139–180 ms。已执行的分页请求仍使用自己的游标和会话授权。

加载基准用本机 Dart JIT 对 95,827 字节的签名包预热 1 次，再创建并销毁 15 个独立会话。基线的读取与验签中位数为 2.683 ms，启动实例为 3.342 ms。此次改动保留逐次验签和实例隔离。该基准与 Flutter 整体冷启动分别测量。

在实验根目录准备好签名包后，用以下命令复测。

```sh
dart run tool/benchmark_load.dart
cd examples/audius_app
flutter test test
flutter test -d <模拟器ID> integration_test/search_burst_test.dart --reporter expanded
flutter test -d <模拟器ID> integration_test/live_audius_test.dart --reporter expanded
```

## 通用测试宿主的验收结果

| 目标 | 运行环境 | 构建与执行结果 |
| --- | --- | --- |
| Android Release | Android 16 / API 36.1，官方 ARM64 模拟器 | Release APK 安装并启动，19/19 通过，回执 release=true |
| macOS Release | macOS 27.2.1，Apple Silicon | 本机运行 Release 应用，19/19 通过，回执 release=true |
| iOS 模拟器 | iPhone 18 Pro，iOS 27.2 | Debug 宿主安装并启动，19/19 通过，回执 release=false |
| iOS 设备 Release | 通用 iOS arm64，Xcode 27.2 | Release 构建与 codesign 严格校验通过；本次仅在模拟器执行验收 |

三份宿主回执、逐项检查名称以及对应的 .musaic 文件摘要已存档。[原始验收数据](platform-results.json)

建立这份三端验收基线时，实验工程的 9 组专项测试全部通过。独立 Dart 工程和 Flutter 宿主静态分析均通过。通过独立 Dart SDK 的可执行文件，在移除 FLUTTER_ROOT 的环境下成功编译、签名并写出 Hello 包。使用签名的 Catalog 包实际发起已授权 GET，取得 example.com 的页面正文，验证了 DNS 地址筛选、固定 IP 建连和按原始域名验证 TLS 的链路。

Android 16 的实测发现，ADB shell 预先创建专属目录会导致应用读写被拒绝。投递工具已改为先启动宿主，让应用创建目录，再推送文件，并在干净安装后重新验证通过。

## 平台命令

先执行 [README](../README.md) 中的 `dart pub get` 与 `dart run bin/prepare.dart`。以下命令均从 musaic_extension 目录出发，平台构建串行执行。Android 需要已连接的 ARM64 真机或 ARM64 模拟器，iOS 模拟器需要已启动。

```sh
(cd test_host && flutter pub get)
(cd test_host && flutter build apk --release --target-platform android-arm64)
python3 tool/run_host.py android
(cd test_host && flutter build ios --simulator --debug)
python3 tool/run_host.py ios-simulator
(cd test_host && flutter build macos --release)
python3 tool/run_host.py macos
```

多台设备同时在线时，对投递工具传入 `--device` 和从 adb 或 simctl 枚举得到的 ID。Android 使用应用专属外部文件目录，Apple 平台使用应用容器内的 Documents。宿主从 `extension-lab/` 读出 hello.musaic、catalog.musaic 和 update.musaic，验签后执行。包文件不作为 Flutter assets 编译。宿主公钥发生变更时须重新构建。

iOS 真机 Release 在本机可用开发团队下通过 Xcode 自动签名。以下命令构建设备产物并校验，团队参数由本机提供。

```sh
cd test_host
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/ios/device-release -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$LAB_TEAM_ID" 'CODE_SIGN_IDENTITY=Apple Development' build
codesign --verify --deep --strict build/ios/device-release/Build/Products/Release-iphoneos/Runner.app
```

Flutter 的 iOS 模拟器只支持 Debug。此次实际运行 `flutter build ios --release --simulator` 返回 `Release mode is not supported for simulators.`。模拟器运行和设备 Release 构建提供两份独立证据。按照本次指定的设备选择，iOS 真机 AOT 的执行验收仍待补测。[Flutter 构建模式](https://docs.flutter.dev/testing/build-modes)

## 检查项目与限制

共同场景覆盖外部文件与签名、实例初始化与日志身份、同步及 Future 调用、平台信息、扩展异常、并发调用和实例状态隔离、卸载失效、更新版本重载、音乐搜索模型，以及未声明、未授权、匹配授权、错误路径、错误来源、错误方法、重定向、撤销。通过可计数的传输核对拒绝请求没有发生网络发送。公网连通性由独立 TLS 探针报告。

专项测试还覆盖动态配置、非法依赖、验签和损坏包、不可变元数据、模型版本和来源、错误产物格式、跨实例身份复用、CPU 忙循环中止与独立恢复、在途 Host 请求超时和取消。

## 下一阶段门槛

在准备正式接入之前，补齐 iOS 真机 Release 运行结果、确定可信构建与密钥撤销机制、评估进程级资源限制，并就音乐源分发和数据授权取得明确的 App Review 意见。详细限制与备选方案见 [技术调研](runtime-evaluation.md)。
