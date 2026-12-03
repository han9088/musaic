# 第三方音乐源的曲库和账号

## 在 Musaic 里使用

1. 在设置 Sheet 的「实验室」开启「音乐源拓展」，选择签名的 `.musaic` 文件。可以直接试用[公开 Deezer 曲库包](../examples/deezer_catalog/deezer.musaic)。
2. 点已安装列表中的扩展名称。详情页只列出该扩展实现的查询类型和声明的网络访问。核对域名、方法和路径，再打开所需的开关。网络授权仅在本次详情页有效。
3. 对支持账号的音源，点「登录此音源」，按音乐源的登录方式，在系统浏览器中完成 OAuth 授权、在独立 WebView 中登录网站，或输入该服务签发的个人令牌。回到详情页后，点账号行可读取用户资料。下次打开详情时，登录状态可以恢复，读取私有资料仍需要网络授权。「退出此音源」会删除该扩展的本地会话。
4. 选择「专辑」「艺人」「歌单」「曲目」或「封面」，输入关键词后点放大镜。空关键词由扩展解释，例如显示热门列表或整座私人曲库。点艺人可查专辑，点专辑或歌单可查曲目；相应能力由音源声明。「下一页」使用上页返回的游标。封面查询返回资源标识和 HTTPS 图片地址。
5. 可以返回「音乐源」手动选择已安装的扩展。实验室查询和账号操作均独立于这个选择，也独立于主播放器。

## 扩展作者接入曲库

在 `config.dart` 中声明实际实现的能力，在入口类实现对应接口。未声明的查询在调用扩展之前即被拒绝。每个方法返回 `Future<Page<T>>`。

| 能力 | 作者实现的方法 | 返回项 |
| --- | --- | --- |
| `albums` | `AlbumsCapability.queryAlbums` | `Album` |
| `artists` | `ArtistsCapability.queryArtists` | `Artist` |
| `playlists` | `PlaylistsCapability.queryPlaylists` | `Playlist` |
| `tracks` | `TracksCapability.queryTracks` | `Track` |
| `artwork` | `ArtworkCapability.queryArtwork` | `ArtworkReference` |

每个方法接收一个 `CatalogQuery`。可以用 `item` 精确查 ID，或用 `parent` 表示所属资源，例如把歌单的引用传给 `queryTracks`。列表可以包含 `text`、`limit`（1 到 50）和 `cursor`。精确查询最多返回一项，查无结果返回空页。宿主核对来源、类型和精确 ID。扩展将平台 DTO 映射到领域模型，曲目可以没有专辑；可在实体的 `extra` 保存来源特有字段。

例如宿主可以通过同一接口读取不同扩展的歌单内容：

```dart
final playlists = await instance.queryPlaylists(const CatalogQuery(limit: 10));
if (playlists.items.isNotEmpty) {
  final ref = playlists.items.first.ref;
  final page = await instance.queryTracks(CatalogQuery(parent: ref, limit: 20));
  if (page.nextCursor != null) {
    await instance.queryTracks(CatalogQuery(parent: ref, limit: 20, cursor: page.nextCursor));
  }
}
```

游标由扩展生成，用于继续同一个查询。最后一页返回空游标（`null`）。封面可按所属实体查询，封面本身使用 `artwork` 类型和扩展自己的资源 ID。返回图片引用不会自动下载图片。[Deezer 的公开 API 映射](../examples/deezer_catalog/extension.dart) 和 [Record Shelf 的私有 API 映射](../examples/record_shelf/extension.dart) 使用同一套接口。

## 为自己的服务接入登录

浏览器登录支持 OAuth 2.0 授权码流程、PKCE S256、Bearer 访问令牌，以及服务端可选的 refresh token。每个扩展独立注册公开客户端，使用固定回调 `com.deskbtm.musaic.extension://oauth/callback`。需要保管客户端密钥或使用私有登录协议的平台，可以在自己的服务端适配为上述流程。应用账号、内置 Audius、Apple Music 和其他扩展的会话各自独立。[原生应用授权规范](https://www.rfc-editor.org/rfc/rfc8252) · [PKCE](https://www.rfc-editor.org/rfc/rfc7636)

### 网页登录如何回到 App

用户点「登录此音源」后会看到服务商的 HTTPS 授权页。iOS 使用系统的 `ASWebAuthenticationSession`，Android 使用浏览器的 Auth Tab，浏览器不支持时回退到 Custom Tab。服务商的网页可以自行处理密码、短信、二次验证或扫码；完成后需要回调授权码。Musaic 校验回调并换取令牌，插件随后可用同一身份读取用户资料、私有歌单和曲目。[原生应用的浏览器授权流程](https://www.rfc-editor.org/rfc/rfc8252#section-4.1)

OAuth 服务使用系统浏览器管理网页会话。依赖网站会话 Cookie 的服务使用下面的 Cookie 登录模式。两种模式都通过同一个 SDK 方法请求用户资料和私有资源。

在签名配置中同时声明 `MusicCapability.authentication`、`account` 和业务接口的网络权限。以下示例的域名、客户端 ID、端点与 scope 应替换成自己服务的配置：

```dart
account: ExtensionAccountConfig(
  apiOrigin: 'https://music.example.org',
  authorizationEndpoint: 'https://accounts.example.org/authorize',
  tokenEndpoint: 'https://accounts.example.org/token',
  clientId: 'my-public-client',
  scopes: ['library.read'],
),
permissions: [
  NetworkPermission(
    origin: 'https://music.example.org',
    methods: [HttpMethod.get],
    paths: ['/v1/me', '/v1/catalog/**'],
  ),
],
```

在入口类实现 `AccountCapability`。用户点击登录时，宿主打开浏览器，验证回调地址和 state，并以 PKCE verifier 换取令牌。令牌保存在宿主的系统安全存储中。扩展可以查看登录状态、请求已授权的业务接口，以及把平台资料转换为 `ExtensionUser`：

```dart
@override
Future<ExtensionUser> currentUser() async {
  final reply = await context.requestAuthenticated('GET', 'https://music.example.org/v1/me');
  if (reply.status != 200) throw StateError('Cannot read profile');
  final data = jsonDecode(reply.body) as Map;
  return ExtensionUser(data['id'] as String, data['name'] as String);
}
```

这里的 `context` 是扩展在 `initialize` 中保存的 `ExtensionContext`。公开资源用 `context.request`；需要身份的接口用 `requestAuthenticated`；`isSignedIn()` 用于区分匿名和登录状态。宿主仅向配置的 `apiOrigin` 注入凭据，并对具体路径和方法检查本次网络授权。带凭据的请求拒绝 HTTP 重定向。令牌临近过期时宿主可刷新；GET/HEAD 收到 401 最多重试一次。退出会清除本地凭据。服务器侧永久撤销授权可在该音乐服务的账号设置中完成。

会话按扩展 ID、授权端点、令牌端点、客户端、API 域名和 scope 隔离。更新扩展时，授权配置有变化会使用新的会话。关闭详情会释放扩展运行时、网络授权和在途调用，再次打开可以恢复登录。匿名扩展无需实现账号接口。

### 使用个人访问令牌的服务

如果服务提供个人令牌，可以声明另一种账号配置，与 OAuth 音源使用同样的 `AccountCapability.currentUser` 和 `context.requestAuthenticated`：

```dart
account: TokenAccountConfig(
  apiOrigin: 'https://music.example.org',
  header: 'X-Api-Key',
  scheme: '',
),
```

用户在扩展账号页输入服务签发的令牌，宿主使用安全存储保存。默认发送 `Authorization: Bearer <token>`；也可以指定 `Authorization`、`X-Api-Key` 或 `X-Auth-Token`，并设置服务要求的前缀。401 会清除失效的个人令牌，用户可重新输入。此模式无需浏览器回调，令牌值不进入扩展配置或字节码。

### 只使用网站 Cookie 的服务

1. 在实验室点音源名称，核对网页登录域名、业务 API 域名和 Cookie 名称，打开覆盖登录状态接口的网络权限。
2. 点「登录此音源」。宿主为这次登录打开全新的 WebView。请在服务商自己的网页上完成登录，再点窗口的「完成」或「确定」。点「取消」会丢弃这次登录。
3. Musaic 用声明的业务域名访问登录状态接口。验证成功后，资料和私有歌单查询会自动使用这一音源的会话。在详情页退出只清除该音源在 Musaic 中的会话。要让服务商撤销其他设备的登录，需要使用该服务的账号设置。

在签名配置中声明 `MusicCapability.authentication`、用于目录的能力和下列字段。入口实现 `AccountCapability.currentUser`，使用同一 `context.requestAuthenticated` 请求用户资料和歌单。

```dart
account: CookieAccountConfig(
  apiOrigin: 'https://api.records.example.org',
  loginOrigin: 'https://accounts.records.example.org',
  loginPath: '/web/login',
  sessionPath: '/web/session/me',
  cookieNames: ['shelf_session'],
),
permissions: [
  NetworkPermission(
    origin: 'https://api.records.example.org',
    methods: [HttpMethod.get],
    paths: ['/web/session/**'],
  ),
],
```

用户登录时，WebView 打开 `loginOrigin + loginPath`。点「完成」后，宿主按 `apiOrigin + sessionPath` 检查可用 Cookie，再向该地址发起 GET。示例中两端分别为 `https://accounts.records.example.org/web/login` 和 `https://api.records.example.org/web/session/me`。检查接口应在已登录时返回 2xx，未登录时返回 401。重定向不会通过验证。省略 `loginOrigin` 表示登录页也在 `apiOrigin`，也需要按当前格式签名。上一版实验性 Cookie 包请重新构建、安装并登录。

服务端有两种建立跨域会话的方式。

| 服务端行为 | 用户点「完成」后的结果 |
| --- | --- |
| 登录页设置 `shelf_session`，含 `Domain=records.example.org; Path=/web/session; Secure; HttpOnly` | 该 Cookie 对 API 子域有效，可用于检查身份和读取这一路径下的歌单。 |
| 登录页只设置自己的 host-only Cookie（未指定 `Domain`） | 该 Cookie 只属于登录主机。用户无法通过 API 验证，扩展仍显示待登录。 |
| 登录成功后，由服务端用一次性交接码跳转到已声明的 API 域，API 验证后在自己的响应中设置 Cookie | 即使两个站点没有共同的可注册父域，也可以用 API 自己签发的 Cookie。用户应在跳转完成后点「完成」。 |

登录 WebView 允许在签名声明的两个精确 HTTPS 来源之间导航。扩展发起带身份的业务请求时，目的地必须是 `apiOrigin`，且仍需匹配用户授权的方法与路径。站点若还需要导航到第三个身份提供商，可使用 OAuth 系统浏览器流程。更换登录域名或 API 域名，需要用户重新登录。[HTTP Cookie 域名和路径规则](https://httpwg.org/specs/rfc6265.html#section-4.1.2.3)

`cookieNames` 只列服务商用于维持会话的 Cookie。宿主支持 HttpOnly、路径、过期和服务端 Set-Cookie 轮换。持久 Cookie 写入系统安全存储，会话 Cookie 仅保留到 App 进程结束。每次重开详情仍需授权本次网络访问。401 会使该音源的本地登录失效。扩展读取的是业务响应正文和状态码，SDK 不提供 Cookie、响应头或网页登录脚本接口。

同一域名、同一 Cookie 名或同一显示名称都可以被多个插件使用。会话以扩展 ID 和签名账号配置隔离。在同一插件系列中保留 ID 可以更新安装；需要并存的两个插件应使用各自的 ID。例如，显示名可填 **Apple Music**，扩展 ID 填 `apple_music_alt`；另一包可用 **Audius** 和 `audius_alt`。这两项都出现在「扩展音乐源」分组下。它们可以与同名内置音源并存，插件的登录、选中和退出均独立于内置账号和播放器。

Apple 平台每次使用新的非持久 WebKit 数据存储。Android 需要系统 WebView 支持 `MULTI_PROFILE` 与 `GET_COOKIE_INFO`，使用新建的独立 profile，关闭后删除。旧版 Android WebView 可更新后重试。[Apple WebKit 数据存储](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/nonpersistent%28%29) · [Android WebView Profile](https://developer.android.com/reference/androidx/webkit/WebViewCompat#setProfile(android.webkit.WebView,java.lang.String))

## 运行非 Audius 验收

在仓库的 `dev/extension_lab` 目录执行：

```sh
dart pub get
dart test test/record_shelf_test.dart --reporter expanded
dart run bin/probe_catalog.dart
```

第一条测试启动随附的 Python 3 单用户音乐服务，编译并签名 Record Shelf，启动字节码解释器，提交真实 HTTP 登录表单，验证授权码、刷新令牌、用户资料、私有曲库、封面、分页、重开会话和退出。测试把签名配置里的示例域名定向到本机临时端口。第二个命令使用已签名的 Deezer 包查询公网的艺人、专辑、歌单、曲目和封面。网络必须使用系统代理时，可运行 `dart run bin/probe_catalog.dart --system-proxy`；此选项仅用于该公开 API 的命令行验收。

在仓库根目录，用已启动的 iOS 模拟器验证主应用实验室、原生钥匙串和登录后的查询：

```sh
python3 dev/extension_lab/tool/test_catalog_simulator.py <模拟器ID>
```

默认由驱动提交测试服务的登录表单。加上 `--system-browser` 后会打开系统授权窗口，按终端显示的一次性测试密码登录。驱动结束后会停止临时服务。

要验收纯 Cookie 模式，运行以下命令，使用终端显示的临时密码登录网页，再点原生窗口的完成按钮：

```sh
python3 dev/extension_lab/tool/test_catalog_simulator.py <模拟器ID> --cookie-webview
```

要自动验收，在本机安装 Maestro 后运行以下命令。驱动使用指定模拟器的机型和系统版本创建临时模拟器，将本轮证书装入其中。WebView 和私有 API 请求使用示例包签名的两个 HTTPS 主机，流量经本机隧道进入 Record Shelf。测试启动后才将一次性密码和测试配置投递到应用的临时目录，读取后立即删除。测试退出时清理临时模拟器、证书和曲库服务。

```sh
python3 dev/extension_lab/tool/test_catalog_simulator.py <模拟器ID> --cookie-webview --automate
```

自动场景依次验证共享 Cookie、仅登录主机可用的 Cookie、跳转后由 API 签发的 Cookie。第一种场景还设置同名登录专用 Cookie，检查 API 只能收到有效会话，并验证资料、私有歌单、重开详情、插件隔离和退出。第二种场景要求宿主停在待登录状态，且不向私有接口发请求。

扩展运行时的回归可以在 `dev/extension_lab` 运行 `dart test test/cookie_account_test.dart`。其中两个音源使用同一个域名、路径和 Cookie 名，分别登录不同会话。测试还覆盖一次登录取消、会话过期、服务端轮换和退出时仍有请求在途的情况。

该模式安装[Record Shelf Web 签名包](../examples/record_shelf_cookie/record_shelf_cookie.musaic)，连接本机临时服务的 Cookie 专用接口。登录主机为 `accounts.records.example.org`，API 主机为 `api.records.example.org`。服务向实际 WebView 设置 HttpOnly Cookie。用户资料和歌单接口只接受该 Cookie。示例包的域名为文档占位域名；在自己的服务上使用时，请按下节替换域名、编译和签名，打包目录选 `examples/record_shelf_cookie`。

## 将 Record Shelf 接到自己的域名

[Record Shelf 示例](../examples/record_shelf) 包含可运行的单用户服务、曲库数据、扩展源码和验收用签名包。随附的包使用文档域名 `records.example.org`；正式 App 中要连接自己的服务，需要使用实际域名重新打包。

1. 设置环境变量 `RECORD_SHELF_PASSWORD`，运行 `python3 examples/record_shelf/server.py --port 8976`。服务默认监听本机；使用 `--library 文件路径` 指定自己的曲库 JSON。通过你管理的 HTTPS 反向代理对外提供服务。参考服务的令牌和授权码保存在内存中，服务重启后需要重新登录。
2. 在 `config.dart`、`extension.dart` 和曲库 JSON 里，把 `records.example.org` 替换成你的公开 HTTPS 域名。主应用沿用扩展网络规则，设备上的 localhost 地址仅用于隔离的测试。
3. 用目标宿主信任的构建器签名。命令与公钥设置见[使用手册](usage.md)。以下命令从 `dev/extension_lab` 执行：

```sh
dart run bin/extension.dart analyze examples/record_shelf
dart run bin/extension.dart build examples/record_shelf .lab/record_shelf.musaic .lab/builder.key
dart run bin/extension.dart inspect .lab/record_shelf.musaic .lab/trust.pub
```

4. 在实验室安装新包，允许 `GET /v1/**`，点登录，在浏览器中授权。可用内置数据查询艺人 The Larks、专辑 Dawn Sessions 和私有歌单 My evening shelf。歌单中 Home Recording 是一首没有所属专辑的曲目。

使用双域 Cookie 示例时，用自己的父域启动服务，例如 `python3 examples/record_shelf/server.py --port 8976 --cookie-domain music.example.org`。将 `accounts.music.example.org` 和 `api.music.example.org` 的 HTTPS 请求转给该服务，保留原始 Host。更新 `examples/record_shelf_cookie/config.dart` 的两个来源和网络权限，再更新同目录下 `extension.dart` 的 API 地址。运行以下命令，安装新包并授权 `GET /web/session/**` 后，即可在网页登录并读取自己的歌单。

```sh
dart run bin/extension.dart build examples/record_shelf_cookie .lab/record_shelf_cookie.musaic .lab/builder.key
dart run bin/extension.dart inspect .lab/record_shelf_cookie.musaic .lab/trust.pub
```
