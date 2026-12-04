# Musaic 音乐源扩展开发指南

Musaic 的音乐源扩展用 Dart 实现，交付物是签名后的 `.musaic` 文件。以下示例编写一个可离线查询的曲库，先用命令行调用，再导入 Android、iOS 或 macOS 上的 Musaic 实验室。主应用在扩展详情中浏览曲库和管理账号。选中一个扩展后，竖屏画布和横屏 Cover Flow 都展示它的音乐源播放列表。扩展播放可用独立 Flutter 示例验证。[主应用使用手册](usage.md) · [独立 Audius 播放示例](../examples/audius_app/README.md)

## 1. 准备工具

从 Musaic 仓库根目录执行。编译、签名和命令行调试使用仓库固定的 Flutter SDK 随附的 Dart。以下命令都在 `dev/extension_lab` 下运行，示例源码和产物保存在 Git 忽略的 `.lab/` 中。

```sh
mise install
cd dev/extension_lab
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

## 5. 接入真实音乐服务

| 需求 | SDK 能力 | 可参考的实现 |
| --- | --- | --- |
| 曲目搜索和分页 | `SearchCapability`、`PagedSearchCapability`。分页须同时声明 `search` 和 `pagedSearch`，将上页的 `nextCursor` 原样传入下一页。 | [最小搜索](../examples/music_source_extension) · [Audius](../examples/audius_extension) |
| 查询专辑、艺人、歌单、曲目和封面 | 声明对应的曲库能力，用 `CatalogQuery` 传入关键词、资源 ID 或父级引用，返回 `Page<T>`。 | [Deezer](../examples/deezer_catalog) · [曲库接口](catalog-and-accounts.md#扩展作者接入曲库) |
| 登录并读取私有曲库 | 声明 `authentication` 和 `account`，实现 `AccountCapability.currentUser`，通过 `context.requestAuthenticated` 请求私有资源。支持 OAuth 2.0 + PKCE、网站 Cookie 和个人访问令牌。账号流程在主应用中验证。 | [Record Shelf OAuth](../examples/record_shelf) · [Record Shelf Cookie](../examples/record_shelf_cookie) · [账号配置](catalog-and-accounts.md#为自己的服务接入登录) |
| 保存自定义数据并发布列表项 | 通过 `ExtensionContext` 使用音乐源存储、账号存储和播放列表。 | [本地存储](#6-在设备上保存音乐源数据) · [音乐源播放列表](#音乐源播放列表) |
| 解析曲目的播放地址 | 声明 `playback`，实现 `PlaybackCapability.resolve`，返回与请求曲目对应的 `PlayableResource`，媒体地址使用 HTTPS。 | [Audius 扩展源码](../examples/audius_extension/extension.dart) · [独立播放宿主](../examples/audius_app/README.md) |

访问公开 API 时，在 `config.dart` 中用 `NetworkPermission` 声明实际访问的 HTTPS 域名、方法和路径，然后调用 `context.request`。登录后的 API 同样需要用户授予对应规则。若服务或媒体地址有重定向，公开请求的每一跳都要匹配授权规则，带账号凭据的请求则要求直接访问已声明的 API 域名和路径。[网络权限详情](permission-model.md)

接口定义随仓库源码提供。请使用与目标宿主匹配的 SDK 和构建工具生成包。[SDK 入口](../packages/musaic_extension_sdk/lib/musaic_extension_sdk.dart) · [能力和配置](../packages/musaic_extension_api/lib/configuration.dart) · [曲库类型](../packages/musaic_extension_api/lib/catalog.dart) · [搜索和播放类型](../packages/musaic_extension_api/lib/music.dart)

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
