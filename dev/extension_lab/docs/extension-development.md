# Musaic 音乐源扩展开发指南

Musaic 的音乐源扩展用 Dart 实现，交付物是签名后的 `.musaic` 文件。以下示例编写一个可离线查询的曲库，先用命令行调用，再导入 Android、iOS 或 macOS 上的 Musaic 实验室。主应用在扩展详情中浏览曲库和管理账号，主播放器和首页专辑仍由原有音乐源提供。扩展播放可用独立 Flutter 示例验证。[主应用使用手册](usage.md) · [独立 Audius 播放示例](../examples/audius_app/README.md)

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
| 解析曲目的播放地址 | 声明 `playback`，实现 `PlaybackCapability.resolve`，返回与请求曲目对应的 `PlayableResource`，媒体地址使用 HTTPS。 | [Audius 扩展源码](../examples/audius_extension/extension.dart) · [独立播放宿主](../examples/audius_app/README.md) |

访问公开 API 时，在 `config.dart` 中用 `NetworkPermission` 声明实际访问的 HTTPS 域名、方法和路径，然后调用 `context.request`。登录后的 API 同样需要用户授予对应规则。若服务或媒体地址有重定向，公开请求的每一跳都要匹配授权规则，带账号凭据的请求则要求直接访问已声明的 API 域名和路径。[网络权限详情](permission-model.md)

接口定义随仓库源码提供。请使用与目标宿主匹配的 SDK 和构建工具生成包。[SDK 入口](../packages/musaic_extension_sdk/lib/musaic_extension_sdk.dart) · [能力和配置](../packages/musaic_extension_api/lib/configuration.dart) · [曲库类型](../packages/musaic_extension_api/lib/catalog.dart) · [搜索和播放类型](../packages/musaic_extension_api/lib/music.dart)
