# Dart 声明与静态提取

扩展目录包含 config.dart 和 extension.dart。配置文件从公开 SDK 导入类型，声明一个顶层 const config。构建器使用 Dart Analyzer 解析 AST，按允许的节点逐项提取。它无需加载扩展类、执行初始化器或访问网络。

```dart
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

const config = ExtensionConfig(
  id: 'catalog_music',
  name: 'Catalog Music',
  version: '1.0.0',
  author: 'Musaic Lab',
  entrypoint: 'CatalogExtension',
  capabilities: [MusicCapability.search],
  permissions: [
    NetworkPermission(
      origin: 'https://example.com',
      methods: [HttpMethod.get],
      paths: ['/'],
    ),
  ],
);
```

要显示音乐源 Logo，将 PNG 图片放在 `config.dart` 同一目录，在 `ExtensionConfig` 中加上 `icon: 'icon.png'`。文件名可包含英文字母、数字、下划线、连字符和点，使用小写 `.png` 后缀。宽高各不超过 512 像素，文件最大 48 KiB。构建器将图片签入包内，Musaic 的音乐源列表和实验室已安装列表可离线显示。省略该字段时显示默认拼图图标。

标识以小写字母开头，允许小写字母、数字、下划线，最长 64 字符。版本使用三个数字段。配置接受字符串、整数字面量、枚举选择、列表和白名单中的构造调用。运行时计算、字符串插值、函数调用、额外声明、未知或重复字段以及间接常量在此语法子集中都会失败。元数据中的 runtime 格式和兼容版本由实际编译后端填写；apiVersion 默认为 1。

extension.dart 使用 SDK 实现 MusicSourceExtension，并按声明实现搜索、曲库查询、身份或播放接口。曲库能力和账号配置用法见[第三方音乐源的曲库和账号](catalog-and-accounts.md)。构建器限制为单个作者源码文件，允许公开 SDK、dart:convert 与 dart:math 导入。Audius 的构建配置还提供 audius_extension_support，它从指定的 SDK 文件集编译只读曲目接口，并通过 Host API 传输。SDK 自身的源文件来自本地已解析的软件包。入口类使用无参构造。实验探针可以导出无参数或单一必需 String 参数的公开方法；搜索、分页、曲库、当前用户和播放资源解析通过类型化能力方法导出，生命周期名称保留。编译器会拒绝入口缺失、搜索声明与实现不同步以及无法映射的参数。

开发者可调用 README 中的 analyze，在生成任何安装包前验证静态声明与实际字节码编译。包检查工具 inspect 只依赖签名公钥来显示声明；私钥只在受信任构建环境使用。
