# Musaic Web 兼容与发布报告

日期：2026-12-01。审查范围是最近的换源转场、会话恢复、macOS 安装脚本与钥匙串变更。

## 需求审查与改动

| 项目 | 处理 |
| --- | --- |
| Web 刷新后丢失 Audius 选择 | 在浏览器会话中记录显式选择的音源，即使当时没有播放歌曲也能恢复。启动时先尝试恢复 Audius，再接回保存的播放状态。网络请求失败时可回到 Demo，保存的 Audius 选择会保留。 |
| 浏览器阻止冷启动自动播放 | 刷新后恢复曲目、队列和进度，保持暂停。用户按 Play 后续播。Demo 提前准备音频，减少点击后的等待。原生端仍按之前的播放或暂停状态恢复。 |
| Web 显示无法操作的 Apple Music 入口 | Web 音源页显示 Demo 和公开 Audius。原生音源入口不变。 |
| Web 播放器的媒体加载错误 | 在浏览器事件处转换为 Flutter 播放错误，排除了 WebAssembly 检查中对 JS 类型做运行时判断的问题。本次发布的是现有的 JavaScript PWA 构建。 |

## 代码标准与原生隔离

音源写入、自动播放限制和提前加载均明确限定在 Web。会话字段由存储层编码，播放能力由播放器管理。macOS、iOS、Android 继续走现有的音源恢复、音频焦点、换源转场及钥匙串路径。这次发布仅上传 Web 资产。

## 验证

- 应用改动的静态分析无问题。原生相关 Flutter 测试 38 项通过，覆盖 iOS／Android 设置与换源转场、桌面设置、Audius 播放恢复和 Demo 冷启动恢复。未逐平台做真机发布验收。
- Chrome 音源选择测试通过。Release PWA 的 Chrome 专项测试验证了 Demo 从 6 秒处恢复、保持暂停、点击 Play 后继续。PWA 安装与缓存测试 8 项通过。
- 旧版 Chrome 全量交互脚本仍假定手动布局开关默认关闭，而当前应用默认开启。本次未用该脚本确认所有旧全屏和输入流程。
- Safari 未实测。同一浏览器的多个标签页共用本地会话，可能覆盖彼此的状态。本地设备媒体库和 Audius 登录仍由原生平台提供。

## Cloudflare 发布

- 站点：[musaic.deskbtm.com](https://musaic.deskbtm.com)。
- Worker 版本：`ac0e2855-f658-485f-a244-2732ac6b73ac`。
- 通过项目的 `scripts/build_pwa.py` 构建，离线清单包含 97 个资源（45.5 MiB）。随后用固定版本的 Cloudflare CLI 预检并上传。
- 线上 `index.html`、`service-worker.js` 和 `main.dart.js` 均通过 HTTPS 逐字节核对，与本次构建一致。
