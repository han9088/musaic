# Musaic 音乐源扩展开发指南

Musaic 的音乐源扩展用 Dart 实现，交付物是签名后的 `.musaic` 文件。以下示例编写一个可离线查询的曲库，先用命令行调用，再导入 Android、iOS 或 macOS 上的 Musaic 实验室。主应用在扩展详情中浏览曲库和管理账号。选中一个扩展后，竖屏画布和横屏 Cover Flow 都展示它的音乐源播放列表。扩展播放可用独立 Flutter 示例验证。[主应用使用手册](usage.md) · [独立 Audius 播放示例](../examples/audius_app/README.md)

如果你维护的是产品运行时，想了解这组音乐接口如何建立在 extrt 上，见[基于 Extension Runtime 开发自己的插件系统](../../packages/extrt/docs/custom-runtime.md)。下文从音乐源作者的角度说明如何实现它提供的接口。

## 1. 准备工具

从 Musaic 仓库根目录执行。编译、签名和命令行调试使用仓库固定的 Flutter SDK 随附的 Dart。以下命令都在 `musaic_extension` 下运行，示例源码和产物保存在 Git 忽略的 `.lab/` 中。

```sh
mise install
cd musaic_extension
mise exec -- dart pub get
mkdir -p .lab/author-demo/source
```

## 2. 编写配置和入口类

把以下配置保存为 `.lab/author-demo/source/config.dart`。`entrypoint` 必须与入口类名称一致。`id` 用于安装时识别扩展，也必须与返回资源的 `sourceId` 一致。更新现有扩展时保留 `id` 并递增 `version`。[配置字段和允许的 Dart 语法](dart-configuration.md)

```dart
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

const config = ExtensionConfig(
  id: 'demo_library',
  name: 'Demo Library',
  version: '1.0.0',
  author: 'Your Name',
  entrypoint: 'DemoLibrary',
  capabilities: [MusicCapability.tracks],
);
```

把以下实现保存为同目录的 `extension.dart`。空关键词列出曲目，输入关键词按曲名筛选，传入 `item` 时按 ID 查询。这一页包含全部结果，所以 `nextCursor` 为 `null`。

```dart
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

class DemoLibrary implements MusicSourceExtension, TracksCapability {
  static const _track = Track(
    ResourceId('demo_library', MusicResourceKind.track, 'demo_track'),
    'Demo Track',
  );

  @override
  Future<void> initialize(ExtensionContext context) async {}

  @override
  Future<Page<Track>> queryTracks(CatalogQuery query) async {
    if (query.parent != null || query.cursor != null) {
      return const Page<Track>([]);
    }
    final item = query.item;
    if (item != null && item.id != _track.ref.id) {
      return const Page<Track>([]);
    }
    if (!_track.title.toLowerCase().contains(query.text.trim().toLowerCase())) {
      return const Page<Track>([]);
    }
    return const Page<Track>([_track]);
  }

  @override
  Future<void> dispose() async {}
}
```

## 3. 编译、签名和调用

`keygen` 在指定目录写入 `builder.key` 私钥和 `trust.pub` 公钥。同一目录只执行一次，后续版本继续使用对应的受信任构建密钥。私钥由构建者保管。`analyze` 会实际编译字节码，`inspect` 则用公钥验证成品并显示声明的能力和权限。

```sh
mise exec -- dart run bin/extension.dart keygen .lab/author-demo
mise exec -- dart run bin/extension.dart analyze .lab/author-demo/source
mise exec -- dart run bin/extension.dart build .lab/author-demo/source \
  .lab/author-demo/demo_library.musaic .lab/author-demo/builder.key
mise exec -- dart run bin/extension.dart inspect \
  .lab/author-demo/demo_library.musaic .lab/author-demo/trust.pub
mise exec -- dart run bin/extension.dart call \
  .lab/author-demo/demo_library.musaic .lab/author-demo/trust.pub \
  queryTracks '{"text":"demo","limit":10}'
```

最后一条命令应返回一条 `id` 为 `demo_track`、`title` 为 `Demo Track` 的曲目。把 `text` 改成 `missing` 应得到空的 `items` 列表。联网扩展可先通过 `inspect` 看权限的顺序，再给 `call` 传入 `--grant=0` 等选项。索引从 `0` 开始，每次 CLI 调用都创建新会话。[命令行调试与排错](usage.md#通过命令行调试-audius)

## 4. 在 Musaic 中安装

1. 使用自生成密钥在主应用调试时，在本地开发副本中用 `.lab/author-demo/trust.pub` 替换仓库根目录下的 `assets/extension_lab/trust.pub`，再重新构建该应用。已安装的发行版只接受其内置公钥对应的签名。要在现有发行版试用，可先导入仓库随附的已签名示例。[签名与安装说明](usage.md#在-musaic-主应用中安装和切换) · [Deezer 示例包](../examples/deezer_catalog/deezer.musaic)
2. 打开设置 → 实验室 → 音乐源拓展，点「从.musaic安装」并选择 `demo_library.musaic`。打开已安装的 **Demo Library**，选择「曲目」，输入 `demo` 并提交查询。示例使用固定数据，无需授权网络或登录。
3. 修改曲名并递增 `config.dart` 的 `version`，用同一个构建密钥重新打包、安装。相同 `id` 的包会替换原安装项。若 CLI 可以验签而 App 拒绝导入，核对 App 构建时内置的公钥是否与 CLI 使用的 `trust.pub` 相同。

## 5. 音乐源作者 API

在 `config.dart` 的 `capabilities` 数组声明下表第一列的 `MusicCapability` 枚举值，在 `extension.dart` 的入口类实现对应接口。生命周期、搜索、曲库、账号和播放方法均返回 `Future<T>`；表中给出 `T`。返回 SDK 模型即可，Musaic 构建器负责生成跨 isolate 的编解码代码。

| 能力 | 作者实现的方法 → 结果 | 什么时候用、该返回什么 |
| --- | --- | --- |
| 所有音乐源 | `MusicSourceExtension.initialize(ExtensionContext context)`、`dispose()` → `void` | 宿主加载包时构造一个无参实例，并等待初始化完成再调用。按需把 context 保存在实例字段里。正常卸载时清理插件自己的资源；需要保留的数据应在使用时写入存储。 |
| `search` | `SearchCapability.search(String query)` → `SearchResult` | 按关键词返回曲目，例如 `SearchResult(Page<Track>([track]))`。普通搜索宿主取请求上限内的曲目，结果为单页。 |
| `search` + `pagedSearch` | `PagedSearchCapability.searchPage(SearchPageRequest request)` → `SearchResult`，同时实现 `search` | 宿主优先调用分页方法。读 `request.query`、`limit` 和 `cursor`，最多返回请求数量；通过 `SearchResult(Page(tracks, nextCursor: next))` 继续同一查询。最后一页用 `null`。 |
| `albums` | `AlbumsCapability.queryAlbums(CatalogQuery query)` → `Page<Album>` | 列出专辑，或响应 `parent` 为艺人的查询，返回这个艺人的专辑。 |
| `artists` | `ArtistsCapability.queryArtists(CatalogQuery query)` → `Page<Artist>` | 列出艺人或按 ID 返回某个艺人。 |
| `playlists` | `PlaylistsCapability.queryPlaylists(CatalogQuery query)` → `Page<Playlist>` | 返回服务端或本地歌单目录。用户打开歌单时，宿主用歌单引用作为 `queryTracks` 的 `parent`。要在画布上展示条目，用下文的 `context.playlist.publish`。 |
| `tracks` | `TracksCapability.queryTracks(CatalogQuery query)` → `Page<Track>` | 列出曲目、精确读取一首，或按专辑、歌单等父资源列出子曲目。第 2 节是完整离线实现。 |
| `artwork` | `ArtworkCapability.queryArtwork(CatalogQuery query)` → `Page<ArtworkReference>` | 返回封面引用和 HTTPS 图片地址，例如 `ArtworkReference(ref, url)`，其中 `ref.kind` 为 `artwork`。 |
| `authentication` | `AccountCapability.currentUser()` → `ExtensionUser` | 同时填写签名配置的 `account`。登录后用 `requestAuthenticated` 读资料，返回 `ExtensionUser(id, name, avatarUrl: ...)`，其中 ID 应稳定非空，头像可省略或使用 HTTPS。宿主用这个 ID 绑定账号存储。 |
| `playback` | `PlaybackCapability.resolve(ResourceId track)` → `PlayableResource` | 在宿主准备播放时，检查可播放性并返回 `PlayableResource(track, url, expiresAt: ...)`。引用必须对应请求的曲目；URL 必须是有主机名、无内嵌凭据及片段的 HTTPS 地址。临时地址可填写过期时间。 |

当前枚举还保留了 `favorites`。Musaic 编译器没有为它注册方法，单独声明会在能力与实现的一致性检查处失败。需要提供收藏内容时，可以用现有的歌单或曲目查询来表达。[能力与实际分发](../packages/musaic_extension_compiler/lib/musaic_extension_compiler.dart)

### 查询参数、资源和结果页

| 类型 | 作者如何读写 |
| --- | --- |
| `ResourceId(sourceId, kind, id)` | `sourceId` 填 `config.id`，`kind` 使用 `MusicResourceKind.track / album / artist / playlist / artwork` 中对应的枚举成员，`id` 是平台内稳定且非空的字符串。 |
| `CatalogQuery({item, parent, text, limit, cursor})` | 默认 `text = ''`、`limit = 20`。列表查询按文本或父资源筛选；精确查询传 `item`，同时保持 `text` 为空、`parent` 和 `cursor` 为 null。只返回同 ID 的一项，查无记录返回空页。 |
| `SearchPageRequest(query, {limit, cursor})` | 两类查询都使用长度最多 256 的文本，`limit` 为 1 至 50；首个请求省略游标，后续请求原样传回上一页生成的非空游标（最多 2048 个码元）。 |
| `Album`、`Artist`、`Playlist`、`Track` | 均以 `(ref, title, extra: {...})` 创建。`extra` 存 JSON 兼容的来源字段；`Track` 还接受可选 `album`，其值为同源专辑的 `ResourceId`。 |
| `Page<T>(items, {nextCursor})` | 曲库调用使用 `Page<T>`，搜索使用 `SearchResult(Page<Track>(...))`。空结果用空数组。精确查询的页没有后续游标；列表的游标由插件解释。 |

例如，要用第 2 节的最小音乐源查**一首曲目**，将第 3 节 `queryTracks` 命令的最后一个参数换成下面的 JSON。结果应只包含 `demo_track`；将 ID 换为 `missing`，应返回空页。

```json
{"item":{"sourceId":"demo_library","kind":"track","id":"demo_track"},"text":"","limit":1}
```

### 在插件里调用宿主

以下方法都从 `initialize` 收到的 `context` 访问。网络、账号和存储沿用 extrt 的权限和隔离规则；音乐源 SDK 增加了发布条目的接口。

| 用途 | 调用与返回值 |
| --- | --- |
| 公开请求 | `await context.request('GET', url)` 返回 `NetworkResponse`，读 `status` 和 `body`；需要 JSON 时用 `jsonDecode(reply.body)`。在签名配置声明精确来源、方法及路径，用户在当前会话授权后才能访问。公开重定向的每一跳都检查授权。 |
| 登录状态和私有请求 | `await context.isSignedIn()` 返回 `bool`。`await context.requestAuthenticated('GET', url)` 使用同一返回类型。OAuth、个人令牌或 Cookie 由宿主保管；请求须直接访问配置的 API 来源并匹配已授权的规则。 |
| 平台与日志 | `await context.getPlatformInfo()` 返回宿主操作系统字符串。`await context.log('loaded')` 把消息交给宿主的 logger；CLI 写入 stderr，主 App 当前会话的 logger 忽略该消息。 |
| 存储 | `context.storage` 按源隔离，`context.accountStorage` 按源和账号隔离。两者都有 `read(key)`、`write(key, value)`、`remove(key)` 和 `keys()`，完整例子见第 6 节。 |
| 向 Musaic 发布或撤下条目 | `await context.playlist.publish(PlaylistItem(ref, title, artist: ...), artworkUrl: ...)` 和 `await context.playlist.remove(ref)`。可用性取决于宿主是否提供发布与撤下回调；主 App 提供这两项，Lab CLI 只接入本地存储。[发布示例](#音乐源播放列表) |

公开分页搜索和播放可参考 Audius，五种曲库查询可参考 Deezer，登录和私有请求可参考 Record Shelf。[Audius 分页和播放](../examples/audius_extension/extension.dart) · [Deezer 曲库](../examples/deezer_catalog/extension.dart) · [账号配置与完整接入](catalog-and-accounts.md) · [网络权限](permission-model.md)

## 6. 在设备上保存音乐源数据

内置 provider 和安装的插件都使用 `MusicSourceStorage`。每个音乐源有独立的本机空间，可以按键保存任意 JSON 值，例如音乐列表、用户资料、分页游标、设置、字符串或布尔值。每次 `write` 完整替换一个键的值。需要分别更新的记录可以使用不同的键。

| 数据归属 | 插件入口 | 内置 provider 入口 |
| --- | --- | --- |
| 整个音乐源，例如界面设置、公开曲目索引 | `context.storage` | `provider.storage` |
| 当前账号，例如私人歌单、阅读位置 | `context.accountStorage` | `provider.accountStorage(userId)` |

内置 provider 从 `music_provider.dart` 获得这两个入口。宿主从已验签的包确定插件 ID，内置与插件即使同名、同 ID 也分别保存。账号空间还区分访客和各个用户。支持登录的插件通过 `currentUser()` 返回服务方稳定的用户 ID。宿主确认身份后开放该账号的存储，并随有效会话恢复，退出后切回访客空间。账号凭据继续由宿主的安全存储管理。

```dart
await context.storage.write('display', {'sort': 'recent', 'showArtwork': true});
await context.accountStorage.write('playlists', [
  {'id': 'evening', 'title': '夜间', 'trackIds': ['t1', 't2']},
]);
final playlists = await context.accountStorage.read('playlists');
final keys = await context.accountStorage.keys();
await context.accountStorage.remove('playlists');
```

同一音乐源更新或重启后仍可读取已写入的数据。每个键允许 1 到 120 个 UTF-8 字节。缺失的键返回 `null`，已保存的 JSON `null` 可用 `keys()` 判断是否存在。插件单次存储调用的 JSON 请求和响应各支持最多 512 Ki 个 UTF-16 码元。大型曲库可以按页面或曲目分键。CLI 的 `call` 命令把开发数据保存在当前目录的 `.lab/music_source_data/` 下。

## 音乐源播放列表

音乐源播放列表是插件主动发布给 Musaic 展示的条目集合。比如，插件可以发布一首单曲、一张专辑和一个含 30 首歌的歌单，两种视图都会看到这三项。歌单的曲目和顺序由插件管理。用户在主应用选中该音乐源时，竖屏画布和横屏 Cover Flow 读取同一份列表。切换到另一个音乐源时，两种视图都会切换内容。发布、更新和撤下条目只修改该源的列表。主播放器使用自己的播放队列。

| 条目内容 | 填写方式 |
| --- | --- |
| 身份 | `ResourceId(sourceId, kind, id)`。插件的 `sourceId` 取自 `config.id`，`kind` 可为 `track`、`album`、`playlist`，`id` 使用来源内稳定的资源 ID。 |
| 展示信息 | `PlaylistItem(ref, title, artist: ...)`。标题必填，艺人名可省略。 |
| 封面 | 调用 `publish` 时可传 `artworkUrl` 或 `artworkBase64`。两者择一，省略时展示占位封面。 |

### 从本地记录发布条目

下面三个函数可以放在扩展的 `extension.dart` 中，传入 `initialize` 收到的 `ExtensionContext` 即可。示例把歌单结构留在插件的存储里。插件可以只调用 `saveMix`，也可以稍后按自己的规则调用 `publishMix` 或 `withdrawMix`。

```dart
Future<void> saveMix(ExtensionContext context) async {
  await context.storage.write('mix/evening', {
    'title': '夜间',
    'trackIds': ['intro', 'moonlight'],
  });
}

Future<void> publishMix(ExtensionContext context) async {
  final mix = await context.storage.read('mix/evening');
  if (mix is! Map) return;
  const ref = ResourceId('demo_library', MusicResourceKind.playlist, 'evening');
  await context.playlist.publish(PlaylistItem(ref, mix['title'] as String));
}

Future<void> withdrawMix(ExtensionContext context) async {
  const ref = ResourceId('demo_library', MusicResourceKind.playlist, 'evening');
  await context.playlist.remove(ref);
}
```

相同来源、类型和 ID 标识同一项。再次调用 `publish` 会在原位置更新条目，传入本次完整的标题、艺人和封面。调用 `remove` 撤下条目后，`mix/evening` 仍可读取，也可以再次发布。主应用会在设备上保留已发布的条目和插件封面快照，重启后可离线显示。

插件使用远程封面时，当前会话需要相应的 HTTPS GET 授权，重定向的每一跳也需要授权。本地图片传 Base64 编码后的内容，图片字节上限为 2 MiB。发布到列表中的内容按音乐源共享，切换该源的登录账号后仍可见。私人资料及私人列表可放在 `context.accountStorage` 中，由插件决定哪些条目适合展示。

内置 provider 从 `music_provider.dart` 获得 `provider.playlist.publish(...)` 和 `provider.playlist.remove(ref)`，资源的 `sourceId` 使用 `provider.id`。内置和外部来源即使同名、同 ID 也各自保存。在主应用中验证展示和切换，在 CLI 的 `call` 中可验证插件的本地读写。

已有扩展使用的 `context.canvas` 和 `CanvasItem` 仍然可用。维护源码时可改用 `context.playlist` 和 `PlaylistItem`，沿用原有资源 ID 即可更新已发布项。[播放列表 API](../packages/musaic_extension_api/lib/playlist.dart)
