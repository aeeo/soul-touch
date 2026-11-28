/**
 * 系统动作目录（v2）。
 *
 * `SYSTEM_ACTION_IDS` 是 `action.type === "system"` 时 `name` 的唯一合法集合，
 * 顺序与原生动作面板、Swift `SystemActionCatalog` 保持一致；运行时校验只认
 * 这里的 id，不读系统设置、不申请权限、不执行任何动作。
 *
 * `kind` 描述动作最终怎么执行：
 *   - shortcut：合成快捷键（detail 是键串，交给 ShortcutParser）
 *   - media：合成媒体键
 *   - app：按 bundle id 打开 / 激活 App
 *   - run：直接启动程序（detail 是程序与参数）
 */
export const ACTIONS = [
  // 窗口
  { id: 'showDesktop', label: '显示桌面', category: 'window', kind: 'shortcut', detail: 'f11' },
  { id: 'missionControl', label: '调度中心', category: 'window', kind: 'shortcut', detail: 'ctrl+up' },
  { id: 'appExpose', label: 'App Exposé', category: 'window', kind: 'shortcut', detail: 'ctrl+down' },
  { id: 'launchpad', label: '启动台', category: 'window', kind: 'shortcut', detail: 'f4' },
  { id: 'hideOthers', label: '隐藏其它窗口', category: 'window', kind: 'shortcut', detail: 'cmd+opt+h' },
  { id: 'minimize', label: '最小化窗口', category: 'window', kind: 'shortcut', detail: 'cmd+m' },
  { id: 'closeWindow', label: '关闭窗口', category: 'window', kind: 'shortcut', detail: 'cmd+w' },
  { id: 'fullscreen', label: '进入全屏', category: 'window', kind: 'shortcut', detail: 'ctrl+cmd+f' },
  { id: 'nextWindow', label: '下一个窗口', category: 'window', kind: 'shortcut', detail: 'cmd+`' },
  { id: 'prevWindow', label: '上一个窗口', category: 'window', kind: 'shortcut', detail: 'cmd+shift+`' },
  // 系统
  { id: 'spotlight', label: '聚焦搜索', category: 'system', kind: 'shortcut', detail: 'cmd+space' },
  { id: 'lockScreen', label: '锁定屏幕', category: 'system', kind: 'shortcut', detail: 'ctrl+cmd+q' },
  { id: 'screensaver', label: '屏幕保护', category: 'system', kind: 'run', detail: 'open -a ScreenSaverEngine' },
  { id: 'screenshotArea', label: '截图区域', category: 'system', kind: 'run', detail: 'screencapture -i -c' },
  { id: 'screenshotWindow', label: '截图窗口', category: 'system', kind: 'run', detail: 'screencapture -w -c' },
  { id: 'screenshotFull', label: '截取全屏', category: 'system', kind: 'shortcut', detail: 'cmd+shift+3' },
  { id: 'screenRecording', label: '录屏控制条', category: 'system', kind: 'shortcut', detail: 'cmd+shift+5' },
  { id: 'forceQuit', label: '强制退出', category: 'system', kind: 'shortcut', detail: 'cmd+opt+esc' },
  { id: 'systemSettings', label: '系统设置', category: 'system', kind: 'app', detail: 'com.apple.systempreferences' },
  { id: 'activityMonitor', label: '活动监视器', category: 'system', kind: 'app', detail: 'com.apple.ActivityMonitor' },
  // 编辑
  { id: 'copy', label: '复制', category: 'edit', kind: 'shortcut', detail: 'cmd+c' },
  { id: 'paste', label: '粘贴', category: 'edit', kind: 'shortcut', detail: 'cmd+v' },
  { id: 'cut', label: '剪切', category: 'edit', kind: 'shortcut', detail: 'cmd+x' },
  { id: 'undo', label: '撤销', category: 'edit', kind: 'shortcut', detail: 'cmd+z' },
  { id: 'redo', label: '重做', category: 'edit', kind: 'shortcut', detail: 'cmd+shift+z' },
  { id: 'selectAll', label: '全选', category: 'edit', kind: 'shortcut', detail: 'cmd+a' },
  { id: 'find', label: '查找', category: 'edit', kind: 'shortcut', detail: 'cmd+f' },
  { id: 'save', label: '保存', category: 'edit', kind: 'shortcut', detail: 'cmd+s' },
  // 媒体
  { id: 'playPause', label: '播放 / 暂停', category: 'media', kind: 'media', detail: '媒体键' },
  { id: 'nextTrack', label: '下一首', category: 'media', kind: 'media', detail: '媒体键' },
  { id: 'prevTrack', label: '上一首', category: 'media', kind: 'media', detail: '媒体键' },
  { id: 'mute', label: '静音', category: 'media', kind: 'media', detail: '媒体键' },
  { id: 'volumeUp', label: '音量 +', category: 'media', kind: 'media', detail: '媒体键' },
  { id: 'volumeDown', label: '音量 −', category: 'media', kind: 'media', detail: '媒体键' },
  { id: 'brightnessUp', label: '亮度 +', category: 'media', kind: 'media', detail: '媒体键' },
  { id: 'brightnessDown', label: '亮度 −', category: 'media', kind: 'media', detail: '媒体键' },
  // 输入
  { id: 'inputSourceNext', label: '切换输入法', category: 'input', kind: 'shortcut', detail: 'ctrl+space' },
  { id: 'emojiPicker', label: '表情与符号', category: 'input', kind: 'shortcut', detail: 'ctrl+cmd+space' },
  // 应用
  { id: 'finder', label: 'Finder', category: 'app', kind: 'app', detail: 'com.apple.finder' },
  { id: 'terminal', label: '终端', category: 'app', kind: 'app', detail: 'com.apple.Terminal' },
  { id: 'vscode', label: 'Visual Studio Code', category: 'app', kind: 'app', detail: 'com.microsoft.VSCode' },
];

/** `system.name` 的合法值，顺序与 `ACTIONS` 一致。 */
export const SYSTEM_ACTION_IDS = ACTIONS.map((action) => action.id);

/** 只读按 id 查目录，避免校验器每次线性扫描。 */
export const ACTION_BY_ID = new Map(ACTIONS.map((action) => [action.id, action]));