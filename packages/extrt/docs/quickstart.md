# Extension Runtime 使用手册

下面用一个 Dart 命令行 App 加载它自己的插件。插件导出 `greet` 和 `fetch` 两个方法。宿主负责验签、安装、创建实例，以及决定插件什么时候可以联网。Flutter App 使用同一组宿主接口。

| 我要做什么 | 阅读哪一章 |
| --- | --- |
| 像 Musaic 一样，为另一个产品提供自己的 SDK、包格式、构建工具和运行时 | [基于 extrt 开发一套自己的插件系统](custom-runtime.md) |
| 第一次写插件并在自己的 App 中调用 | 本页，按顺序完成四步 |
| 写配置、导出方法、保存插件数据 | [插件作者 API](plugin-api.md) |
| 安装或换包、复用实例、卸载、处理超时 | [宿主 API](host-api.md) |
| 做授权界面、下载文件、接 OAuth、令牌或 Cookie 登录 | [网络与账号 API](network-and-accounts.md) |
| 使用 CLI、自己签包、为 App 设计类型化插件 SDK | [构建与定制 API](compiler-api.md) |

## 1. 准备一个宿主项目

以下命令从 Musaic 仓库根目录开始。如果已经把 `extrt/` 单独复制出来，进入其中，直接从 `mkdir` 开始。四个包使用相邻目录的 path 依赖。示例使用 Dart SDK 3.14.0。

```sh
cd packages/extrt
mkdir -p demo/plugin demo/bin
cd demo
```

创建 `pubspec.yaml`。宿主运行时使用前三个依赖，后两个供本地插件开发和打包使用。

```yaml
name: hello_host
environment:
  sdk: ^3.12.0
dependencies:
  extrt:
    path: ../extrt
  extrt_dart_eval:
    path: ../extrt_dart_eval
  cryptography: ^2.7.0
dev_dependencies:
  extrt_compiler:
    path: ../extrt_compiler
  extrt_sdk:
    path: ../extrt_sdk
```

## 2. 写插件

创建 `plugin/config.dart`。这里只申请一个地址的 GET 权限。宿主稍后会读到这条规则，序号为 0。

```dart
import 'package:extrt_sdk/extrt_sdk.dart';

const config = ExtensionConfig(
  id: 'hello',
  name: 'Hello',
  version: '1.0.0',
  author: 'Demo',
  entrypoint: 'HelloExtension',
  permissions: [
    NetworkPermission(
      origin: 'https://example.com',
      methods: [HttpMethod.get],
      paths: ['/hello'],
    ),
  ],
);
```

创建 `plugin/extension.dart`。入口类保存宿主提供的上下文。普通导出方法可以接受一个字符串，宿主按方法名调用。

```dart
import 'package:extrt_sdk/extrt_sdk.dart';

class HelloExtension implements Extension {
  late ExtensionContext context;

  @override
  Future<void> initialize(ExtensionContext context) async {
    this.context = context;
  }

  String greet(String name) => 'Hello, $name!';

  Future<String> fetch() async {
    final reply = await context.request('GET', 'https://example.com/hello');
    return reply.body;
  }

  @override
  Future<void> dispose() async {}
}
```

## 3. 构建并检查签名包

在 `demo/` 执行以下命令。`keygen` 在新目录中执行一次，后续构建复用这对密钥。`call` 的最后一个参数是 JSON 字符串，因此命令行需要保留 `"Ada"` 的双引号。

```sh
dart pub get
dart run extrt_compiler:extrt keygen .extrt
dart run extrt_compiler:extrt analyze plugin
dart run extrt_compiler:extrt build plugin .extrt/hello.extrt .extrt/builder.key
dart run extrt_compiler:extrt inspect .extrt/hello.extrt .extrt/trust.pub
dart run extrt_compiler:extrt call .extrt/hello.extrt .extrt/trust.pub greet '"Ada"'
```

`inspect` 会显示插件 ID、版本、`xvc/107` 和规则 `[0] GET https://example.com /hello`。最后一行调用返回 `"Hello, Ada!"`。在实际分发时，私钥只留在构建侧，公钥由 App 随版本提供。

## 4. 在自己的宿主里安装并调用

创建 `bin/host.dart`。为了让示例能离线重复运行，传输回调固定返回一段文本。签包、文件安装、解释器、跨 isolate 调用和权限检查均走实际实现。接真实 HTTPS 时，省略构造函数的 `transport` 参数即可。

```dart
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:extrt/extrt.dart';
import 'package:extrt_dart_eval/extrt_dart_eval.dart';

Future<void> main() async {
  final publicKey = SimplePublicKey(
    base64Decode((await File('.extrt/trust.pub').readAsString()).trim()),
    type: KeyPairType.ed25519,
  );
  final store = ExtensionPackageStore(
    format: defaultExtensionFormat,
    directoryForPackages: () async => Directory('.extrt/installed'),
    trustedKey: () async => publicKey,
  );
  final entry = await store.install('hello.extrt', '.extrt/hello.extrt');
  final artifact = await store.readInstalled(entry.id);
  final host = ExtensionHost(
    artifact,
    logger: (id, message) => stderr.writeln('[$id] $message'),
    transport: (method, uri, recheck) async {
      recheck();
      return const NetworkReply(200, 'offline reply');
    },
  );
  final runtime = DartEvalRuntime<Never>();
  try {
    await runtime.initialize();
    final plugin = await runtime.load(artifact, host);
    print(await plugin.invoke('greet', 'Ada'));
    print('granted before = ${host.network.isGranted(0)}');
    host.network.grant(0); // 实际 App 在用户批准这条规则后执行。
    print(await plugin.invoke('fetch'));
    host.network.revoke(0);
    print('granted after revoke = ${host.network.isGranted(0)}');
  } finally {
    await runtime.dispose();
    host.close();
  }
}
```

```sh
dart run bin/host.dart
```

示例宿主会输出四行。

```text
Hello, Ada!
granted before = false
offline reply
granted after revoke = false
```

再次运行宿主会用同 ID 的包替换安装文件，创建新实例，授权重新从空集合开始。要观察拒绝路径，把 `fetch` 调用挪到 `grant(0)` 前面，等待它的 `Future` 会得到包含 `Network denied` 的 `ExtensionRuntimeException`，传输回调不会执行。
