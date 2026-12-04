# Runtime 契约

`ExtensionRuntime.initialize` 开放加载。load 接受已经验签的 ExtensionArtifact 和绑定到同一产物的独立 ExtensionHost；同一会话只绑定一次。FlutterEvalRuntime 核对格式 XVC 与版本 107。启动成功后，initialize 已在独立 isolate 中完成，调用方得到 ExtensionInstance。

| 能力 | 实现和限制 |
| --- | --- |
| 同步、Future | invoke 接受 JSON 可表示的参数。Adapter 编码、绑定并转换返回值。真实 guest 对象保存在执行端，宿主只接收数据。 |
| 并发 | 同一实例可以并发提交，内部按接收顺序执行。宿主回调回复可以在等待期间返回。其他实例各自运行。每实例最多 32 个待处理调用和 32 个待处理 Host 请求。 |
| 生命周期 | 空闲时先运行扩展 dispose。在途调用卸载时终止实例，关闭 Host、清理待处理调用和 Socket，丢弃迟到的响应。 |
| 超时 | 默认调用预算 5 秒，时间从提交开始计算。超时终止该实例的 isolate，并使该实例所有待处理调用失败。Host 网络另有连接、响应体与总时限。 |
| 取消 | 支持卸载整个实例取消在途工作。capabilities.cancellation 为 false，表示暂无独立取消某次调用且保留同实例其他任务的能力。 |
| 恢复 | Runtime.dispose 关闭所有实例，可重新 initialize 并从原来或更新后的签名文件加载新实例。 |
| 错误 | 解释器错误、异步异常和 isolate 意外结束转换为 ExtensionRuntimeException。无原生实例引用跨入 SDK。 |
| Stream、资源配额 | 跨边界值采用请求/响应协议，streams 为 false。isolate 支持宿主中止执行，仍与应用共用进程内存，缺少每扩展硬堆上限。 |

基础操作为 platform、log、network。可选账号操作 accountStatus 和 accountRequest 由宿主绑定的扩展会话处理。所有操作均使用宿主创建会话时绑定的扩展身份。[曲库和账号契约](catalog-and-accounts.md)

`context.storage` 和 `context.accountStorage` 把键值读写交给宿主绑定的音乐源或账号空间。`context.playlist` 操作该音乐源发布的条目，主应用负责保存并提供给画布和 Cover Flow。播放列表入口沿用原有的 `canvasPublish`、`canvasRemove` 桥操作，已编译的扩展包可以继续更新原有条目。[存储与播放列表开发指南](extension-development.md#音乐源播放列表)

新音乐源沿用既有协议时可直接换包；增加原生能力或更改 Bridge ABI 须升级并重新发布宿主。

音乐宿主可以使用 `instance.searchMusicPage(request)` 与 `instance.resolveTrack(id)`。仅声明基础搜索的旧扩展仍能返回第一页。支持分页的扩展接收原样传回的游标。宿主解析结果时校验版本、资源来源与类型，播放地址还需通过已授权的网络规则。媒体下载独立于 guest 调用队列。
