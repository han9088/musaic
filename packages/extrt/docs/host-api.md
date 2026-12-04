# 宿主 API

一个 App 可以安装多个插件。安装目录管理磁盘上的包，运行时管理活着的实例，每个实例各有一个宿主会话。打开第二个实例时，即使加载同一个包，也要创建新的 `ExtensionHost`。宿主从 `package:extrt/extrt.dart` 导入安装、会话和账号类型，从 `package:extrt_dart_eval/extrt_dart_eval.dart` 导入执行器。[可运行的宿主入口](quickstart.md)

## 安装、枚举、更新

创建 `ExtensionPackageStore<C>` 时传三个具名参数。它们也是可读属性。

| 参数 | 类型 | 应当提供什么 |
| --- | --- | --- |
| `format` | `ExtensionFormat<C>` | 普通插件使用 `defaultExtensionFormat`，业务插件使用与构建器一致的格式。 |
| `directoryForPackages` | `Future<Directory> Function()` | App 私有的安装目录。Flutter 可以在应用支持目录下创建专属子目录。 |
| `trustedKey` | `Future<SimplePublicKey> Function()` | 从 App 信任的配置取得 Ed25519 公钥。文件选择器只需返回插件包。 |

| 方法 | 返回值与行为 |
| --- | --- |
| `install(String name, String path)` | `Future<InstalledExtension>`。传文件名和读取路径。检查后缀、长度、签名和完整性，将同一份已验证字节暂存并按 ID 替换。损坏的更新不会覆盖原安装文件。 |
| `load()` | `Future<List<InstalledExtension>>`。扫描安装目录并验签，跳过损坏文件和文件名与签名 ID 不匹配的项。目录尚未创建时返回空列表。 |
| `readInstalled(String id)` | `Future<ExtensionArtifact<C>>`。按稳定 ID 重读并验签，校验包内 ID，返回可供执行的产物。ID 格式有误、文件丢失和签名失败分别按相应错误返回。 |

`InstalledExtension` 是命名 record，包含 `id`、`name`、`version`（均为 String）和 `iconBytes`（可空 Uint8List）。用它渲染选择器。调用插件之前再用 `readInstalled` 获得完整产物。只想在安装前展示权限时，可直接使用 `format.read(file, trustedKey)` 读出签名配置。

```dart
final items = await store.load();
for (final item in items) {
  print('${item.name} ${item.version} (${item.id})');
}
final updated = await store.install('hello.extrt', selectedPath);
await runtime.unload(oldInstance);
final artifact = await store.readInstalled(updated.id);
final newHost = ExtensionHost(artifact, logger: logger);
final newInstance = await runtime.load(artifact, newHost);
```

先完成文件替换，再切换实例，这样安装失败时应用可以继续使用旧实例。`unload` 释放内存中的实例。安装文件和插件数据继续保留。已列出的文件管理 API 覆盖安装、读取和枚举，产品自己的选择状态由 App 保存。

## 创建宿主会话

`ExtensionHost<C>(artifact, logger: …)` 接受一个已验签的产物和一个必填日志回调。以下可选参数影响该实例能使用的功能。

| 参数或属性 | 接口及用途 |
| --- | --- |
| `artifact` | 对应插件的 `ExtensionArtifact<C>`。调用 `runtime.load` 时传入创建 Host 时的同一个对象。 |
| `logger` | `void Function(String id, String message)`。接收插件日志，ID 由宿主附加。 |
| `openStorage` | `ExtensionStorage Function(ExtensionStorageScope scope)?`。按宿主给出的 scope 打开数据空间，插件的 storage 调用会使用它。实现自定义存储接口可导入 `package:extrt_sdk/storage.dart`。 |
| `account` | `ExtensionAccount?`。从该产物的 ID 和 `artifact.config.account` 创建。宿主检验 ID 和配置对象身份，重复构造一份相同字段的配置也会被拒绝。 |
| `transport`、`accountTransport` | 匿名与带凭据的宿主传输回调。省略时使用内置受限 HTTPS。签名和区别见[网络 API](network-and-accounts.md)。 |
| `createNetwork` | `CreateExtensionNetwork`，默认 `ExtensionNetwork.new`。签名为 `ExtensionNetwork Function(List<NetworkPermission> rules, {NetworkTransport? transport, AccountTransport? accountTransport})`。业务宿主要增加专用下载等方法时，可以返回自己的网络子类。 |
| `network`、`isClosed` | 实际网络会话与关闭状态。授权界面操作此 `network`。长耗时业务回调可在交付前检查 `isClosed`。 |
| `close()` | 关闭该会话的网络和账号句柄，取消在途请求。创建会话后若加载失败，用 `finally` 释放它。 |

`bind(verified)` 由执行器在加载时调用，要求同一产物、尚未绑定且未关闭。自行编写执行器时使用。`call(operation, payload) → Future<String>` 是解释器进入宿主的分发入口。`payloadLimit(operation)` 默认返回 16,384 个 UTF-16 码元，存储操作有独立限额。未由内置逻辑处理的操作进入 `handleOperation(operation, payload) → Future<String>`，默认抛出 `UnsupportedError`。业务适配可覆盖后两个方法。[自定义操作的编写方式](compiler-api.md)

## 运行实例与清理资源

默认 `DartEvalRuntime<Never>()` 对应无业务能力枚举的格式。`DartEvalRuntime<C>({bridgeUri, timeout})` 的 `bridgeUri` 必须匹配编译侧，默认是 `package:extrt_sdk/src/bridge.dart`。`timeout` 默认 5 秒。普通 CLI 的 `call` 使用 20 秒。

| 接口 | 谁调用、何时调用、调用结果 |
| --- | --- |
| `ExtensionRuntime.initialize() → Future<void>` | 宿主先开放加载。运行时完成 `dispose()` 后可再次初始化。 |
| `load(artifact, host) → Future<ExtensionInstance<C>>` | 检查 XVC 格式与版本，绑定 Host，创建 isolate 并等待插件初始化成功。相同 ID 的两个实例分别保有自己的内存状态。 |
| `ExtensionInstance.config` | 只读的插件配置。宿主可先看声明的能力再决定显示哪些操作。 |
| `instance.invoke(String method, [Object? argument]) → Future<Object?>` | 按导出方法名发送 JSON 可编码参数，异步得到解码后的返回值。普通插件的参数形式见[插件作者 API](plugin-api.md)。 |
| `runtime.unload(instance)`、`instance.dispose()` | 均返回 `Future<void>`。前者只处理该 runtime 拥有的实例。后者直接释放此实例。空闲实例会尝试执行插件的 dispose，有在途调用时可终止 isolate。 |
| `runtime.dispose() → Future<void>` | 关闭当前运行时下的所有实例，适合页面或整个宿主退出时使用。 |
| `runtime.capabilities` | 返回 `RuntimeCapabilities`。当前 `asyncCalls`、`multipleInstances`、`dynamicLoading` 为 true。`streams` 和单次调用的 `cancellation` 为 false。 |

同一实例按接收顺序执行调用。一次最多有 32 个未完成的执行命令，同时最多允许 32 个待处理宿主回调。超时预算包含排队时间，超时会终止整个实例并令其他等待任务失败。重新执行应创建新 Host 和新实例。单次 invoke 的 JSON 参数最多 16,384 个 UTF-16 码元，返回值最多 512 Ki 个码元。

宿主等待 invoke 时，插件异常、桥接失败和超时以 `ExtensionRuntimeException` 返回。可读取它的 `message` 来记录原因。签名解析和文件 I/O 发生在加载前，单独处理 `FormatException`、文件异常等错误。插件的异步方法在宿主侧仍只需一次 await。

## 接入持久化存储

```dart
final host = ExtensionHost(
  artifact,
  logger: logger,
  openStorage: (scope) => FileExtensionStorage(
    () async => appDataDirectory,
    scope,
  ),
);
```

`FileExtensionStorage(root, scope, {directoryName = 'extension_data'})` 实现 `read / write / remove / keys`。`root` 返回宿主数据目录。它按 scope 标识的摘要划分子目录，每个键对应一个 JSON 文件。单键写入经暂存后替换。升级 App 时继续传入相同的根目录、`directoryName` 和身份，才能读回已有数据。

`ExtensionStorageScope` 由宿主构造。以下方法适用于 App 自己提供内置功能、展示缓存或自定义存储后端。

| 成员 | 用途 |
| --- | --- |
| `ExtensionStorageScope.extension(id)`、`.builtIn(id)` | 区分安装的插件和 App 自带的来源，同 ID 仍有不同存储空间。 |
| `account(userId, configuration: key)` | 派生按账号配置与用户隔离的空间。匿名用户传 null。已有账号会话使用其 `storageKey` 和已确认的 `userId`。普通插件直接使用 `context.accountStorage`。 |
| `hostNamespace(name)` | 为宿主自己的数据派生空间，例如宿主渲染后的列表快照。 |
| `sourceId`、`isExtension`、`identifier` | 分别是来源 ID、是否为直接的扩展来源，以及用于持久化隔离的稳定标识。自定义后端可用 `identifier` 选择存储桶。 |
