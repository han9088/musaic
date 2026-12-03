# MUSAIC：基于可替换 Runtime 的动态音乐源 Extension 系统

**项目仓库：** `han9088/musaic`

**项目阶段：** Phase 1 — 独立技术验证（PoC）

**目标平台：** Android、iOS、macOS

**扩展开发语言：** Dart

**首选 Runtime：** flutter_eval / dart_eval

**核心架构：** Runtime Adapter + Dart-first Extension SDK + Host API + Permission System

---

# 一、项目背景与最终目标

为 MUSAIC 设计一套真正可动态加载的 Music Source Extension System。

最终希望实现类似 VS Code Extension 的扩展体验：

- 第三方开发者可以独立开发音乐源扩展。
- 扩展使用 Dart 编写。
- 开发者不需要修改 MUSAIC 主程序。
- 扩展可以独立编译、打包和发布。
- 用户可以通过 URL 或本地文件安装扩展。
- MUSAIC 可以动态加载和执行扩展。
- 扩展可以独立启用、禁用、更新和卸载。
- 新增音乐源不需要重新编译或发布 MUSAIC。
- 扩展拥有独立的权限声明和用户授权机制。
- 扩展不能随意访问宿主内部功能和网络。
- 不同音乐源通过统一领域模型接入 MUSAIC。

最终支持：

- Android
- iOS
- macOS

其中 iOS App Store 分发是重要约束，必须单独评估技术实现和审核合规性。

## 1.1 核心技术选型

首选：

- Flutter：主应用框架。
- Dart：扩展开发语言。
- flutter_eval：优先验证的动态执行方案。
- dart_eval：底层 Dart 字节码编译与解释执行。
- Extension Runtime Adapter：隔离具体 Runtime 实现。
- Host API：扩展访问 MUSAIC 能力的唯一入口。
- Dart DSL：扩展配置和权限声明语言。

不采用：

- 直接在 Flutter AOT 环境执行任意 Dart 源码。
- 自行开发完整 Dart VM。
- 自行开发 Dart 解释器。
- 将 JavaScript 作为第三方扩展的开发语言。
- 通过动态下载原生可执行文件实现扩展。

注意：flutter_eval 是首选验证对象，不是整个扩展系统的永久依赖。

## 1.2 术语统一

整个项目统一使用 Extension，不使用 Plugin。

| 原概念            | 统一命名             |
| ----------------- | -------------------- |
| Plugin            | Extension            |
| Plugin API        | Extension API        |
| Plugin SDK        | Extension SDK        |
| Plugin Runtime    | Extension Runtime    |
| Plugin Manager    | Extension Manager    |
| Plugin Instance   | Extension Instance   |
| Plugin Manifest   | Extension Config     |
| Plugin Package    | Extension Package    |
| Plugin Lifecycle  | Extension Lifecycle  |
| Plugin Permission | Extension Permission |
| Plugin CLI        | Extension CLI        |
| Plugin Host       | Extension Host       |

代码命名也必须统一，例如：

```dart
MusicSourceExtension
ExtensionConfig
ExtensionContext
ExtensionRuntime
ExtensionInstance
ExtensionManager
ExtensionPermission
ExtensionArtifact
```

禁止新旧命名混用。

---

# 二、最重要的架构原则：Runtime 必须完全解耦

不能因为第一版使用 flutter_eval，就让整个扩展系统依赖 flutter_eval。

以后如果 flutter_eval 无法满足需求，或者出现维护、兼容性、性能方面的问题，必须能够替换底层 Runtime，而不需要重新设计整个扩展系统。

需要区分四个层次：

1. Extension API：扩展规范。
2. Extension SDK：第三方开发者使用的开发接口。
3. Extension Runtime：执行扩展的统一抽象。
4. Runtime Adapter：具体 Runtime 的适配实现。

依赖关系：

```text
Third-party Extension
        │
        ▼
MUSAIC Extension SDK
        │
        ▼
MUSAIC Extension API
        ▲
        │
Extension Runtime Contracts
        ▲
        │
Runtime Adapter
        │
        ▼
flutter_eval / dart_eval
```

核心 Extension API 不得反向依赖具体 Runtime。

## 2.1 禁止 Runtime 类型泄漏

以下类型不得出现在公共扩展 API 中：

- Runtime
- RuntimeInstance
- EvcRuntime
- EvalExtension
- flutter_eval 专有对象
- dart_eval 专有对象

公共 API 不应该知道当前使用的是哪一种解释器。

错误示例：

```dart
class MusicSourceExtension {
  final Runtime runtime;
}
```

错误示例：

```dart
class ExtensionManager {
  final EvalRuntime runtime;
}
```

正确方向：

```dart
class ExtensionManager {
  final ExtensionRuntime runtime;
}
```

其中 ExtensionRuntime 是 MUSAIC 自己定义的抽象接口。

## 2.2 Runtime 抽象接口

建议先研究以下接口：

```dart
abstract interface class ExtensionRuntime {
  RuntimeCapabilities get capabilities;

  Future<void> initialize();

  Future<ExtensionInstance> load(
    ExtensionArtifact artifact,
  );

  Future<void> unload(
    ExtensionInstance instance,
  );

  Future<void> dispose();
}
```

扩展实例：

```dart
abstract interface class ExtensionInstance {
  Future<Object?> invoke(
    String method,
    List<Object?> arguments,
  );

  Future<void> dispose();
}
```

实际接口应根据 PoC 结果确定，不要为了满足示例而提前固定不合理的抽象。

必须考虑：

- 动态加载。
- 扩展实例化。
- 方法调用。
- Future 异步调用。
- 参数序列化。
- 返回值转换。
- 异常转换。
- 任务取消。
- 生命周期管理。
- 资源释放。
- 多扩展实例。
- Runtime 关闭和恢复。

## 2.3 Runtime Capabilities

不同 Runtime 的支持能力可能不同。

建议定义：

```dart
class RuntimeCapabilities {
  final bool supportsAsync;
  final bool supportsStreams;
  final bool supportsCancellation;
  final bool supportsDynamicLoading;
  final bool supportsMultipleInstances;
  final int apiVersion;
}
```

实际字段根据验证结果调整。

不允许某个 Runtime 不支持某项能力，却通过空实现或假实现宣称支持。

## 2.4 Runtime Adapter

建议结构：

```text
runtime/
├── contracts/
│   ├── extension_runtime.dart
│   ├── extension_instance.dart
│   ├── extension_artifact.dart
│   ├── runtime_capabilities.dart
│   └── runtime_exception.dart
│
├── adapters/
│   └── flutter_eval/
│       ├── flutter_eval_runtime.dart
│       ├── flutter_eval_instance.dart
│       ├── flutter_eval_bridge.dart
│       ├── flutter_eval_mapper.dart
│       └── flutter_eval_artifact_loader.dart
│
└── registry/
    └── runtime_registry.dart
```

只有 `adapters/flutter_eval/` 可以直接依赖 flutter_eval 和 dart_eval。

未来更换 Runtime 时，只需要新增 Adapter，并尽可能复用已有 Extension API、SDK、权限模型和管理逻辑。

## 2.5 扩展产物与 Runtime 的关系

不同 Runtime 的字节码不一定兼容。

例如 EVC 是特定 Runtime 的产物，不应该假设其他解释器可以直接执行。

因此需要区分：

- 扩展逻辑和配置规范。
- 扩展包格式。
- Runtime 执行产物格式。

建议将执行产物描述为：

```dart
class ExtensionArtifactDescriptor {
  final String format;
  final int formatVersion;
  final int extensionApiVersion;
  final String entrypoint;
}
```

`format` 应标识实际产物格式，而不是把 flutter_eval 写成整个扩展系统的固定 Runtime。

扩展包可以包含不同格式的执行产物，但第一阶段只实现 flutter_eval 对应的产物。

未来替换 Runtime 时，扩展源码和公开 SDK 尽可能保持兼容，重新编译扩展即可，不要求修改 MUSAIC 核心业务。

---

# 三、项目位置与第一阶段范围

**整个项目仍然属于 MUSAIC 仓库，不创建独立 Git 仓库。**

但是，第一阶段的技术验证必须与 MUSAIC 主应用保持独立。

## 3.1 第一阶段目录

建议在现有 MUSAIC 仓库内创建：

```text
musaic/
│
├── dev/
│   └── extension_lab/
│       │
│       ├── packages/
│       │   ├── musaic_extension_api/
│       │   ├── musaic_extension_sdk/
│       │   ├── musaic_extension_compiler/
│       │   ├── musaic_extension_runtime/
│       │   ├── musaic_extension_runtime_flutter_eval/
│       │   └── musaic_extension_test_support/
│       │
│       ├── examples/
│       │   ├── hello_extension/
│       │   └── music_source_extension/
│       │
│       ├── test_host/
│       │   ├── lib/
│       │   ├── android/
│       │   ├── ios/
│       │   └── macos/
│       │
│       ├── integration_test/
│       │   ├── android/
│       │   ├── ios/
│       │   └── macos/
│       │
│       ├── test/
│       │   ├── contracts/
│       │   ├── configuration/
│       │   ├── compiler/
│       │   ├── runtime/
│       │   ├── bridge/
│       │   ├── permissions/
│       │   └── packaging/
│       │
│       ├── docs/
│       │   ├── architecture.md
│       │   ├── runtime-evaluation.md
│       │   ├── dart-configuration.md
│       │   ├── permission-model.md
│       │   └── platform-compatibility.md
│       │
│       ├── pubspec.yaml
│       └── README.md
│
├── lib/
│   └── ... 现有 MUSAIC 主应用代码保持不变
│
├── packages/
│   └── ... 现有正式业务 Packages 保持不变
│
└── ...
```

具体目录可以根据现有仓库情况调整，但第一阶段必须保持独立。

`dev/extension_lab/` 是技术验证区域，不代表最终正式目录结构。

## 3.2 第一阶段禁止事项

第一阶段：

- 不修改 MUSAIC 主应用现有业务代码。
- 不在主应用 `pubspec.yaml` 中增加 flutter_eval 依赖。
- 不迁移 Audius。
- 不修改现有音乐源架构。
- 不接入现有播放器。
- 不修改 Artwork Pipeline。
- 不修改 Home、CoverFlow 和 Canvas。
- 不开发扩展市场 UI。
- 不开发正式扩展管理页面。
- 不创建正式 Extension Manager。
- 不把 PoC 代码直接放进 `lib/`。
- 不提前重构现有 Feature-first 架构。

只在 `dev/extension_lab/` 内开发和验证。

可以使用独立 Flutter Test Host，但它不能依赖 MUSAIC 现有业务模块。

## 3.3 与正式项目的关系

第一阶段验证通过后，再规划如何把验证成果迁移到正式架构。

未来正式架构可以考虑：

```text
musaic/
│
├── packages/
│   ├── musaic_extension_api/
│   ├── musaic_extension_sdk/
│   ├── musaic_extension_runtime/
│   ├── musaic_extension_runtime_flutter_eval/
│   ├── musaic_extension_manager/
│   └── musaic_extension_cli/
│
├── lib/
│   ├── core/
│   │   └── extensions/
│   │
│   └── features/
│       └── extensions/
│
└── dev/
    └── extension_lab/
```

这是未来目标结构，不要求第一阶段实现。

---

# 四、Dart-first 扩展配置系统（强制要求）

MUSAIC 扩展配置必须使用 Dart。

**不要求第三方开发者手写 JSON、YAML 或其他配置语言。**

既然扩展本身使用 Dart 开发，就应该使用统一的 Dart API 描述：

- 扩展基本信息。
- 扩展版本。
- 扩展入口。
- 能力声明。
- 权限声明。
- 网络 API 白名单。
- Runtime 兼容要求。
- 扩展依赖（如果后续需要）。

采用 Dart DSL（声明式配置）。

## 4.1 扩展配置示例

以下是目标 API 的示意，实际接口以 PoC 验证和正式 API 设计为准：

```dart
class AudiusExtension extends MusicSourceExtension {
  @override
  ExtensionConfig get config => ExtensionConfig(
    id: 'audius',
    name: 'Audius',
    version: '1.0.0',
    description: 'Audius music source',
    author: 'MUSAIC Community',

    capabilities: [
      MusicCapability.search,
      MusicCapability.albums,
      MusicCapability.tracks,
      MusicCapability.playlists,
    ],

    permissions: [
      NetworkPermission(
        origin: 'https://api.audius.co',
        methods: [
          HttpMethod.get,
        ],
        paths: [
          '/v1/tracks/**',
          '/v1/albums/**',
        ],
      ),

      StoragePermission.readWrite,
    ],
  );

  @override
  Future<void> initialize(
    ExtensionContext context,
  ) async {
    // 初始化
  }

  @override
  Future<SearchResult> search(
    String query,
  ) async {
    // 搜索音乐
  }
}
```

配置类型建议：

- ExtensionConfig
- NetworkPermission
- StoragePermission
- MusicCapability
- RuntimeRequirement
- ExtensionDependency
- ExtensionAuthor

不要求开发者使用 JSON 描述这些内容。

## 4.2 配置必须静态提取

安装扩展之前，MUSAIC 必须知道：

- 扩展是谁。
- 扩展需要哪些权限。
- 扩展支持什么能力。
- 扩展需要什么 Runtime 版本。

但不能为了读取这些信息而执行不可信扩展代码。

不能使用：

```dart
final extension = loadExtension();
final config = extension.config;
```

因为这意味着必须先执行扩展，才能知道它申请了什么权限。

正确方案：

**Dart DSL → Dart 静态分析 → 配置提取 → 二进制元数据 → 扩展安装时读取。**

建议使用 Dart Analyzer 对扩展配置声明进行静态解析。

需要研究：

- AST 解析。
- 常量表达式求值。
- 静态字段提取。
- 配置结构校验。
- 不支持的动态表达式检测。

例如：

```dart
permissions: [
  NetworkPermission(
    origin: 'https://api.example.com',
    methods: [HttpMethod.get],
    paths: ['/v1/tracks/**'],
  ),
]
```

应该能够静态提取。

但下面这种动态配置：

```dart
permissions: loadPermissionsFromNetwork()
```

必须拒绝。

权限配置必须是编译期可确定的静态声明。

## 4.3 二进制元数据

开发者不需要手写 metadata 文件。

Extension CLI 在编译阶段生成独立元数据。

元数据至少包含：

- 扩展 ID。
- 扩展名称。
- 扩展版本。
- 作者。
- 扩展 API 版本。
- Runtime 兼容信息。
- 入口定义。
- Capability。
- Network Permission。
- 其他权限。
- 元数据格式版本。

元数据格式可以使用自定义二进制格式或适合的序列化方案。

不要求把 JSON 作为扩展的主要配置格式。

必须保证：

1. 元数据可以在不执行扩展代码的情况下读取。
2. 元数据结构具有版本。
3. 元数据可以进行完整性校验。
4. 元数据与执行产物之间有明确关联。
5. 安装前能够完成权限审查。
6. 扩展无法在运行时修改自己的已授权权限声明。

## 4.4 配置与 Runtime 解耦

Dart DSL 属于 Extension API。

不得引用 flutter_eval 的类型。

即使未来更换 Runtime，开发者使用的配置接口也应保持稳定。

如果更换 Runtime 导致扩展需要重新编译，可以接受；不应该要求开发者重新学习另一套配置语言。

---

# 五、扩展基础规范

所有扩展实现统一基础接口。

示意：

```dart
abstract interface class MusicSourceExtension {
  ExtensionConfig get config;

  Future<void> initialize(
    ExtensionContext context,
  );

  Future<void> dispose();
}
```

扩展能力采用组合式设计，不要求所有音乐源实现全部能力。

至少考虑：

- SearchCapability
- AlbumCapability
- TrackCapability
- ArtistCapability
- PlaylistCapability
- FavoritesCapability
- AuthenticationCapability
- PlaybackCapability

不同音乐源可以实现不同能力。

不能通过：

```dart
if (extension is AudiusExtension)
```

来判断是否支持某项业务。

应该通过能力声明和能力接口进行判断。

---

# 六、统一音乐领域模型

不同音乐平台的数据结构可能完全不同。

MUSAIC 不能直接将各个平台的 DTO 暴露给整个应用。

需要有统一 Domain Model。

至少包含：

- Track
- Album
- Artist
- Playlist
- ArtworkReference
- PlayableResource
- SearchResult
- Page

要求：

1. 每个实体必须保留 sourceId。
2. 不同音乐源的资源 ID 不允许冲突。
3. 扩展内部负责 DTO 到 Domain Model 的转换。
4. 不得为了统一数据结构丢失平台特有字段。
5. 不假设所有歌曲都有专辑。
6. 不假设所有音乐源都支持登录。
7. 不假设所有音乐源都支持收藏。
8. 不将 Playlist 和 Album 混为一谈。
9. 支持分页和游标。
10. 保持模型版本兼容性。

建议资源标识具有来源语义：

```text
audius:track:123
apple_music:song:123
```

实际内部模型也可以将 sourceId 和原始资源 ID 分开存储。

---

# 七、网络访问权限系统（最重要的安全模块）

MUSAIC 的扩展系统必须拥有严格的网络访问白名单。

这里的 API 指扩展要请求的 RESTful 网络 API，而不是 MUSAIC 提供给扩展调用的 Host API。

扩展必须在 Dart 配置中声明允许访问的网络地址。

例如：

```dart
NetworkPermission(
  origin: 'https://api.audius.co',
  methods: [
    HttpMethod.get,
  ],
  paths: [
    '/v1/tracks/**',
    '/v1/albums/**',
  ],
)
```

## 7.1 网络权限规则

1. 未声明 Network Permission 的扩展，完全禁止网络访问。
2. 已声明但用户未授权的扩展，禁止网络访问。
3. 已授权的扩展，只能访问声明的 Origin。
4. HTTP Method 必须匹配声明。
5. URL Path 必须匹配声明。
6. 默认只允许 HTTPS。
7. 禁止通过 HTTP Redirect 跳转到未授权 Origin。
8. 扩展增加新的网络权限时，必须重新征求用户同意。
9. 用户撤销权限后，立即阻止后续请求。
10. 禁止通过不严谨的通配符绕过域名边界。
11. 禁止访问未授权的 localhost、内网和私有 IP。
12. 需要考虑 DNS Rebinding 和重定向安全问题。

## 7.2 用户授权

安装扩展时读取静态元数据，展示权限。

例如 Audius：

- GET https://api.audius.co/v1/tracks/**
- GET https://api.audius.co/v1/albums/**

用户明确同意后才允许扩展发起这些请求。

用户可以在后续设置中撤销权限。

不能默认把所有扩展权限一次性全部授权。

## 7.3 网络请求唯一入口

扩展只能通过 MUSAIC 提供的 Host Network API 访问网络。

禁止直接调用：

- HttpClient
- Dio
- Socket
- WebSocket
- 原生网络接口
- 其他可以绕过权限检查的网络能力

网络请求必须经过：

```text
Extension
   │
   ▼
Host Network API
   │
   ▼
Extension Identity
   │
   ▼
Permission Manager
   │
   ▼
Origin / Method / Path Validator
   │
   ▼
Network Client
```

必须在每一次请求时检查。

不能只在安装时检查一次。

不能假设仅仅使用解释器就自动形成安全沙箱。

必须验证扩展能否通过其他方式获得网络能力。如果底层 Runtime 暴露了未经限制的标准库网络接口，必须限制或移除对应能力。

---

# 八、Host API 设计

MUSAIC 向扩展开放统一的宿主接口。

这里的 Host API 是 MUSAIC 提供给扩展的受控能力，不是扩展自身请求的 RESTful API。

第一版规划：

| Host API           | 职责                   |
| ------------------ | ---------------------- |
| HostNetwork        | 受权限约束的网络请求   |
| HostStorage        | 扩展独立存储           |
| HostLogger         | 日志                   |
| HostMusic          | 音乐领域数据能力       |
| HostPlayback       | 播放资源解析和播放控制 |
| HostArtwork        | 图片加载和缓存         |
| HostAuthentication | 扩展认证信息管理       |

要求：

1. 扩展不能直接访问 MUSAIC 内部数据库。
2. 扩展不能直接访问播放器实例。
3. 扩展不能直接访问其他扩展的存储。
4. 扩展不能直接调用原生 API。
5. 所有敏感操作必须进行权限检查。
6. Host API 必须有版本号。
7. 扩展 API 版本不兼容时拒绝加载。
8. Host API 的内部实现可以自由更换。
9. 扩展只能看到公开接口，不能获得内部对象引用。
10. 所有跨 Runtime 参数和返回值必须经过明确的序列化与类型映射。

第一阶段 PoC 只需要实现最小 Host API：

- PlatformInfo
- Logger
- Network

其他 Host API 在未来正式集成时再实现。

---

# 九、扩展包格式

未来设计统一的 `.musaic-extension` 扩展包。

示例：

```text
audius.musaic-extension
│
├── metadata.bin
├── extension.evc
├── assets/
│   └── icon.png
└── signature
```

这里的文件名和格式属于初步设计，需要根据 flutter_eval 的实际产物格式确定。

要求：

- 扩展基本信息。
- 元数据版本。
- Extension API 版本。
- Runtime 兼容要求。
- 执行产物格式。
- 编译器版本。
- 扩展入口。
- 权限声明。
- 能力声明。
- 资源文件。
- 完整性校验。
- 签名验证。

第三方开发者不需要手写 metadata.bin。

由 Extension CLI 根据 Dart 配置自动生成。

## 9.1 扩展安装流程

正式阶段的安装流程：

1. 下载扩展包。
2. 校验包结构。
3. 验证签名和完整性。
4. 读取二进制元数据。
5. 校验 Extension API 版本。
6. 校验 Runtime 兼容性。
7. 展示网络和其他权限。
8. 用户同意。
9. 安装扩展。
10. 初始化 Runtime。
11. 加载执行产物。
12. 创建扩展实例。
13. 注入 Host API。
14. 调用 initialize。

安装、启用、加载、执行是不同状态，不能混为一谈。

---

# 十、扩展 Runtime 和生命周期

正式系统需要统一管理扩展生命周期。

至少包括：

- Runtime 初始化。
- 扩展产物加载。
- 扩展实例创建。
- 扩展初始化。
- 扩展运行。
- 扩展暂停（如 Runtime 支持）。
- 扩展销毁。
- 扩展异常。
- 资源释放。
- 扩展更新。
- 扩展卸载。

需要考虑：

1. 一个扩展异常不能导致整个 MUSAIC 崩溃。
2. 一个扩展不能无限占用 CPU。
3. 一个扩展不能无限占用内存。
4. 异步请求需要超时控制。
5. 需要支持请求取消。
6. 扩展卸载后不能继续调用 Host API。
7. 扩展权限撤销后必须立即阻止后续操作。
8. 扩展更新不能破坏旧版本的可恢复性。
9. 扩展之间不能直接访问对方内部实例。
10. 扩展执行状态必须可以观察和诊断。

如果 Runtime 无法提供真正的强制执行时间或内存限制，必须明确报告其限制，不能只在业务层设置一个超时就声称实现了完整隔离。

---

# 十一、播放架构

音乐源扩展不应该拥有自己的播放器。

扩展负责：

- 搜索音乐。
- 获取专辑、歌曲、歌单。
- 数据转换。
- 解析播放资源。
- 处理播放地址刷新。
- 处理平台认证要求。

MUSAIC 负责：

- 播放器实例。
- 播放队列。
- 播放状态。
- 音频焦点。
- 播放生命周期。
- 音效和震动。
- 音频缓存。

扩展通过 PlaybackCapability 返回 PlayableResource。

MUSAIC 统一 Playback Engine 负责实际播放。

不能让每个扩展各自创建一个播放器实例。

---

# 十二、第三方扩展开发工具（CLI）

正式系统需要提供独立的 `musaic_extension_cli`。

建议支持：

```bash
musaic-extension create
musaic-extension analyze
musaic-extension build
musaic-extension validate
musaic-extension package
```

其中：

### create

创建 Dart 音乐源扩展项目模板。

### analyze

使用 Dart Analyzer 静态检查：

- 扩展配置。
- 权限声明。
- Capability。
- 入口定义。
- 不支持的动态配置表达式。
- API 兼容性。

### build

编译扩展。

根据实际 Runtime Backend 生成对应执行产物。

### validate

检查：

- 配置是否合法。
- 权限是否有效。
- 扩展入口是否存在。
- API 版本是否兼容。
- 依赖是否满足。
- 是否存在不允许的能力引用。

### package

生成 `.musaic-extension` 扩展包。

第三方开发者只需要安装 Dart SDK 和 MUSAIC Extension SDK，不需要为了开发普通音乐源扩展而安装完整 Flutter SDK。

必须验证这个目标是否能够通过当前编译和 Bridge 机制实现。

---

# 十三、iOS App Store 合规

iOS 是第一优先平台。

必须单独研究：

- Apple App Review Guidelines 2.5.2
- Apple App Review Guidelines 4.7
- Apple Developer Program License Agreement 3.3.1(B)

不能认为使用解释器就自动符合 Apple 政策。

需要重点研究：

1. 动态执行解释型代码的具体条件。
2. 第三方扩展的功能边界。
3. 扩展目录和分发形式。
4. 用户授权要求。
5. 扩展能否调用宿主 API。
6. 是否存在向扩展开放原生 API 的问题。
7. 扩展更新机制。
8. 用户生成或第三方提供的扩展内容审核要求。
9. 年龄评级和不适宜内容处理。

扩展只能用于 MUSAIC 的音乐源扩展，不得通过扩展：

- 下载并执行任意原生可执行文件。
- 绕过 App Store 支付规则。
- 创建其他应用的下载市场。
- 绕过系统隐私权限。
- 调用未经允许的原生 API。
- 以扩展形式改变 App 的主要用途。

macOS 如果通过 Mac App Store 分发，也需要单独研究其规则。

技术可行性和 App Store 审核合规性是两个独立验收项目。

---

# 十四、第一阶段 PoC 的具体实施计划

第一阶段只在 MUSAIC 仓库的 `dev/extension_lab/` 内建设独立验证工程。

不集成 MUSAIC 主应用。

按照以下顺序执行。

## Phase 1.1：技术调研

深入阅读：

- flutter_eval 官方文档。
- dart_eval 官方文档。
- 两个项目当前版本源码。
- 编译器实现。
- EVC 字节码格式。
- Runtime 实现。
- Bridge 机制。
- Future 和异步调用。
- 第三方 Package 支持。
- Flutter AOT 兼容性。
- Android、iOS、macOS 平台实现。

必须记录：

- 能力。
- 限制。
- 依赖。
- 兼容版本。
- 已知问题。
- 可能的替代方案。

不要只看 README 就开始写代码。

## Phase 1.2：Runtime 抽象

建立：

- ExtensionRuntime
- ExtensionInstance
- ExtensionArtifact
- RuntimeCapabilities
- RuntimeException

所有接口不依赖 flutter_eval。

建立 FlutterEvalRuntime Adapter。

验证通过统一抽象加载和执行扩展。

## Phase 1.3：Dart 配置 DSL

建立最小配置：

```dart
ExtensionConfig(
  id: 'hello_music',
  name: 'Hello Music',
  version: '1.0.0',
  permissions: [
    NetworkPermission(
      origin: 'https://api.example.com',
      methods: [HttpMethod.get],
      paths: ['/v1/**'],
    ),
  ],
  capabilities: [
    MusicCapability.search,
  ],
)
```

使用 Dart Analyzer 静态提取配置。

不允许执行扩展代码读取配置。

生成独立元数据并验证可以读取。

## Phase 1.4：Hello Extension

创建：

```dart
class HelloExtension {
  Future<String> hello() async {
    return 'Hello from MUSAIC Extension';
  }
}
```

完成：

- 编译。
- 打包。
- 加载。
- 实例化。
- 调用。
- 返回值转换。
- 卸载。
- 重新加载。

Test Host 不得直接依赖 HelloExtension 源码。

## Phase 1.5：异步能力

验证：

- Future。
- 多次异步调用。
- 异步异常。
- 超时。
- 取消任务。
- 并发调用。
- 多扩展实例。
- 资源释放。

Stream 可以作为独立验证项目。

不能只验证同步函数。

## Phase 1.6：Host API Bridge

建立最小 Host API：

```dart
abstract interface class ExtensionHost {
  Future<String> getPlatformInfo();

  Future<void> log(String message);

  Future<NetworkResponse> request(
    NetworkRequest request,
  );
}
```

验证：

- Dart 类型映射。
- 参数传递。
- 返回值传递。
- Future 跨 Runtime 边界。
- 异常转换。
- 扩展身份绑定。
- 未开放的宿主对象不可访问。

## Phase 1.7：网络权限

完成独立网络权限测试：

- 未声明权限，拒绝。
- 未授权，拒绝。
- 已授权且匹配，允许。
- Origin 不匹配，拒绝。
- Method 不匹配，拒绝。
- Path 不匹配，拒绝。
- 重定向到未授权域名，拒绝。
- 权限撤销后，拒绝。

这一阶段不需要开发完整权限 UI。

## Phase 1.8：扩展产物独立性

必须证明：

- 扩展可以独立编译。
- 扩展可以独立打包。
- Test Host 不需要引用扩展源码。
- 新扩展可以在不重新编译 Test Host 的情况下加载。
- 扩展更新后能够重新加载。
- 元数据与执行产物可以分别校验。
- Runtime Adapter 能够加载产物。

如果 flutter_eval 要求生成特定 Bridge、类型注册代码或预编译依赖，必须明确记录。

## Phase 1.9：三平台 Release 验证

必须分别在：

- Android Release。
- iOS Release。
- macOS Release。

验证：

1. 文件读取。
2. 字节码加载。
3. 扩展实例化。
4. 同步方法。
5. 异步方法。
6. Host API Bridge。
7. 网络权限。
8. 扩展卸载。
9. 重复加载。
10. 异常处理。

不能只在 Debug 模式验证。

不能用一个平台的成功结果代替另外两个平台的验证。

---

# 十五、测试和工程质量要求

- 高内聚、低耦合。
- 单一职责。
- 明确依赖方向。
- Runtime 完全可替换。
- 不滥用抽象。
- 不引入不必要的依赖注入框架。
- 不提前实现未经验证的功能。
- 不允许 Runtime 类型泄漏。
- 不允许扩展绕过 Host API。
- 不允许扩展绕过权限系统。
- 不允许扩展绕过网络白名单。
- 不允许扩展直接访问原生接口。
- 不允许假设所有音乐源具有相同能力。
- 所有新增注释使用中文。
- 保持 PoC 可以单独构建、运行和测试。
- 所有关键技术决策记录到文档。
- 所有新增模块统一使用 Extension 命名。

测试原则：

先完成技术验证，再进行相关功能测试。

不要擅自执行全项目测试。

只运行当前阶段必要的测试。

---

# 十六、第一阶段最终交付和验收标准

第一阶段只交付 MUSAIC 仓库内的独立 PoC，不集成主应用。

### Runtime 解耦

- [ ] 存在独立 ExtensionRuntime 抽象。
- [ ] 存在 ExtensionInstance 抽象。
- [ ] flutter_eval 只存在于 Runtime Adapter。
- [ ] 公共 API 不依赖 flutter_eval。
- [ ] Extension SDK 不依赖 flutter_eval。
- [ ] 可以在架构上替换 Runtime Adapter。

### Dart 配置

- [ ] 使用 Dart DSL 定义扩展配置。
- [ ] 不要求手写 JSON/YAML。
- [ ] 可以通过 Dart Analyzer 静态提取。
- [ ] 可以生成独立元数据。
- [ ] 安装前不需要执行扩展代码。
- [ ] 动态配置表达式可以被检测和拒绝。

### 动态执行

- [ ] 独立 Dart 扩展可以编译。
- [ ] 可以生成独立扩展产物。
- [ ] Test Host 不依赖扩展源码。
- [ ] 可以动态加载。
- [ ] 可以实例化。
- [ ] 可以调用同步方法。
- [ ] 可以调用异步方法。
- [ ] 可以注入 Host API。
- [ ] 可以卸载并重新加载。

### 网络安全

- [ ] 扩展可以声明 RESTful API 白名单。
- [ ] 未声明网络权限时完全禁止访问。
- [ ] 用户未授权时禁止访问。
- [ ] Origin 检查正确。
- [ ] Method 检查正确。
- [ ] Path 检查正确。
- [ ] Redirect 检查正确。
- [ ] 权限撤销能够立即生效。

### 跨平台

- [ ] Android Release 验证通过。
- [ ] iOS Release 验证通过。
- [ ] macOS Release 验证通过。

### 项目位置和隔离

- [ ] PoC 位于 MUSAIC 仓库内。
- [ ] PoC 位于 `dev/extension_lab/` 独立目录。
- [ ] 不修改 MUSAIC 主应用业务代码。
- [ ] 不在主应用引入 flutter_eval。
- [ ] 不迁移 Audius。
- [ ] 不接入现有播放器。
- [ ] 不修改 Artwork Pipeline。
- [ ] Test Host 可以独立运行。

### 文档

- [ ] README。
- [ ] 独立工程架构文档。
- [ ] Runtime 抽象文档。
- [ ] flutter_eval 技术验证报告。
- [ ] Dart 配置 DSL 文档。
- [ ] 权限模型文档。
- [ ] 三平台兼容性报告。
- [ ] 已知限制和风险。
- [ ] 下一阶段实施建议。

---

# 十七、执行纪律

请严格按照以下顺序执行：

1. 先研究 flutter_eval 和 dart_eval。
2. 评估当前版本能力和平台限制。
3. 先设计 Extension Runtime 抽象。
4. 在 MUSAIC 仓库内创建 `dev/extension_lab/`。
5. 实现 Dart 配置 DSL 和静态提取。
6. 实现 Hello Extension。
7. 实现最小 Host API。
8. 实现网络权限验证。
9. 验证 Android、iOS、macOS Release。
10. 输出完整技术报告。

**第一阶段完成后立即停止。**

不允许擅自开始：

- MUSAIC 主项目集成。
- Audius 迁移。
- 扩展市场开发。
- 正式 Extension Manager。
- 正式扩展设置 UI。
- 完整音乐源业务重构。

只有独立 PoC 全部验收通过后，才进入下一阶段。

最终目标：

**在 MUSAIC 仓库内建立一套以 Dart 为扩展开发语言、以稳定 Extension API 为核心、以可替换 Runtime 为执行基础、以 Dart DSL 为配置方式、以 Host API 和权限系统为安全边界的动态音乐源扩展架构。**

flutter_eval 只是第一种 Runtime 实现，绝不能成为整个系统的架构前提。

整个项目统一使用 Extension 命名，不再使用 Plugin 命名。
