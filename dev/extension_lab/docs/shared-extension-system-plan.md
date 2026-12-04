# Extension Runtime 设计方案

本方案记录通用层与 Musaic 的职责划分。四个 Dart 包和独立宿主的接入示例见 [Extension Runtime 使用说明](../../../packages/extrt/README.md)。

Extension Runtime（简称 `extrt`）是从 Musaic 抽出的通用 Dart 插件系统。其他 Dart / Flutter App 可以用它编写、构建、安装并运行自己的插件。Musaic 是第一个业务宿主，继续向音乐源作者提供当前的类型化 SDK。首版范围取自仓库里已经能运行的功能。

## 另一个 App 怎样使用

以现有 Hello 示例里的 `greeting()` 和 `count()` 为例。另一个 App 的插件作者只导入通用 SDK，写 `config.dart` 和 `extension.dart`，实现初始化、释放和这两个方法。构建工具使用该 App 的构建私钥签包。App 只配置对应公钥和安装目录，验签、加载后即可调用。连续两次调用同一个实例的 `count()` 应得到 1 和 2。整条路径只依赖通用包，不需要音乐源 SDK、Audius 或 Musaic 主工程。

如果这个 App 后来需要有业务含义的类型化方法，可以像 Musaic 一样，在自己的 SDK 定义接口、在构建侧生成相应分发、在宿主侧解析结果。只有插件需要回调 App 的业务功能时，App 才需要提供对应的宿主操作。

## 功能归属

| 现有功能 | Extension Runtime 负责 | Musaic 负责 |
| --- | --- | --- |
| 作者 SDK 和编译 | 两文件入口、静态读取常量配置、受限导入、生命周期、普通方法导出、字节码构建。普通方法继续支持零参数或一个必填位置 `String` 参数，同步或异步返回可编码结果 | 公开的 `musaic_extension_sdk`、`MusicSourceExtension`、音乐能力声明与方法签名的匹配、音乐数据的编解码、经审阅的 Audius 辅助库 |
| 签包与本地安装 | 公共配置字段、签名元数据及图标、产物摘要、大小限制、验签、安装列表、同 ID 暂存后替换、重新读取时验签 | `.musaic` 文件身份和信任根、现有安装目录、文件选择器、实验室开关、选中的音乐源以及更新后的界面状态 |
| 运行与宿主调用 | 复用现有 XVC 执行器。每实例独立 isolate，同实例调用排队，保留超时终止、卸载、关闭会话和清理在途调用。提供平台信息、日志和统一的宿主调用入口 | 曲库查询、搜索与分页、播放地址解析、音乐资源来源校验、列表条目发布和撤下 |
| 网络与账号 | 声明与逐条授权、撤权、重定向检查、受限传输，以及已实现的 OAuth + PKCE、个人令牌、Cookie 会话。凭据由宿主保管。浏览器、Cookie 登录交互、安全存储和回调地址由 App 提供 | 当前登录界面、回调地址和凭据存储位置，并从音乐扩展的 `currentUser()` 取得并绑定稳定用户 ID。音频和封面的类型、大小与交付规则属于音乐侧，底层下载仍复用受授权的传输 |
| 数据与展示 | 按插件和账号隔离的 JSON 键值读写，包含访客空间。宿主从已验签身份和当前会话决定实际存储空间 | 内置 provider 与外部音乐源的命名空间、现有磁盘键和目录、已发布条目与封面。竖屏画布和横屏 Cover Flow 继续消费同一音乐源列表 |

首版沿用现有引擎以及主应用已开放的 Android、iOS、macOS 范围。插件市场、在线分发、新引擎、新平台和动态 Flutter UI 均在本次范围之外。

## 网络权限与宿主授权

网络权限是 `extrt` 的基础功能。插件声明访问范围，宿主 App 让用户选择允许哪些规则，`extrt` 对每次访问强制执行。其他 App 可以直接复用这套机制，自行决定授权界面的样式。

| 环节 | 职责与行为 |
| --- | --- |
| 插件声明 | 作者在 `config.dart` 的 `permissions` 中填写 `NetworkPermission(origin, methods, paths)`。每条规则指定一个精确的 HTTPS 来源、一组 HTTP 方法和一组路径。路径支持精确匹配和末尾的 `/**`。编译器静态检查声明，构建工具将规则写入签名元数据。 |
| 宿主授权 | 宿主从已验签的包读取规则，按整条规则展示。每个新实例默认零授权。沿用 `rules`、`isGranted(index)`、`grant(index)`、`revoke(index)` 四个宿主入口，插件无法自行授权。Musaic 使用现有的扩展详情开关。换包或重新加载后，新会话从零授权开始。 |
| 运行时执行 | 插件通过 SDK 请求网络。`extrt` 核对实际来源、方法和路径，公开请求的每次重定向都重新匹配。传输层校验公网目标与 TLS，限制超时、跳转次数和响应大小。撤权立即取消用过该规则的在途请求，重新授权只对新请求生效。 |
| 私有 API 和媒体 | 带凭据的插件请求还需要有效登录，只发往账号声明的 API 来源，禁止重定向。宿主附加凭据，插件只接收响应。Musaic 根据插件提供的地址下载音频或封面时，同样要经过当前会话的网络权限检查。 |

例如现有 Deezer 插件在**一条**规则里声明了 `https://api.deezer.com` 的 `GET` 和多组路径。用户开启这条规则后，插件可以读取 `/track/123`，向同一路径发送 `POST` 或访问另一域名仍会被拒绝。希望用户分别授权两个用途时，作者应拆成两条规则。[Deezer 配置](../examples/deezer_catalog/config.dart) · [Musaic 授权界面](../../../lib/features/extensions/extension_details_io.dart)

其他能力沿用各自已有的约束。曲库、搜索和播放属于 Musaic 的业务能力，声明这些能力不会授予网络访问权。键值存储由宿主按插件和账号隔离。插件只能调用受控 SDK 暴露的宿主操作，不能直接打开原生文件、套接字或进程。[现有权限模型](permission-model.md)

**独立宿主验收。** 除 Hello 生命周期外，在不依赖 Musaic 的宿主里注入可记录调用的测试传输。已声明但未授权时，底层传输调用次数应为零。授权后相同请求应成功，越界路径和未授权的重定向应被拒绝。在途撤权后，即使立即重授，旧响应也不能交付。重载后再次请求应回到未授权状态。[现有网络会话测试](../test/network_session_test.dart)

## 包与依赖

建议先在同一仓库的 `packages/extrt/` 下维护四个可单独引用的 Dart 包。宿主运行时主包建议直接使用简称 `extrt`，其余包使用 `extrt_` 前缀。Musaic 专属 SDK、工具入口、示例和集成测试继续由 Extension Lab 维护。

| 建议包名 | 对外职责 |
| --- | --- |
| `extrt_sdk` | 作者使用的配置、生命周期、上下文，以及网络、账号状态和存储接口。可被编入插件的代码与宿主 I/O 实现分开 |
| `extrt` | 签名包读写、文件安装、运行时与实例契约、宿主会话、权限、账号及存储。App 通过构造参数提供目录、公钥和平台接入 |
| `extrt_dart_eval` | 封装现有 XVC 编译后端、解释器和 isolate。构建端和运行端有各自入口。引擎类型保留在包内 |
| `extrt_compiler` | 源码检查、配置提取、受限 SDK 源码组装及调用分发生成。独立构建入口提供现有的 `keygen / analyze / build / inspect / call` 流程 |

依赖方向是“业务 SDK → 通用 SDK”，“业务构建工具 → 通用编译工具”，“业务宿主 → 通用运行时和引擎”。通用包之间使用相对路径引用同目录下的包，整个目录移出 Musaic 仓库后仍可解析依赖。Musaic App 的运行侧不需要引入 Analyzer 或业务构建工具。现有 `musaic_extension_*` 作者和宿主入口可以保留，内部逐步改用通用实现。

## 实现时要拆开的四处耦合

1. **编译规则。** 现在 `readConfig` 固定接受 Musaic SDK import 和 `MusicCapability`，`analyzeExtension` 同时写死了 `searchPage`、`queryTracks` 等方法的分发。把静态提取、普通方法签名检查和生命周期生成移入通用编译器。由受信任的业务构建工具提供 SDK 入口、允许打包的源码、能力校验和类型化分发。通用编译器自带普通插件的默认实现。原有能力声明与实现不匹配时仍在构建期报错。[配置读取](../packages/musaic_extension_compiler/lib/config_reader.dart) · [分发生成](../packages/musaic_extension_compiler/lib/musaic_extension_compiler.dart)
2. **包格式与字节码入口。** 文件后缀、包头标识、签名域、能力名称解释和字节码桥地址由宿主及其构建工具共同指定。通用实现共用现有容器布局、签名与摘要算法，并在验签后解析元数据。Musaic 继续使用 `MUSAIC` v1、原签名域、当前支持的元数据布局和 XVC/107。旧字节码仍通过 `package:musaic_extension_sdk/src/bridge.dart` 调用 `hostCall`。其他 App 可采用自己的文件标识、公钥和通用 SDK 桥地址。这些值由 App 选择，插件文件无权指定信任根或注册原生入口。[包读写](../packages/musaic_extension_runtime/lib/src/artifact.dart) · [现有桥地址](../packages/musaic_extension_runtime_flutter_eval/lib/src/abi.dart)
3. **宿主回调。** 现在 `ExtensionHost.call` 既处理平台、日志、网络、账号、存储，也解析 `PlaylistItem`、拉取封面。平台、日志、网络、账号与存储作为通用内置操作。列表操作由宿主创建会话时提供的业务处理器接收，沿用 `canvasPublish` 和 `canvasRemove`。业务处理器只能接收该会话绑定的插件身份及受授权的服务。内置操作不可覆盖，未提供的操作直接拒绝。不同操作延续已有的载荷限制，大图封面和批量存储各走原有限额。[宿主分发](../packages/musaic_extension_runtime/lib/src/host.dart) · [应用会话](../../../lib/services/extensions/extension_session.dart)
4. **安装与持久化。** 从 `ExtensionFiles` 提取目录扫描、验签、暂存和替换。Flutter 侧传入应用目录与公钥，继续处理开关、选择和安装修订号。账号层把目前写死的 OAuth 回调地址改为宿主参数。Musaic 显式传入原值，沿用安全存储、账号键、插件数据和列表快照的现有寻址方式。内置 provider 仍可复用同一份存储实现。[安装文件](../../../lib/storage/extensions/extension_files_io.dart) · [账号实现](../packages/musaic_extension_runtime/lib/src/account.dart) · [存储命名空间](../packages/musaic_extension_api/lib/storage_scope.dart)

## 迁移与验收

| 顺序 | 改动 | 完成条件 |
| --- | --- | --- |
| 1. 固定现有行为 | 用仓库已签名的 Audius、Deezer、Record Shelf 和 Cookie 版作旧包样本，记录当前 CLI、包读取与典型调用结果，并准备保留选择、数据和凭据的旧安装环境 | 后续回归直接使用原始包字节和原安装数据。单独覆盖签名不符、能力不匹配、无授权及已撤权的行为 |
| 2. 跑通独立宿主 | 提取通用 SDK、编译、签包、安装和执行路径，用一个独立最小宿主运行 Hello。测试工程只引用通用包 | 在 Musaic 仓库目录之外，从源码构建、验签安装、调用、同 ID 换包、卸载并重载均成功。构建端和运行端的依赖树中均无 `musaic_*` |
| 3. 接回音乐协议 | 让 Musaic SDK、编译工具、旧包读取与宿主操作使用通用实现，继续提供现有 CLI 和类型化调用 | 原四份签名包可直接加载，原示例源码可原样重新构建。分别回归搜索、曲库、三种账号、键值存储、播放地址及发布条目。音频播放在已有 Audius 播放宿主验收 |
| 4. 验证 App 升级 | 在保留旧数据的 Musaic 上升级，运行现有 Lab、应用层测试和三平台宿主检查 | 已安装源、选中项、有效登录、插件与账号数据、已发布列表和封面均可恢复。安装失败保留原包，同 ID 更新触发现有会话失效检查。竖横屏正确展示，切换音乐源后原播放队列继续播放 |
