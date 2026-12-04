# 构建、签名与定制 API

普通 App 使用默认 `.extrt` 格式和五个 CLI 命令即可。需要在源码中声明自己的能力，或让插件回调 App 的专属功能时，再编写业务 SDK 和适配器。[最小构建流程](quickstart.md)

## CLI 命令

下表省略共同前缀 `dart run extrt_compiler:extrt`。在编译器包自身目录中，也可以用 `dart run bin/extrt.dart`。

| 命令与位置参数 | 输入、输出与用途 |
| --- | --- |
| `keygen DIR` | 创建目录并写入 Base64 编码的 `builder.key` 和 `trust.pub`。已有私钥时拒绝覆盖。把公钥交给宿主，构建器保管私钥。 |
| `analyze SOURCE` | 读取源码目录的两个 Dart 文件及可选 PNG，检查配置、导入与导出方法，并实际尝试编译字节码。成功打印 ID 和版本。 |
| `build SOURCE OUTPUT BUILDER_KEY` | 使用私钥生成已签名的包。默认输出路径以 `.extrt` 结尾，父目录须存在。成功后以暂存文件替换目标。 |
| `inspect PACKAGE TRUST_PUBLIC_KEY` | 用公钥验签，再打印身份、API 与引擎版本、能力、可选图标和网络规则索引。适合安装前审阅。 |
| `call PACKAGE TRUST_PUBLIC_KEY METHOD [JSON] [--grant=N]` | 每次启动新实例，调用一个导出方法，输出 JSON 结果。允许一个 JSON 参数，可重复传多个 grant。CLI 的插件存储位于当前工作目录的 `.extrt/extension_data/`。默认 CLI 不创建账号会话。 |

例如，`call .extrt/hello.extrt .extrt/trust.pub greet '"Ada"'` 传一个字符串。`call .extrt/hello.extrt .extrt/trust.pub fetch --grant=0` 批准第 0 条规则后调用无参数方法。CLI 的 fetch 使用真实传输，返回内容取决于目标服务器。构建和调用出错时 CLI 写 stderr，将进程退出码设为 1。

## 在 Dart 构建程序中签包

这段函数可直接放入已经依赖 `extrt_compiler`、`extrt_dart_eval`、`extrt` 和 `cryptography` 的构建工具。传入私钥对象，得到可写入文件的已签名字节。

```dart
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:extrt/extrt.dart';
import 'package:extrt_compiler/extrt_compiler.dart';
import 'package:extrt_dart_eval/compiler.dart';

Future<Uint8List> buildPlugin(Directory source, KeyPair builder) async {
  final input = await analyzeExtension(source);
  final code = compileXvc(input.packages);
  return defaultExtensionFormat.sign(
    input.config, xvcDescriptor, code, builder, iconBytes: input.iconBytes,
  );
}
```

| API | 用途与结果 |
| --- | --- |
| `analyzeExtension(Directory) → Future<ExtensionSources<Never>>` | 为默认 SDK 提取配置、读取图标、检查受限源码并生成分发代码。单独调用这个 Dart 函数尚未生成字节码。CLI 的 analyze 会继续调用编译后端。 |
| `ExtensionSources<C>(config, packages, {iconBytes})` | 构建输入。字段 `config` 是校验过的声明，`packages` 是「包名 → 包内 Dart 路径 → 源码」的 Map，`iconBytes` 是可选 PNG 字节。 |
| `readExtensionConfig<C>(source, {required format, required sdkImport, capabilityEnum})` | 只解析静态配置文本并按 format 校验，返回 `ExtensionConfig<C>`。在业务格式中，`capabilityEnum` 填源码里的枚举名。 |
| `parseDart(text)`、`publicSdk` | 从 `package:extrt_compiler/config_reader.dart` 导入。前者返回 Analyzer 的 `CompilationUnit`，语法错误抛 FormatException。后者是默认作者 SDK 的完整 import URI。 |
| `compileXvc(packages, {bridgeUri}) → Uint8List` | 从 `package:extrt_dart_eval/compiler.dart` 导入，将受控源码集合编译成 XVC。自定义桥时，传给编译器和运行时同一个 URI。 |
| `xvcDescriptor`、`ArtifactDescriptor(format, formatVersion, compiler)` | 描述字节码格式、版本和编译器标识。当前 XVC 后端标为 `xvc`、版本 107、`dart_eval@1.0.1`，打包时可直接传 `xvcDescriptor`。 |

### 包格式与产物

`defaultExtensionFormat` 的类型是 `ExtensionFormat<Never>`。文件后缀为 `.extrt`，包头标识为 `EXTRT`。业务宿主可以创建 `ExtensionFormat<C>(suffix:, magic:, signatureDomain:, capabilities:, accountCapability:)`。各字段都可读。`suffix` 用于文件名校验。`magic` 标识容器。`signatureDomain` 是构建端与读取端约定的 ASCII 签名域。`capabilities` 是可解码的业务枚举列表。可选 `accountCapability` 要求账号配置与该能力同时出现或同时省略。宿主独立提供受信任的公钥。

| 方法或常量 | 输入、输出与使用时机 |
| --- | --- |
| `format.validateConfig(config) → void` | 校验身份、配置版本、能力、网络规则和账号声明。非法配置抛 FormatException。 |
| `format.sign(config, descriptor, code, key, {iconBytes}) → Future<Uint8List>` | 校验配置，计算元数据和执行产物的 SHA-256 摘要并用 Ed25519 签名。声明图标时同时传对应字节。 |
| `format.read(file, publicKey)`、`format.verify(bytes, publicKey)` | 分别从文件、内存验签，成功返回 `Future<ExtensionArtifact<C>>`。用于预览、导入及手动加载。签名、摘要、容器结构、元数据格式或大小不符时读取失败。 |
| `ExtensionArtifact.config / descriptor / code / iconBytes` | 分别是已校验的配置、字节码描述、只读字节码和可空图标。宿主把这个对象传给 `ExtensionHost` 和 `runtime.load`。 |
| `validateSourceIcon(bytes)`、`maxSourceIconBytes`、`maxExtensionPackageBytes` | PNG 校验检查头部、尺寸和 48 KiB 大小上限。元数据上限 64 KiB，编译产物上限 8 MiB。文件选择器可用总包上限 `maxExtensionPackageBytes`（两者之和再加 200 字节）预筛。 |

## 为自己的 App 设计插件接口

从空目录实现一套产品插件系统、让两个宿主运行同一个产品插件，见[定制运行时完整教程](custom-runtime.md)。本节按编译器参数说明接线方式。

宿主调用插件的方向是 **`instance.invoke` → 业务方法**。App 规定方法名、参数与返回的 JSON 形状，插件作者实现 Dart 接口。插件调用宿主的方向是 **业务 SDK → `hostCall` → `ExtensionHost.handleOperation`**。宿主负责执行只有 App 能做的操作。下面用「计算文本长度」与「读取 App 语言」分别展示两种方向。

### 1. 定义业务 SDK

假设业务作者包名为 `label_sdk`。在其公开入口 `lib/label_sdk.dart` 中复用通用 SDK，增加一个类型化接口和一个宿主调用。受信任的 SDK 在自己的 `lib/src/bridge.dart` 声明 `external Future<String> hostCall(String operation, String payload);`。

```dart
import 'src/bridge.dart' as bridge;
export 'package:extrt_sdk/extrt_sdk.dart';

enum LabelCapability { measure }

abstract interface class LabelTools {
  int totalLength(String text, int copies);
}

Future<String> appLocale() => bridge.hostCall('appLocale', '');
```

插件的两个源文件都导入 `package:label_sdk/label_sdk.dart`。配置额外声明 `capabilities: [LabelCapability.measure]`。入口类实现 `Extension, LabelTools`，保留快速入门中的两个生命周期方法，在类中加入这两个业务方法。

```dart
@override
int totalLength(String text, int copies) => text.length * copies;

Future<String> locale() => appLocale();
```

### 2. 让构建器识别业务签名

为业务构建工具添加对 `label_sdk` 的依赖，这样构建器可以定位它的受控源码。以下是工具中的格式声明和源码组装函数。导入 `dart:io`、`package:extrt/extrt.dart`、`package:extrt_compiler/extrt_compiler.dart` 和业务 SDK 的 `LabelCapability`。

```dart
const sdk = 'package:label_sdk/label_sdk.dart';
const bridge = 'package:label_sdk/src/bridge.dart';
const labelFormat = ExtensionFormat<LabelCapability>(
  suffix: '.label', magic: 'LABEL', signatureDomain: 'Label Extension v1',
  capabilities: LabelCapability.values,
);

Future<ExtensionSources<LabelCapability>> labelSources(Directory source) =>
    analyzeSources(
      source,
      format: labelFormat,
      sdkImport: sdk,
      sdkLibraries: [sdk],
      bridgeImport: bridge,
      capabilityEnum: 'LabelCapability',
      capabilityMethods: {'totalLength': LabelCapability.measure},
      generateDispatch: (config, implemented) {
        final declared = config.capabilities.contains(LabelCapability.measure);
        if (declared != implemented.contains(LabelCapability.measure)) {
          throw const FormatException('measure declaration and method must match');
        }
        if (!declared) return [];
        return [
          "case 'totalLength': final a = value as List; "
          "return (instance as LabelTools).totalLength(a[0] as String, a[1] as int);",
        ];
      },
    );
```

`analyzeSources<C>(directory, …)` 返回 `ExtensionSources<C>`。构建器可通过下表中的参数接入业务 SDK。

| 参数 | 何时设置 |
| --- | --- |
| `format` | 必填，决定合法能力和配置校验。 |
| `sdkImport`、`sdkLibraries` | 作者可以导入的公开 URI，以及构建器应额外打入的可信源码 URI 列表。业务 SDK 有多个源码文件时，列出分发和来宾执行实际使用的文件。 |
| `lifecycleInterface` | 生成启动适配时要求入口类实现的接口名，默认 `Extension`。自定义时业务 SDK 也须暴露适配代码使用的 `ExtensionContext`。 |
| `capabilityEnum`、`capabilityMethods` | 前者识别配置中的枚举名称，后者把入口类的方法名映射到具体枚举值。 |
| `generateDispatch(config, implemented)` | 校对业务声明与已发现的实现，返回 Dart switch case 的源码列表。构建工具控制这些代码，生成体可用 `instance` 和解码后的 `value`。普通方法继续走默认分发。 |
| `bridgeImport` | 把通用上下文的宿主回调转到业务桥 URI。构建字节码时也传 `compileXvc(sources.packages, bridgeUri: bridge)`，执行时传 `DartEvalRuntime<LabelCapability>(bridgeUri: bridge)`。 |
| `libraryImport`、`loadLibraries` | 成对提供。允许一个额外的作者 import URI。作者实际导入它时，再调用异步 loader 返回允许的源码集合，结构与 `ExtensionSources.packages` 相同。适用于 App 审阅过的辅助库。 |

### 3. 接收插件回调并从宿主调用业务方法

```dart
class LabelHost extends ExtensionHost<LabelCapability> {
  LabelHost(super.artifact, {required super.logger});

  @override
  Future<String> handleOperation(String operation, String payload) async {
    if (operation == 'appLocale') {
      if (payload.isNotEmpty) throw const FormatException('Expected empty payload');
      return 'zh-CN';
    }
    return super.handleOperation(operation, payload);
  }
}
```

构建侧用 `labelFormat.sign` 签包，宿主用同一格式 `read` 或 `verify`，再用 `LabelHost` 和匹配的 runtime 加载。在宿主侧，`await instance.invoke('totalLength', ['desk', 3])` 返回整数 12。`await instance.invoke('locale')` 返回字符串 `zh-CN`。业务操作需要网络或数据时使用当前 Host 的会话资源。若要调大特定业务操作的载荷上限，可覆盖 `payloadLimit` 并只对该操作指定限制。

### 4. 提供业务 CLI

从 `package:extrt_compiler/cli.dart` 导入 `runExtrtCli(args)` 可复用默认五个命令。自定义格式改用 `runExtensionCli<C>(args, format:, sourcesFor:, compile:, createRuntime:, createHost:)`。上例的 CLI 入口可以直接复用已经定义好的格式、编译器和宿主。

```dart
Future<void> main(List<String> args) => runExtensionCli<LabelCapability>(
  args,
  format: labelFormat,
  sourcesFor: labelSources,
  compile: (packages) => compileXvc(packages, bridgeUri: bridge),
  createRuntime: () => DartEvalRuntime<LabelCapability>(bridgeUri: bridge),
  createHost: (artifact) => LabelHost(artifact, logger: (id, msg) => stderr.writeln('[$id] $msg')),
);
```

## 按错误定位到具体环节

| 症状 | 先检查 |
| --- | --- |
| `Expected one SDK import and one constant` | 配置只导入目标 SDK，并且只有一个顶层 `const config`。 |
| `Unsupported extension import` / `Unsupported exported method signature` | 插件是否导入了宿主未允许的库。普通方法是否用了业务构建器尚未适配的参数。 |
| `Untrusted package signature` / `Package integrity failed` | 公钥、签名域和包文件是否配套。原文件与导入的字节是否一致。 |
| `Incompatible runtime or host` / `Host already used or mismatched` | runtime 是否初始化、字节码格式版本是否受支持、Host 是否全新且持有同一 artifact。 |
| `Network denied` | 核对当前实例已批准的规则、实际方法、目标路径和每次重定向。换包、重载后需重新批准。 |
| `Local storage unavailable in this host` / `Account identity not yet verified` | 是否传了 `openStorage`。已登录的用户是否已经用当前 revision 绑定稳定 ID。 |
| `Invocation timed out` / `Instance unloaded` | 当前实例已失效，释放旧资源，再创建新的 Host 和实例。 |
