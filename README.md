# SoulTouch

SoulTouch 是一个原生 macOS 菜单栏工具。给触控板上的区域和手势绑定动作，或用四指横滑预览并切换窗口。

## 从源码运行

需要 macOS 15 或更高版本、支持 Swift 6 的 Xcode 或 Command Line Tools，以及 Node.js 24。当前预览版在 Apple Silicon 上验证构建。

```bash
npm ci
npm test
npm run build
open build/SoulTouch.app
```

在菜单栏选「打开控制面板」。左侧可选触控板区域，右侧可查看和编辑绑定，保存后生效。主窗口打开时，画布下方会显示最近识别到的手势。

```bash
swift run SoulTouch panel --demo
```

这条命令打开交互演示，使用模拟权限与系统手势状态。演示配置保存在临时目录。

## 权限与兼容性

- **辅助功能**用于执行手势动作、枚举和激活窗口。入口在控制面板右上角。
- **屏幕录制**用于窗口缩略图，可以按需开启。关闭时仍可切换窗口，缩略图使用占位图。
- 当系统手势优先时，存在冲突的绑定会暂缓。可从面板的「系统手势」查看原因和涉及的 macOS 设置。
- 触点读取使用 macOS 私有 `MultitouchSupport`。系统更新可能影响兼容性。遇到问题，可运行 `swift run SoulTouch doctor --json`。
- 配置及其备份保存在 `~/Library/Application Support/soul-touch/`，窗口缩略图只保存在内存中。

## MCP

`npm run mcp` 启动独立的 stdio 服务。MCP 客户端使用 `node` 和 `mcp/server.mjs` 的绝对路径连接。运行 `node mcp/server.mjs --list` 可查看工具清单。

## 卸载

退出菜单栏应用，移除放置的 `SoulTouch.app`。需要检查完整卸载流程时，可以先运行 `node scripts/uninstall.mjs --dry-run --app <你的 App 路径>`。卸载脚本默认保留配置。

## 许可证

SoulTouch 使用 MIT 许可证，见 [LICENSE](LICENSE)。触控板数据布局的字段参考了 [OpenMultitouchSupport](https://github.com/Kyome22/OpenMultitouchSupport)，其许可证见 [licenses/OpenMultitouchSupport.txt](licenses/OpenMultitouchSupport.txt)。
