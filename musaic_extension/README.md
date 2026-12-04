# Musaic Extension Lab

在已构建的 Flutter 宿主上，从本地文件加载、执行和更新第三方 Dart 音乐源。实验目录拥有自己的依赖、签名信任根和三个平台的宿主。本次验证使用 Dart 3.14.0、Flutter 3.50.1 和 dart_eval 1.0.1。

插件编译、签名、本地安装、隔离执行和网络授权共用 [Extension Runtime（extrt）](../packages/extrt/README.md)。音乐源 SDK 和应用接入由本目录维护。

要为另一个 App 做同样的产品层，可以从一个独立的作者 SDK 和包格式开始，并逐项对照 Musaic 的实现。[基于 extrt 开发自己的插件系统](../packages/extrt/docs/custom-runtime.md)

## 开发自己的音乐源

从一个可离线查询曲目的扩展开始，编译和签名 `.musaic`，再用支持自有构建公钥的 Musaic 验证安装。插件可以自行设计本地数据结构，并决定哪些单曲、专辑或歌单进入音乐源播放列表。[音乐源扩展开发指南](docs/extension-development.md) · [从本地记录发布条目](docs/extension-development.md#从本地记录发布条目)

## 在主应用试用

打开设置 Sheet → 实验室 → 音乐源拓展，安装[签名的 Audius 示例包](examples/audius_extension/audius.musaic)，再到「音乐源」手动选择。竖屏画布和横屏 Cover Flow 都展示所选音乐源已发布的条目，原播放队列继续播放。[安装与切换](docs/usage.md#在-musaic-主应用中安装和切换)

## 第三方曲库与登录

[Deezer 公共曲库](examples/deezer_catalog/deezer.musaic)可以直接安装。[Record Shelf](examples/record_shelf) 提供独立账号、私有曲库和可运行的服务端。同一服务还提供[跨子域 Cookie 登录示例](examples/record_shelf_cookie)。开发接口、实验室使用步骤和模拟器验收命令见[曲库和账号指南](docs/catalog-and-accounts.md)。

## 运行带播放器的 Audius 示例

[Audius Flutter 示例](examples/audius_app/README.md) 可以在模拟器上浏览热门、分页搜索和播放公开曲目。扩展复用仓库的 Audius SDK，宿主负责网络授权与音频播放。[中文使用手册](docs/usage.md) 包含从零开发、签名打包、命令行调试、模拟器换包以及常见问题。

## 从源码到可以检查的扩展包

在本目录运行以下命令。只编写、编译和打包音乐源时使用 Dart SDK 即可。扩展作者提供的是两个 Dart 文件，示例见 [Hello](examples/hello_extension) 和 [音乐源](examples/music_source_extension)。

```sh
dart pub get
dart run bin/prepare.dart
dart run bin/extension.dart inspect .lab/inbox/catalog.musaic .lab/trust.pub
dart test test
```

`prepare.dart` 创建本地构建密钥，独立生成 Hello 1.0.0、Hello 1.0.1、Catalog 和 Audius 四份包，并将公钥放在宿主 assets。私钥保存在被 Git 忽略的 `.lab/`。宿主安装完成后仍可从文件换包；同一构建者的源码更新可以继续使用同一公钥。

单独验证或打包自己的扩展时可以运行：

```sh
dart run bin/extension.dart analyze examples/music_source_extension
dart run bin/extension.dart build examples/music_source_extension .lab/catalog.musaic .lab/builder.key
dart run bin/probe_network.dart
```

最后一条命令只对示例的 GET `https://example.com/` 授权，通过实际的扩展 Bridge、DNS、TLS 和响应正文确认网络链路。常规测试使用内存传输以便离线重复运行。

## 运行测试宿主

先执行上面的 `prepare.dart`。Flutter 只用于构建宿主。各平台命令串行运行。Python 3 投递工具向已构建的宿主复制签名包并核对带有本次运行标识的回执。

```sh
cd test_host
flutter pub get
flutter build macos --release
cd ..
python3 tool/run_host.py macos
```

Android 和 iOS 模拟器的命令、测试环境、运行模式和验收证据见 [平台验证报告](docs/platform-compatibility.md)。屏幕上的「重新验证」也可以重读当前容器内的扩展文件。

## 设计和验收

- [架构与包格式](docs/architecture.md) 说明 SDK、编译器、Adapter、签名和宿主的职责。
- [Runtime 契约](docs/runtime.md) 说明并发、卸载、超时、取消粒度与恢复。
- [Dart 配置](docs/dart-configuration.md) 说明如何声明入口、能力和网络权限。
- [权限模型](docs/permission-model.md) 说明构建信任、用户授权、DNS、TLS 和重定向。
- [技术调研与 Apple 分发评估](docs/runtime-evaluation.md) 记录上游版本、源码依据、限制与备选方案。
- [三平台验证](docs/platform-compatibility.md) 记录运行结果与下一阶段门槛。
