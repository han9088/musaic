# 基于 Extension Runtime 开发一套自己的插件系统

假设你在开发 Label App，希望第三方开发者安装你的 SDK、实现 `RenderCapability`，再用你的命令行工具生成 `.label` 文件。App 安装这些文件后，可以对任意一个声明了该能力的插件调用 `renderLabel('Ada')`。**产品方需要交付三样东西：作者 SDK、业务运行时和构建工具。** 插件作者最终只写 `config.dart` 和 `extension.dart`。Musaic 以同样的方式提供音乐源 SDK、`.musaic` 和曲库查询接口。

| 谁维护 | 示例交付物 | 负责什么 |
| --- | --- | --- |
| extrt | `extrt_sdk`、`extrt`、`extrt_compiler`、`extrt_dart_eval` | 配置的公共字段、签包验签、安装存储、权限、账号、字节码编译、isolate 和生命周期 |
| 产品方 | `label_sdk` | 作者看到的能力枚举、Dart 接口、参数类型与上下文 |
| 产品方 | `label_runtime` | 产品包格式、解释器所用的桥地址、处理插件回调的 Host、给 App 的类型化调用 |
| 产品方 | `label_tool` | 哪个 SDK 能导入、哪些方法对应哪些能力、如何把 JSON 调用转成 Dart 接口调用，以及产品 CLI |
| 插件作者 | `greeting` 插件 | 声明能力，实现业务逻辑，使用产品 CLI 生成签名包 |

一次调用会经过两个方向。**App 调插件**走 `renderLabel → instance.invoke → 生成的分发代码 → 插件的 render`。**插件调 App**走 `context.appLocale → hostCall → LabelHost.handleOperation`。前一条约定输入/输出的 JSON 形状，后一条约定操作名和字符串载荷。下面的例子把两条连在一起，App 得到的问候语会随宿主传入的语言变化。

如果你是从 Musaic 迁移经验，可以先看 `queryTracks` 和 `playlist.publish` 各自经过哪些文件，再回到第 1 步从零搭建。[Musaic 源码对照](#对照-musaic-的实际实现) · [新增能力、宿主动作或执行后端时要改哪里](#下次要扩展哪一层)

## 1. 建立产品包

从仓库的 `packages/extrt/`（或独立复制的同名目录）开始。在它下面建一个 **临时示例目录**，外层四个 extrt 包保持相邻。下文文件名都相对于 `label_demo/`。

```sh
mkdir -p label_demo/label_sdk/lib/src label_demo/label_runtime/lib \
  label_demo/label_tool/bin label_demo/label_tool/plugin
cd label_demo
```

**`label_sdk/pubspec.yaml`**

```yaml
name: label_sdk
environment:
  sdk: ^3.12.0
dependencies:
  extrt_sdk: {path: ../../extrt_sdk}
```

**`label_runtime/pubspec.yaml`**

```yaml
name: label_runtime
environment:
  sdk: ^3.12.0
dependencies:
  label_sdk: {path: ../label_sdk}
  extrt: {path: ../../extrt}
  extrt_dart_eval: {path: ../../extrt_dart_eval}
```

**`label_tool/pubspec.yaml`**

```yaml
name: label_tool
environment:
  sdk: ^3.12.0
dependencies:
  label_sdk: {path: ../label_sdk}
  label_runtime: {path: ../label_runtime}
  extrt_compiler: {path: ../../extrt_compiler}
  extrt_dart_eval: {path: ../../extrt_dart_eval}
  cryptography: ^2.7.0
```

这是本地 path 依赖版本。作者使用 `label_sdk` 编写代码，App 依赖 `label_runtime`，构建机或作者的开发机运行 `label_tool`。`cryptography` 在本例中供最后的宿主小程序读取公钥。

## 2. 给插件作者定义 SDK

**`label_sdk/lib/label_sdk.dart`**

```dart
import 'package:extrt_sdk/configuration.dart' as core;
export 'context.dart';
export 'package:extrt_sdk/configuration.dart' hide ExtensionConfig;
export 'package:extrt_sdk/storage.dart';

enum LabelCapability { render }
typedef ExtensionConfig = core.ExtensionConfig<LabelCapability>;

class LabelRequest {
  const LabelRequest(this.name);
  final String name;

  Map<String, Object?> toWire() => {'name': name};

  factory LabelRequest.fromWire(Object? value) {
    if (value is! Map) throw const FormatException('Expected label request');
    final name = value['name'];
    if (name is! String || name.isEmpty || name.length > 80) {
      throw const FormatException('Expected name of 1 to 80 characters');
    }
    return LabelRequest(name);
  }
}

abstract interface class RenderCapability {
  Future<String> render(LabelRequest request);
}
```

**`label_sdk/lib/context.dart`**

```dart
import 'package:extrt_sdk/context.dart' as core;
import 'src/bridge.dart' as bridge;
export 'package:extrt_sdk/context.dart' show NetworkResponse;

abstract interface class LabelExtension {
  Future<void> initialize(ExtensionContext context);
  Future<void> dispose();
}

class ExtensionContext extends core.ExtensionContext {
  const ExtensionContext();
  Future<String> appLocale() => bridge.hostCall('appLocale', '');
}
```

**`label_sdk/lib/src/bridge.dart`**

```dart
external Future<String> hostCall(String operation, String payload);
```

插件作者导入一个公开 URI，就能拿到业务类型、配置、网络权限和存储接口。`ExtensionConfig` 把公共配置的类型参数固定成产品自己的枚举；作者可以写 `capabilities: [LabelCapability.render]`。当前配置读取器识别名为 `ExtensionConfig` 的字面量构造调用，且字段集合固定。增加一种业务能力可以增加枚举和接口；若要把新的配置字段写进签名包，还需要扩展配置读取、模型和包格式的读写约定。

`ExtensionContext` 继承通用的 `request`、`requestAuthenticated`、`storage`、`accountStorage` 和 `log` 等方法，再增加 `appLocale()`。桥声明由产品 SDK 提供，执行到它时由解释器回调宿主。生成的启动代码会通过公开 SDK 调用无参入口构造器和 `const ExtensionContext()`，因此自定义上下文保留这个名称和构造方式。

## 3. 给 App 定义包格式、运行时和宿主 API

**`label_runtime/lib/label_runtime.dart`**

```dart
import 'package:extrt/extrt.dart';
import 'package:extrt_dart_eval/extrt_dart_eval.dart';
import 'package:label_sdk/label_sdk.dart' show LabelCapability, LabelRequest;

const labelSdkUri = 'package:label_sdk/label_sdk.dart';
const labelBridgeUri = 'package:label_sdk/src/bridge.dart';
const labelFormat = ExtensionFormat<LabelCapability>(
  suffix: '.label',
  magic: 'LABEL',
  signatureDomain: 'Label Extension Package v1\x00',
  capabilities: LabelCapability.values,
);

class LabelRuntime extends DartEvalRuntime<LabelCapability> {
  LabelRuntime({super.timeout}) : super(bridgeUri: labelBridgeUri);
}

class LabelHost extends ExtensionHost<LabelCapability> {
  LabelHost(super.artifact, {
    required this.locale,
    required super.logger,
    super.transport,
    super.accountTransport,
    super.account,
    super.openStorage,
  });

  final String locale;

  @override
  Future<String> handleOperation(String operation, String payload) async {
    if (operation == 'appLocale') {
      if (payload.isNotEmpty) throw const FormatException('Expected empty payload');
      return locale;
    }
    return super.handleOperation(operation, payload);
  }
}

extension LabelCalls on ExtensionInstance<LabelCapability> {
  Future<String> renderLabel(String name) async {
    if (!config.capabilities.contains(LabelCapability.render)) {
      throw UnsupportedError('Render unavailable');
    }
    final result = await invoke('render', LabelRequest(name).toWire());
    if (result is! String) throw const FormatException('Expected label text');
    return result;
  }
}
```

- **文件格式**。`suffix` 决定构建和安装使用的文件后缀，`magic` 标识容器，`signatureDomain` 参与签名和验签。产品 CLI 和 App 共享同一个 `labelFormat`。App 另外提供受信任的 Ed25519 公钥；仅重命名文件不能改变包的归属。需要安装、更新和枚举时，把这个格式传给 `ExtensionPackageStore(format: labelFormat, ...)`。[安装和换包](host-api.md)
- **业务调用**。`LabelCalls` 是交给 App 的接口。它检查插件声明，编码参数，调用固定方法名，再校验结果。插件和 App 之间传 JSON；两边各自创建 Dart 对象。实际业务返回对象时，两端还应校验资源归属、类型及版本。Musaic 的 `queryTracks` 会核对结果中的音乐源 ID 和曲目 ID。
- **宿主回调**。`appLocale` 接收空载荷，返回当前宿主提供的语言字符串。这里定义为所有该产品插件都可调用。基类的 `call` 处理关闭状态、载荷限制和内置操作，业务回调放在 `handleOperation`。若新增具有访问限制的操作，在这个宿主入口根据已验签的 `artifact.config` 和本次会话的授权决定能否执行。
- **网络和账号**。继承的 `context.request` 仍按包中声明的 HTTPS 方法和路径，经 `host.network` 检查本次授权。宿主展示 `host.network.rules`，用户选择后调用 `grant(index)` 或 `revoke(index)`。自定义媒体下载等宿主操作也可基于 `ExtensionNetwork.download`，按产品限制大小和内容类型。账号配置可以用 `accountCapability` 绑定到一个业务枚举值；宿主给 `LabelHost` 注入账号会话和存储后，上下文即可复用这两项服务。[网络与账号](network-and-accounts.md)

## 4. 把作者实现编译成产品专用的包

**`label_tool/bin/label.dart`**

```dart
import 'dart:io';
import 'package:extrt_compiler/cli.dart';
import 'package:extrt_compiler/extrt_compiler.dart';
import 'package:extrt_dart_eval/compiler.dart';
import 'package:label_runtime/label_runtime.dart';
import 'package:label_sdk/label_sdk.dart' show LabelCapability;

Future<ExtensionSources<LabelCapability>> labelSources(Directory directory) =>
    analyzeSources<LabelCapability>(
      directory,
      format: labelFormat,
      sdkImport: labelSdkUri,
      sdkLibraries: [labelSdkUri, 'package:label_sdk/context.dart'],
      lifecycleInterface: 'LabelExtension',
      bridgeImport: labelBridgeUri,
      capabilityEnum: 'LabelCapability',
      capabilityMethods: {'render': LabelCapability.render},
      generateDispatch: (config, implemented) {
        final declared = config.capabilities.contains(LabelCapability.render);
        if (declared != implemented.contains(LabelCapability.render)) {
          throw const FormatException('render declaration and method must match');
        }
        if (!declared) return [];
        return [
          "case 'render': return await (instance as RenderCapability)"
          ".render(LabelRequest.fromWire(value));",
        ];
      },
    );

Future<void> main(List<String> args) => runExtensionCli<LabelCapability>(
  args,
  format: labelFormat,
  sourcesFor: labelSources,
  compile: (packages) => compileXvc(packages, bridgeUri: labelBridgeUri),
  createRuntime: LabelRuntime.new,
  createHost: (artifact) => LabelHost(
    artifact,
    locale: 'zh-CN',
    logger: (id, message) => stderr.writeln('[$id] $message'),
  ),
);
```

这一步将产品 API 接到现有的 `keygen`、`analyze`、`build`、`inspect`、`call` 五个命令上。几个参数需要成组维护。

| 约定 | 在哪里声明 | 在哪里消费 |
| --- | --- | --- |
| 作者 SDK 和生命周期 | `sdkImport` 是插件可导入的公开 URI；`sdkLibraries` 列出需要编进插件的受信 SDK 源文件 | 生成的代码导入这个入口，将实例当作 `lifecycleInterface` 调用。如果把模型拆到其他文件，也把那些文件列入 `sdkLibraries` |
| 能力和方法 | 配置写 `LabelCapability.render`；`capabilityEnum` 是源码中的枚举名，`capabilityMethods` 把 Dart 方法名映射到枚举值 | `generateDispatch(config, implemented)` 收到签包配置和扫描到的方法对应的能力集合，检查声明并生成 switch 分支 |
| 方法参数和结果 | 宿主发 `invoke('render', {'name': 'Ada'})` | 分支中的 `value` 已经 JSON 解码。使用 `LabelRequest.fromWire` 校验，调用作者实现，返回字符串。若业务返回模型，在分支中调用 `toWire()` 转成 JSON 值 |
| 回调的桥地址 | SDK 的 `src/bridge.dart` 声明 `hostCall`；`bridgeImport` 也把通用上下文接到该桥 | `compileXvc(..., bridgeUri: labelBridgeUri)` 登记函数签名，`LabelRuntime` 在相同 URI 绑定实际函数。三处共享同一 URI |
| 可选辅助库 | `libraryImport` 指定一个额外允许的导入，`loadLibraries` 提供审阅过的源码映射 | 作者导入它时才装入构建。Musaic 用它为 Audius 开放指定的纯 Dart 文件。[实际配置](../../../musaic_extension/bin/lab_compiler.dart) |

普通公开实例方法仍遵循 extrt 的导出规则（零个参数，或一个必填位置 `String` 参数）。业务方法如 `render(LabelRequest)` 要进入 `capabilityMethods` 和 `generateDispatch`。构建器扫描入口类直接声明的方法，以**能力集合**传给回调。一个能力若要求多个方法，单看集合不能判断它们是否齐全，应另行校验，或为各个独立操作分配能力。[构建 API](compiler-api.md)

## 5. 站在第三方作者的位置写一个插件

**`label_tool/plugin/config.dart`**

```dart
import 'package:label_sdk/label_sdk.dart';

const config = ExtensionConfig(
  id: 'greeting',
  name: 'Greeting',
  version: '1.0.0',
  author: 'Demo',
  entrypoint: 'Greeting',
  capabilities: [LabelCapability.render],
);
```

**`label_tool/plugin/extension.dart`**

```dart
import 'package:label_sdk/label_sdk.dart';

class Greeting implements LabelExtension, RenderCapability {
  late ExtensionContext _context;

  @override
  Future<void> initialize(ExtensionContext context) async {
    _context = context;
  }

  @override
  Future<String> render(LabelRequest request) async {
    final locale = await _context.appLocale();
    return locale == 'zh-CN' ? '你好，${request.name}' : 'Hello, ${request.name}';
  }

  @override
  Future<void> dispose() async {}
}
```

在 `label_demo/` 运行以下命令。`keygen` 在新目录运行一次，后续构建继续使用同一把私钥。

```sh
cd label_tool
dart pub get
dart run bin/label.dart keygen .keys
dart run bin/label.dart analyze plugin
dart run bin/label.dart build plugin .keys/greeting.label .keys/builder.key
dart run bin/label.dart inspect .keys/greeting.label .keys/trust.pub
dart run bin/label.dart call .keys/greeting.label .keys/trust.pub render '{"name":"Ada"}'
```

`inspect` 显示插件 ID `greeting` 和能力 `render`。最后一条输出 `"你好，Ada"`。此时产品编译器、签名格式、字节码、类型化分发和反向桥都已经实际参与调用。

## 6. 在另一个宿主调用同一个插件

**`label_tool/bin/app.dart`** 是一个命令行 App。它用已安装应用可以持有的公钥验包，给同一个插件提供英文语言，只调用业务运行时的 `renderLabel`。实际集成时，可以从应用设置读取语言，从安装存储读取已验签的 artifact。

```dart
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:label_runtime/label_runtime.dart';

Future<void> main(List<String> args) async {
  final publicKey = SimplePublicKey(
    base64Decode((await File(args[1]).readAsString()).trim()),
    type: KeyPairType.ed25519,
  );
  final artifact = await labelFormat.read(File(args[0]), publicKey);
  final runtime = LabelRuntime();
  final host = LabelHost(artifact, locale: 'en', logger: (_, _) {});
  try {
    await runtime.initialize();
    final instance = await runtime.load(artifact, host);
    print(await instance.renderLabel('Ada'));
  } finally {
    await runtime.dispose();
    host.close();
  }
}
```

在同一个 `label_tool/` 目录执行，输出 `Hello, Ada`。两个宿主消费的是上一步签好的同一份 `.label`。

```sh
dart run bin/app.dart .keys/greeting.label .keys/trust.pub
```

可以沿同一路径检查失败行为。把 CLI 调用的 JSON 改为 `{"name":""}`，请求在业务解码处被拒绝。只在插件的 `config.dart` 中清空 `capabilities` 再运行 `analyze plugin`，会报 `render declaration and method must match`。这两种错误分别发生在调用和构建阶段。

## 对照 Musaic 的实际实现

| 上例的位置 | Musaic 如何实现 |
| --- | --- |
| 作者契约 | `MusicCapability` 给通用配置加上音乐能力；`MusicSourceExtension` 约定生命周期，`TracksCapability.queryTracks(CatalogQuery)` 返回 `Future<Page<Track>>`。[能力和配置](../../../musaic_extension/packages/musaic_extension_api/lib/configuration.dart) · [曲库接口](../../../musaic_extension/packages/musaic_extension_api/lib/catalog.dart) · [作者上下文](../../../musaic_extension/packages/musaic_extension_sdk/lib/context.dart) |
| 包格式和运行时 | `musaicFormat` 固定 `.musaic`、包头、签名域和 `authentication` 能力；`compileXvc` 与 `FlutterEvalRuntime` 共用 Musaic 的 bridge URI。[包格式](../../../musaic_extension/packages/musaic_extension_runtime/lib/src/artifact.dart) · [编译绑定](../../../musaic_extension/packages/musaic_extension_runtime_flutter_eval/lib/compiler.dart) · [执行绑定](../../../musaic_extension/packages/musaic_extension_runtime_flutter_eval/lib/musaic_extension_runtime_flutter_eval.dart) |
| App → 插件 | `instance.queryTracks(query)` 校验能力，把查询编码为 JSON。`_musicDispatch` 用已签名的 ID 和资源类型重建 `CatalogQuery`，调用插件并用 `catalogPageToWire` 返回。宿主再检查页大小、资源归属和精确 ID，交给 App 的是 `Page<Track>`。[构建分发](../../../musaic_extension/packages/musaic_extension_compiler/lib/musaic_extension_compiler.dart) · [宿主调用](../../../musaic_extension/packages/musaic_extension_runtime/lib/src/catalog_calls.dart) |
| 插件 → App | `context.playlist.publish(item)` 把条目编码，调用历史操作名 `canvasPublish`。Musaic Host 校验资源归属和封面大小；远程封面由当前会话的网络权限管理。最后通过注入的回调写入该音乐源的播放列表。[SDK 调用](../../../musaic_extension/packages/musaic_extension_sdk/lib/context.dart) · [Host 处理](../../../musaic_extension/packages/musaic_extension_runtime/lib/src/host.dart) · [主 App 的接线](../../../lib/services/extensions/extension_session.dart) |
| 产品 CLI 和第三方插件 | `bin/extension.dart` 把这些实现传给通用 CLI。离线音乐源只实现 `TracksCapability` 就能构建、签名和查询。[Musaic CLI](../../../musaic_extension/bin/extension.dart) · [最小音乐源的完整源码和运行命令](../../../musaic_extension/docs/extension-development.md) |

### 下次要扩展哪一层

- **App 要向插件多问一个问题**（例如增加艺人查询）：在 SDK 定义能力、参数和结果；构建器登记方法并生成有类型的分发；在运行时提供对应的宿主调用并解码结果。作者声明并实现后，新宿主才会向该插件发起这项调用。
- **插件需要 App 提供一个动作**（例如发布封面）：在上下文增加方法，规定稳定的操作名、载荷和返回值；宿主实现对应分支，检查权限和资源归属，再调用 App 注入的服务。既有产品桥可以承载多个操作。新增宿主动作也要考虑旧宿主遇到它时会报未知操作。
- **只换执行引擎**：这是独立于业务 SDK 的扩展点。另一个后端要实现 `ExtensionRuntime<C>` 与 `ExtensionInstance<C>`，提供配套编译产物、描述符、加载与调用协议。当前 `runExtensionCli` 的 `build` 使用 `xvcDescriptor`；其他字节码格式需要自己的构建入口来调用 `format.sign` 并传入对应描述符。上面的 Label 和现有的 Musaic 都直接复用 XVC 引擎。[运行时契约](../extrt/lib/src/contracts.dart) · [CLI 构建入口](../extrt_compiler/lib/cli.dart)

已有插件会把方法名、能力枚举名、桥 URI、操作名以及载荷结构带入编译产物或签名元数据。发布新版本时，兼容的新增功能可以按能力探测；需要重命名作者 API 时，可以保留原桥操作并增加 SDK 别名。Musaic 的 `playlist.publish` 沿用 `canvasPublish` 就是一个实例。签名域、包头或信任公钥的变更还会影响旧包能否验签，需要单独安排迁移。
