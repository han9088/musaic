# 插件作者 API

插件作者从 `package:extrt_sdk/extrt_sdk.dart` 导入 API。最小交付源码包含相邻的 `config.dart` 和 `extension.dart`。前者描述要安装的插件，后者提供宿主可以执行的入口类。需要自定义业务类型时，改用目标 App 发布的 SDK 入口。[两个文件的完整示例](quickstart.md)

## 声明插件

在 `config.dart` 中只导入一个 SDK，并声明一个名为 `config` 的顶层常量。构建器静态读取字符串、整数、枚举成员、构造函数的具名参数和列表字面量。把配置直接写在此处，列表使用 `[...]`。变量引用、环境读取、函数计算和插值不能作为配置值。

| `ExtensionConfig<C extends Enum>` 参数 | 类型及默认值 | 填写方法与用途 |
| --- | --- | --- |
| `id` | 必填 `String` | 稳定安装身份，匹配 `^[a-z][a-z0-9_]{0,63}$`。升级沿用此值。换 ID 会使用另一安装项和插件存储空间。 |
| `name`、`author` | 各为必填 `String` | 展示名称和作者，去掉首尾空白后须有内容。 |
| `version` | 必填 `String` | 三段数字，例如 `1.2.0`。安装时按 ID 替换，若 App 要阻止降级，需要在自己的安装流程中比较版本。 |
| `entrypoint` | 必填 `String` | `extension.dart` 中唯一同名的入口类，匹配 `^[A-Z][A-Za-z0-9_]*$`。构建器用零参数构造函数创建它。 |
| `apiVersion` | `int`，默认 `1` | 当前接受 1。与插件的发布版本、XVC 字节码版本分别校验。 |
| `icon` | `String?`，默认 `null` | 配置旁的 PNG 文件名，例如 `hello.png`。文件名用字母、数字、下划线、连字符和点，起始字符不能是点，扩展名为小写 `.png`。选择普通文件，最多 48 KiB，尺寸 1–512 px × 1–512 px。图标随元数据签名。 |
| `capabilities` | `List<C>`，默认空列表 | 使用业务 SDK 定义的能力枚举，每项只能声明一次。默认格式没有业务枚举，直接省略。业务构建器将声明与实际实现匹配。 |
| `permissions` | `List<NetworkPermission>`，默认空列表 | 每条声明给出 `origin`、`methods` 和 `paths`。运行时批准整条规则。用户需要独立决定的两种用途应分两条填写。 |
| `account` | `ExtensionAccountConfig?`，默认 `null` | 选择 OAuth、个人令牌或 Cookie 配置，写入公开端点、域名等信息。实际凭据在用户登录时由宿主管理。[三种配置示例](network-and-accounts.md) |

## 导出宿主可以调用的方法

实现 `Extension.initialize(ExtensionContext context) → Future<void>` 和 `Extension.dispose() → Future<void>`。宿主成功完成 `load` 时，初始化已经完成。需要上下文的插件把它保存在实例字段。清理时释放插件自己的状态，涉及宿主回调的写入应在正常调用期间就完成。超时或带在途任务的卸载可能会直接终止实例。

默认构建器从入口类中直接声明的公开实例方法生成调用分发。普通方法允许零参数，或一个必填位置参数 `String`。同步值和 `Future` 均可返回，结果要能编码为 JSON，例如字符串、数值、布尔值、`null`、列表或字符串键的 Map。私有方法、静态方法、getter、setter 及生命周期方法不作为普通方法导出。插件源码可导入公开 SDK、`dart:convert`、`dart:math`，业务构建器也可以提供经审阅的额外库。

例如，在入口类中加入以下方法，再由宿主传入字符串。若要接收多个业务字段，普通插件可以约定一个 JSON 字符串参数。已有专用 SDK 的 App 可以直接生成带类型的分发。

```dart
// extension.dart 顶部引入 dart:convert，以下方法放在入口类中。
Map<String, Object?> summarize(String input) {
  final data = jsonDecode(input) as Map;
  final title = data['title'] as String;
  return {'title': title, 'length': title.length};
}
```

```dart
final result = await plugin.invoke('summarize', jsonEncode({'title': 'Hello'}));
// result 为 {'title': 'Hello', 'length': 5}
```

## 通过 ExtensionContext 调用宿主

| 成员 | 输入与返回 | 典型用法 |
| --- | --- | --- |
| `getPlatformInfo()` | `Future<String>` | 获取宿主的操作系统标识，如 `android`、`ios`、`macos`。 |
| `log(message)` | `String → Future<void>` | 把消息交给宿主的 `logger(id, message)`。插件身份由宿主附加。 |
| `request(method, url)` | 两个 `String → Future<NetworkResponse>` | 访问公开 HTTPS 接口。实际调用传大写方法如 `'GET'` 和完整 URL。 |
| `isSignedIn()` | `Future<bool>` | 查看当前宿主账号会话是否已登录。宿主未提供账号时返回 `false`。登录 UI 由宿主打开。 |
| `requestAuthenticated(method, url)` | 两个 `String → Future<NetworkResponse>` | 请求签名配置的账号 API 来源。宿主校验网络授权并附加凭据。 |
| `storage` | `ExtensionStorage` | 使用插件共享空间，例如界面偏好、公开索引。 |
| `accountStorage` | `ExtensionStorage` | 使用当前账号空间，例如私人列表。未登录时使用访客空间。已登录且身份尚未绑定时会拒绝访问。 |

`NetworkResponse(status, body)` 的 `status` 是 HTTP 状态码，`body` 是文本。处理业务响应时先判断状态，再按服务端格式解析正文。下面的方法在服务返回 200 时交付正文。

```dart
Future<String> getTitle() async {
  final reply = await context.request('GET', 'https://example.com/hello');
  if (reply.status != 200) throw StateError('HTTP ${reply.status}');
  return reply.body;
}
```

公开请求和带账号的请求都只接受方法与 URL。配置中声明 `POST` 等方法并不会额外提供自定义请求头或请求体参数。未授权、目标不匹配、会话关闭或传输失败时，等待该调用的 Future 会失败。正常返回的 HTTP 错误状态由调用方处理。

## 保存和读取 JSON

`ExtensionStorage` 的四个方法在插件空间和账号空间都可用。宿主需要为会话配置 `openStorage`。缺少这个回调时，调用会报告 `Local storage unavailable in this host`。

| 方法 | 行为与结果 |
| --- | --- |
| `write(String key, Object? value) → Future<void>` | 完整替换这个键的 JSON 值，支持保存 JSON null。 |
| `read(String key) → Future<Object?>` | 读取并解码 JSON。键缺失时返回 null。用 `keys()` 可区分键缺失与已保存的 null。 |
| `remove(String key) → Future<void>` | 删除一个键。内置文件存储允许重复删除。 |
| `keys() → Future<List<String>>` | 列出当前空间的键。内置文件存储返回排序后的列表。 |

```dart
// 放在入口类中，context 来自 initialize。
Future<String> remember(String title) async {
  await context.storage.write('recent', {'title': title});
  final saved = await context.storage.read('recent') as Map;
  return saved['title'] as String;
}
```

内置文件存储的键长为 1–120 个 UTF-8 字节。单次存储桥调用的 JSON 请求和响应各最多 512 Ki 个 UTF-16 码元。大集合可按条目或页面分键。更新同 ID 插件、重新加载实例后，相同宿主数据目录中的键仍可读取。连续写多个键属于多个操作。需要一起替换的数据可以写入同一个值。[宿主的存储接入](host-api.md)
