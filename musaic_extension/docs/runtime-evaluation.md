# 动态音乐源 Runtime 调研

核对日期为 2026-12-02。本文记录编译器、解释器和分发规则的研究结论。逐端 Release 的实际结果单列在 [平台验证报告](platform-compatibility.md)。

## 版本和源码依据

| 发布包 | 声明的兼容范围 | 本次审阅的官方归档 SHA-256 |
| --- | --- | --- |
| dart_eval 1.0.1 | Dart ≥3.8 且 <4，analyzer ≥13.3 且 <15。实际 SDK 下限还取决于解析出的依赖 | `b051a04077d90cfb108d92f86a1d0eb209954ae4d38f240d604868c5c31a7f33` |
| flutter_eval 1.0.1 | Dart ≥3.11 且 <4，Flutter ≥3.47，dart_eval ^1.0.1，vector_math ^2.4.3；另依赖 http、path_provider | `bbe735f76a5e18b190ad1cfa8da685f4c5b2ba45182efa09e4694ff7142935ee` |

版本和摘要来自 Pub 的发布清单，并在下载后重新计算。两个包在本机 Pub 镜像缓存中的 `lib/**/*.dart` 和 `pubspec.yaml` 与这些归档逐文件相同。主仓库的 Flutter pin 为 3.50.1。发布方在 1.0 切换了字节码与桥接 ABI，0.8 系列教程中的参数类型和调用示例需要对照实际版本。[dart_eval 发布清单][dart-pub]、[flutter_eval 发布清单][flutter-pub]、[dart_eval 发布源码][dart-src]、[flutter_eval 发布源码][flutter-src]

## 从 Dart 到可执行产物

1. **选择入口和依赖。** `lib/src/eval/compiler/compiler.dart` 的 `Compiler` 接受源码和桥声明，按 `entrypoints` 与 `entrypointFunctions` 选择保留的导出。默认入口匹配 `/main.dart`。`compiler/util/source_loader.dart` 根据导入、导出、条件导入和 part 选择源码；编译器随后经分析、裁剪、类型化寄存器指令生成返回 `Program`。宿主只需分发已经编译的产物。第三方纯 Dart 依赖仍须提供可编译源码或双方相容的桥定义。Flutter 或原生绑定依赖不能直接作为普通音乐源依赖开放。[dart_eval 发布源码][dart-src]
2. **识别实际格式。** `compiler/program.dart` 的 `Program.write()` 写入三个 ASCII 字节 `XVC`、大端两字节格式版本、带长度的元数据区以及类型化字节码。1.0.1 的 `Runtime.versionCode` 为 **107**。`Program.read` 检查魔数、截断、版本及部分内部引用。通用扩展包应将格式标识、格式版本、Extension API 版本、入口和完整性摘要分别保存。用 EVC 泛指产品的历史字节码容易造成误判。更换版本时需要重新编译并重跑兼容测试。[dart_eval 发布源码中的 Program 和 Runtime][dart-src]
3. **解码与调用。** `Runtime(ByteBuffer)` 接受序列化产物。`Runtime.initialize()` 解码并配置桥，`executeLib(library, name, arguments: {...})` 按声明的参数名绑定值并执行导出。实例可由解释环境中的入口创建并持有。对外传输的请求、返回值和错误应由 Adapter 缩小到明确允许的值域；宿主对象和 VM 对象留在对应一侧。[dart_eval 发布源码中的 Runtime、TypedExportAdapter、TypedInterop][dart-src]
4. **Future 与资源。** `shared/stdlib/core/future.dart` 提供 Future 封装，`typed_interop` 处理宿主调用；SDK 作者可以使用 async/await。宿主需要分别验证异步返回、异步错误、并发、关闭期间的在途响应。Runtime 的 `maxCallDepth` 约束嵌套调用深度。该字段没有提供循环执行预算或实例堆上限。仅对 Future 设置 timeout 只会结束等待。若以宿主拥有的 isolate 为单位终止执行，其他同实例任务也会受影响，宿主开启的 I/O 仍须单独释放。各实例共用应用进程，严格的内存上限尚待独立解决。[dart_eval 发布源码][dart-src]、[Dart Isolate.kill 文档](https://api.dart.dev/dart-isolate/Isolate/kill.html)
5. **第三方工具链。** dart_eval 的发布清单没有 Flutter SDK 依赖，可以在 Dart CLI 端编译纯逻辑。flutter_eval 的编译期 Flutter 桥需要 Flutter SDK。音乐源 SDK 和构建工具可以只使用 Dart，宿主构建仍需要 Flutter；若未来公开新的原生桥或调整桥 ABI，则需要先发布认识该 ABI 的宿主。将既有 SDK 支持的另一份音乐源重新编译，不需要为其 DTO 注册 Flutter 类型。[dart_eval 发布清单][dart-pub]、[flutter_eval 发布清单][flutter-pub]

## 首选 Adapter 与授权边界

flutter_eval 的 `lib/flutter_eval.dart` 为 Compiler 和 Runtime 注册一组 Flutter 绑定，`lib/src/flutter_eval.dart` 还提供加载远程字节码、配置权限和全局替换的 Widget。发布包的 Flutter 示例包含 Android、iOS 和 macOS 外壳。三个平台要解决的共同问题是，在已 AOT 编译的 Flutter 进程内解释数据文件；差异在于文件容器、网络权限、代码签名和实际目标设备。音乐源只处理数据，选择同一技术栈的底层 dart_eval 执行器，单独注入平台信息、日志和网络能力。默认开放 Flutter 绑定会额外引入 UI、资源、平台通道等接口，未给音乐源带来必要能力。[flutter_eval 发布源码][flutter-src]、[Flutter 构建模式](https://docs.flutter.dev/testing/build-modes)

dart_eval 的 `Compiler` 和 `Runtime` 默认注册 core、async、collection、convert、developer、io、isolate、math 和 typed_data。运行时初始权限表为空。标准库桥使用 `assertPermission` 检查部分敏感操作。内置网络授权匹配字符串，没有独立的 HTTP Method 和用户授权状态，无法直接表达本项目的 REST 白名单。建议将允许的源码依赖、产物来源、每次 Host 请求授权分别检查。[dart_eval 发布源码中的 runtime/runtime.dart、runtime/security/permissions/network.dart、shared/stdlib/io.dart][dart-src]

可信构建流程须将获准的源码和权限元数据绑定到实际字节码。自带摘要只能发现意外损坏，第三方可同步替换内容与摘要；可信签名或由宿主从可信渠道预置的完整包摘要可以将测试限定为已知产物。编译期拒绝不允许的导入只约束经过该编译器生成的软件。在独立验证任意外来字节码前，应维持受信任产物准入。每次请求仍按实例的安装身份、当前授权、方法、规范化地址和重定向目标核验，并把 DNS 结果约束到实际连接。撤销或卸载还需使在途响应与旧实例失效。以上为根据源码确定的设计要求，具体实现与验收见 [权限模型](permission-model.md)。[dart_eval 发布源码][dart-src]

## Apple 商店分发评估

| 条款 | 对 MUSAIC 的含义 |
| --- | --- |
| 审核指南 2.5.2 | 下载安装并执行改变应用功能的代码受限。教育类例外有专门条件。新增第三方音乐源、外部 URL 安装和可更新内容均应在审核材料中如实展示。使用解释器本身不能取得审核许可。[审核指南][review] |
| 开发者协议 3.3.1(B)、(C) | 下载的解释型代码须符合公布的主要用途，遵循签名、沙箱和安全机制，并避免形成其他应用的商店；还应审查通过其他渠道提供额外功能的规定。受限音乐源协议可以降低用途偏离风险，Apple 仍需判断具体分发行为。[开发者协议][agreement] |
| 审核指南 4.7、4.7.1–4.7.5 | 条款列有可在 App 内提供的第三方软件类别。Dart 音乐源能否按其中扩展类别处理，须就实现向 Apple 说明。宿主负有隐私、内容过滤、举报响应、屏蔽以及数字购买规则责任。开放原生 API 或技术须事先取得 Apple 许可；共享数据或隐私授权须逐项明确征求同意。软件目录须提供元数据与 Universal Links，并识别超出年龄分级的软件、限制未成年人访问。用户自行输入任意 URL 的模式尤其难满足目录与内容审查要求。[审核指南][review] |
| 审核指南 5.2.2、5.2.3 | 对各第三方音乐源，服务使用许可及音频流、下载权利需单独核实；宿主处理格式兼容与用户授权不能代替内容授权。[审核指南][review] |
| Mac App Store | 2.4.5(i)、(iv)、(vii) 分别涉及 App Sandbox、外部代码增添功能与更新渠道；3.1.1 提及可由商店外机制启用部分扩展。协议 3.3.1(D) 对软件分发渠道另有限制，并具体举出音频应用内的扩展商店。应向审核方区分安装、启用、更新以及宿主更新，并说明每步如何约束。普通 macOS Release 运行仅说明技术执行结果。[审核指南][review]、[开发者协议][agreement] |

**分发结论**　目前没有 Apple 针对这个实现的审核决定。提交评估时应提供可审阅的音乐源示例、可调用 Host API 清单、数据流与授权界面、外部安装与更新途径、目录、内容处置和年龄规则。若外部可执行包方案不被接受，可采用随 App 版本内置并审核的扩展，或将第三方数据映射限制为固定宿主解释的声明式配置。这些是产品取舍，均不属于本阶段集成工作。[审核指南][review]、[开发者协议][agreement]

## 替代方案与下一阶段门槛

另一种保留 Dart 源码的候选是 Wasm Adapter。官方 `dart compile wasm` 面向 Web，使用 WasmGC 并生成配套 JavaScript 运行时；在三端原生 Flutter 宿主中直接运行需要另行验证引擎能力、导入接口、体积和策略。不可假设它能复用 XVC 或消除商店限制。先保留同一 Extension API、Host 授权边界和 API 版本，再根据新的格式重新构建。若审核要求固定行为，随包内置音乐源的分发方式可独立于执行引擎选择。[Dart Wasm 文档](https://dart.dev/web/wasm)、[审核指南][review]

进入主项目之前，分别核对真实 Release 运行证据、可信签名与发布流程、实例内存与资源治理、允许的第三方依赖、Apple 分发答复。编译成功、上游的语言测试通过率和本项目的平台执行结果各自回答不同的问题。[平台验证报告](platform-compatibility.md)、[dart_eval 发布源码][dart-src]

[dart-pub]: https://pub.dev/api/packages/dart_eval/versions/1.0.1
[flutter-pub]: https://pub.dev/api/packages/flutter_eval/versions/1.0.1
[dart-src]: https://pub.dev/api/archives/dart_eval-1.0.1.tar.gz
[flutter-src]: https://pub.dev/api/archives/flutter_eval-1.0.1.tar.gz
[review]: https://developer.apple.com/app-store/review/guidelines/
[agreement]: https://developer.apple.com/support/terms/apple-developer-program-license-agreement/
