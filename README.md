# SoulTouch · 触控板增强工具

给触控板不同区域绑定手势。四指滑动时，横向选窗口，纵向换应用，松手才切换。

**macOS 15+ · Apple Silicon** · [AGPL-3.0-only](LICENSE) · [灵魂软件工厂](https://soul.wamodel.com/)

[下载预览版](https://github.com/aeeo/soul-touch/releases/latest) · [在线体验](https://soul.wamodel.com/touch/) · [从源码运行](#从源码运行) · [提交需求](mailto:hearhear@foxmail.com)

[![SoulTouch 网页交互演示（示例数据）](docs/demo.gif)](https://soul.wamodel.com/touch/)

*网页交互演示，使用示例数据。点击图片可以亲自试用。*

## 能做什么

- **触控板窗口切换器**：四指横滑唤出。每一行对应一个应用，左右选同一应用的窗口，上下切换应用；松手激活选中的窗口，按 Esc 取消。
- **区域手势**：在控制面板把触控板划成不同区域，为不同手指数、轻点、长按或滑动组合绑定动作或快捷键。
- **看得见的手势**：主窗口打开时，画布下方显示最近识别到的手势；还可以查看近 30 天的区域使用热力图。
- **权限按需**：辅助功能用于执行动作、切换窗口；屏幕录制只用于窗口缩略图，未授权也能按标题切换。
- **本地运行**：配置与备份在 `~/Library/Application Support/soul-touch/`，触点在内存中读取与绘制，应用不联网。

## 安装

到 [Releases](https://github.com/aeeo/soul-touch/releases/latest) 下载 `SoulTouch-<版本>.zip` 或 `.dmg`（arm64 / Apple Silicon），解压或打开后把应用拖进「应用程序」。要求 macOS 15 或更高版本。

预览包是 ad-hoc 签名、未公证的：首次打开会被 Gatekeeper 拦下，需要到「系统设置 → 隐私与安全性」点「仍要打开」，或在 Finder 里右键 App →「打开」→「仍要打开」。升级后可能需要重新授权。

发布页同时提供 `SHA256SUMS`；下载后可在文件所在目录运行 `shasum -a 256 -c SHA256SUMS --ignore-missing` 校验。

## 第一次使用

1. 启动 SoulTouch，在菜单栏选「打开控制面板」。
2. 先授予 **辅助功能**（执行手势动作、枚举和激活窗口）；需要窗口缩略图时再授予 **屏幕录制**。
3. 左侧选触控板区域，右侧查看和编辑绑定，保存后生效。
4. 四指横滑试试窗口切换器：保持接触来预览，松手激活，按 Esc 取消。

主窗口打开时，画布下方会显示最近识别到的手势。想先看效果，可以运行交互演示（使用模拟权限与系统手势状态，配置在临时目录）：

```bash
swift run SoulTouch panel --demo
```

## 权限与兼容性

- **辅助功能**：用于执行手势动作、枚举和激活窗口。入口在控制面板右上角；未授权时手势动作不可用。
- **屏幕录制**：用于窗口缩略图，可以按需开启。关闭时仍可切换窗口，缩略图使用占位图。
- **系统手势冲突**：当系统手势优先时，存在冲突的绑定会暂缓。可从面板的「系统手势」查看原因和涉及的 macOS 设置。
- **兼容性**：触点读取使用 macOS 私有 `MultitouchSupport`，系统更新可能影响兼容性。遇到问题可运行 `swift run SoulTouch doctor --json`。
- **数据**：配置及其备份保存在 `~/Library/Application Support/soul-touch/`；窗口缩略图只保存在内存中；使用统计只记区域与次数，不写窗口内容。

## 从源码运行

需要 macOS 15 或更高版本、支持 Swift 6 的 Xcode 或 Command Line Tools，以及 Node.js 24。当前预览版在 Apple Silicon 上验证构建。

```bash
npm ci
npm test
npm run build
open build/SoulTouch.app
```

`swift run SoulTouch --help` 列出诊断、窗口列表、面板预览等子命令。

## 命令行与 MCP

`npm run mcp` 启动独立的 stdio 服务。MCP 客户端使用 `node` 和 `mcp/server.mjs` 的绝对路径连接；运行 `node mcp/server.mjs --list` 可查看工具清单。

## 卸载

退出菜单栏应用，移除放置的 `SoulTouch.app`。需要检查完整卸载流程时，可以先运行 `node scripts/uninstall.mjs --dry-run --app <你的 App 路径>`。卸载脚本默认保留配置；只有加 `--purge` 才删除。

## 反馈与许可

欢迎把使用场景和想要的功能发到 [hearhear@foxmail.com](mailto:hearhear@foxmail.com)，我们会在当天答复。提交问题时请注明 macOS 版本，并移除日志中的个人信息。

本项目以 [GNU AGPL v3.0 only](LICENSE)（`AGPL-3.0-only`）发布。Copyright © 2026 aeeo。

保留[原有 MIT 许可声明](licenses/Original-MIT.txt)。

触控板数据布局参考了 [OpenMultitouchSupport](https://github.com/Kyome22/OpenMultitouchSupport)，其[第三方许可](licenses/OpenMultitouchSupport.txt)保持不变。
