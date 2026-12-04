# 网络权限与账号 API

插件能否访问一个接口，取决于它签入包内的规则和当前实例得到的授权。调用私有 API 时，还需要与该插件绑定的有效账号会话。宿主负责授权界面、登录交互和凭据保存，插件拿到状态码与响应正文。[实际授权与调用示例](quickstart.md)

## 声明并展示规则

```dart
permissions: [
  NetworkPermission(
    origin: 'https://api.example.com',
    methods: [HttpMethod.get],
    paths: ['/v1/me', '/v1/items/**'],
  ),
],
```

`origin` 是精确的小写 HTTPS 来源，不写端口或路径。`methods` 接受 `HttpMethod.get / post / put / patch / delete / head`。规则和实际请求按路径匹配，查询串可用来翻页。`/v1/items/**` 匹配 `/v1/items/42`。若同时需要裸路径 `/v1/items`，也把它列入 `paths`。同一规则中的所有方法和所有路径一起批准。可以把下载和目录查询放在不同规则中，让用户分别选择。

宿主使用 `session.network`（这里的 `session` 指一个 `ExtensionHost`）。展示 `rules` 的原始索引、来源、方法和路径。若界面排序过，批准时仍传回原始索引。

| `ExtensionNetwork` 成员 | 用法和结果 |
| --- | --- |
| `ExtensionNetwork(rules, {transport, accountTransport})` | 为规则创建独立会话。使用 `ExtensionHost` 时它会从已验签的配置创建此对象。 |
| `rules`、`isGranted(index) → bool` | 展示声明和当前勾选状态。每个新会话的授权集合为空。 |
| `grant(index) → void` | 批准整条规则。越界索引会报 RangeError，关闭的会话不能再授权。 |
| `revoke(index) → void` | 撤销并取消依赖这条规则的在途请求。立即重授只使后续请求可用。 |
| `permits(method, url) → bool`、`requireGrant(method, url) → void` | 快速判断当前规则是否匹配。后者在拒绝时抛出 StateError。预检查成功后，实际传输仍然会检查地址、重定向和会话。 |
| `request(method, target) → Future<NetworkReply>` | 以当前会话权限发起公开请求。插件侧对应 `context.request`。 |
| `accountRequest(method, target, {required origin, required headers, body, required recheck})` | 返回 `Future<NetworkReply>`。供可信宿主的账号实现附加凭据和可选正文。常规集成调用 `account.request` 或插件的 `requestAuthenticated`，凭据留在宿主。 |
| `download(url, …)` | 在同一套授权下执行 GET，流式交给宿主。下面给出完整参数。 |
| `close() → void` | 清除授权、取消在途请求。关闭 Host 时会自动执行。 |

`validatePermission(NetworkPermission rule)` 可在宿主工具里预校验规则，非法声明会抛出 FormatException。`isPublicIpv4(InternetAddress ip)` 是内置传输的 IPv4 地址过滤函数。默认传输要求精确 DNS 主机和默认端口，拒绝域名通配符、IP 字面量以及私网地址。它使用已验证的公网 IPv4 建立连接，并按原始主机名校验 TLS。路径支持字母、数字、点、下划线、波浪线、连字符和斜杠，拒绝点段和百分号编码。公开请求最多跟随四次重定向，每一跳按实际方法与地址重新授权。带凭据的请求拒绝重定向。默认文本响应上限 256 KiB，连接超时 5 秒，文本每跳最长 10 秒，下载每跳最长 60 秒。

## 下载二进制数据

例如宿主在已授权下载地址上接收一张图片，限制为 2 MiB，用户取消时可调用 `transfer.cancel()`。

```dart
final bytes = BytesBuilder(copy: false); // dart:typed_data
final transfer = host.network.download(
  url,
  maxBytes: 2 * 1024 * 1024,
  accepts: (mime) => mime == 'image/png' || mime == 'image/jpeg',
  defaultContentType: 'image/png',
  onHeaders: (length, mime) => print('Receiving $mime, $length bytes'),
  onChunk: (chunk) async => bytes.add(chunk),
);
await transfer.done;
final image = bytes.takeBytes();
```

返回值是 record `({Future<void> done, void Function() cancel})`。`onHeaders` 的长度可以为 null。`onChunk` 返回的 Future 完成后才会继续消费。内置传输检查服务器的 MIME、实际接收大小及已知长度。`defaultContentType` 用于注入测试传输并通过 `NetworkReply.media` 交付字节时的类型。取消、撤权、非 200、空下载或超限会使 `done` 失败。

## 替换传输以进行离线测试

`NetworkTransport` 的签名是 `Future<NetworkReply> Function(String method, Uri uri, void Function() recheck)`。`AccountTransport` 在 `uri` 与 `recheck` 之间额外接收 `Map<String,String> headers` 和可空 `String? body`。替代传输运行在可信宿主。回调收到的 `recheck` 可在异步等待之后、执行实际 I/O 前检查授权与会话是否仍有效。默认传输的 DNS、TLS 和大小限制由默认实现执行。替换传输时要为自己的 I/O 保留相应约束。

`NetworkReply(status, body, {location, media, setCookies = const []})` 用于返回状态码和文本。测试重定向时提供 `location`，测试下载时提供 Uint8List 类型的 `media`，模拟服务端更新 Cookie 时通过 `setCookies` 提供响应中的 Cookie 字符串。插件端的 `NetworkResponse` 只包含 `status` 和 `body`。`host.network.accountTransport` 可读回该会话绑定的私有传输。

## 选择登录方式

以下片段分别填在 `ExtensionConfig` 的 `account:` 参数处。三种配置都需要在 `permissions` 声明实际调用的 API 规则。业务格式若设置了 `accountCapability`，还要同时在 `capabilities` 声明对应能力。

**OAuth 2.0 + PKCE** 适用于提供授权码流程的服务。宿主使用系统浏览器，App 在服务端登记自己的公开客户端 ID 与回调 URI。

```dart
account: ExtensionAccountConfig(
  apiOrigin: 'https://api.example.com',
  authorizationEndpoint: 'https://login.example.com/oauth/authorize',
  tokenEndpoint: 'https://login.example.com/oauth/token',
  clientId: 'demo-client',
  scopes: ['profile'],
),
```

授权和令牌端点要求明确的 HTTPS 路径，不带查询串或 fragment。`scopes` 默认空列表。运行时负责生成 PKCE/state、检查回调和换取令牌，使用签名的 tokenEndpoint。业务 API 仍需单独授权。符合条件的 OAuth GET/HEAD 遇到 401 时，运行时会尝试刷新并重试。

**个人访问令牌** 适用于用户已有服务端签发的 token。宿主从自己的登录界面取得后调用 `signInWithToken`。

```dart
account: TokenAccountConfig(
  apiOrigin: 'https://api.example.com',
  header: 'X-Api-Key',
  scheme: '',
),
```

默认 `header` 为 `Authorization`，默认 `scheme` 为 `Bearer`。允许的头名还有 `X-Api-Key` 和 `X-Auth-Token`。空 scheme 表示直接发送 token。非空时发送「scheme + 空格 + token」。令牌不属于签名配置的字段。

**Cookie 登录** 适用于已有网页登录的服务。宿主为插件提供独立浏览器上下文。

```dart
account: CookieAccountConfig(
  apiOrigin: 'https://api.example.com',
  loginOrigin: 'https://login.example.com',
  loginPath: '/login',
  sessionPath: '/v1/me',
  cookieNames: ['session_id'],
),
```

`loginOrigin` 默认等于 `apiOrigin`。两个路径都必须是具体路径。`cookieNames` 需要 1–12 个不重复的名称。示例要求权限包含对 `https://api.example.com/v1/me` 的 GET，且用户在登录前批准这条规则。宿主回调 `CookieLogin(sourceId, config) → Future<List<String>?>` 打开登录页，返回对 API 有效的候选 Cookie 字符串。取消时返回 null。运行时筛选已声明的 Cookie，并用它们请求会话检查地址，收到 2xx 且仍有可用 Cookie 才保存会话。

## 把账号接入一个实例

下面的函数可用于三种配置。调用方提供平台安全存储、浏览器适配与实际回调 URI，随后用返回的 host 加载该 artifact。Cookie 登录还需传 `cookieLogin`。这几个依赖属于宿主 App。

```dart
Future<ExtensionHost<C>> openAccountHost<C extends Enum>(
  ExtensionArtifact<C> artifact,
  ExtensionSessionStore secrets,
  OpenAuthorization openBrowser,
  Uri redirectUri, {
  CookieLogin? cookieLogin,
}) async {
  final config = artifact.config.account;
  final account = config == null
      ? null
      : await ExtensionAccount.open(
          artifact.config.id, config, secrets, openBrowser,
          redirectUri: redirectUri, cookieLogin: cookieLogin,
        );
  return ExtensionHost(artifact, account: account,
      logger: (id, message) => print('[$id] $message'));
}
```

| 成员 | 使用方法 |
| --- | --- |
| `ExtensionSessionStore.read(key)`、`.write(key, value)` | 分别返回 `Future<String?>`、`Future<void>`。宿主适配 Keychain、Keystore 等安全存储。读不到返回 null，写入 null 表示删除。对同一插件会话复用存储对象，可共享轮换与退出状态。 |
| `OpenAuthorization(authorization, redirect) → Future<Uri>` | 打开第一个 URI，等待平台回调并返回实际 URI。`redirectUri` 用于发起及校验 OAuth。其他登录方式仍须满足 open 的必填参数。 |
| `ExtensionAccount.open(id, config, store, browser, {required redirectUri, transport, cookieLogin})` | 异步恢复或创建账号，返回 `ExtensionAccount`。请使用产物自带的同一个配置对象。可传 `AccountTransport` 给 OAuth 令牌交换，若还要模拟业务 API，需在创建 Host 时也传 `accountTransport`。 |
| `signIn({network})`、`signInWithToken(token)` | 均返回 `Future<void>`。OAuth 调用 `account.signIn()`。Cookie 调用 `account.signIn(network: host.network)`。个人令牌调用第二个方法。 |
| `request(network, method, target) → Future<NetworkReply>` | 使用当前账号请求精确 API 来源，同时校验已授予的网络规则。宿主可以用它读取服务端的用户资料。 |
| `sourceId`、`config`、`signedIn` | 绑定的插件 ID、账号配置与当前登录状态。 |
| `revision`、`userId`、`storageKey` | 当前账号会话的修订号、已确认的用户 ID（可空）、与已签名账号配置相关的存储标识。 |
| `bindUser(id, revision) → Future<void>` | 宿主确认服务端用户身份后，绑定非空的稳定 ID，使 `accountStorage` 指向正确用户。传入发起身份查询前的修订号，已切换的会话会拒绝迟到的结果。 |
| `signOut() → Future<void>`、`close() → void` | 前者清除持久化登录。后者释放当前句柄。关闭 `ExtensionHost` 会调用 close，之后重新打开可恢复仍有效的登录。 |

例如登录后，先保存修订号，再请求已获授权的个人资料端点。以下假设该服务成功时返回 `{"id":"u17"}`。

```dart
final account = host.account!;
final revision = account.revision;
final me = await account.request(host.network, 'GET', 'https://api.example.com/v1/me');
if (me.status != 200) throw StateError('Profile HTTP ${me.status}');
final id = (jsonDecode(me.body) as Map)['id'] as String;
await account.bindUser(id, revision);
```

`bindUser` 管理的是身份。宿主还要像[存储接入示例](host-api.md)那样提供 `openStorage`，插件才能读写账号数据。
