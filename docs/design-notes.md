本文档由 UI/UX 整改评审产生，是只读代码分析后的书面建议，未在本机验证编译效果，实施前需要在 macOS 环境里构建确认。

## soul-touch

视觉上已经是这几个应用里最完整、最精致的一套，**看不出必须修改的明显视觉毛病**。主面板的 28pt 板面圆角、24pt 卡片圆角、26pt 页面边距，以及切换器的 24pt HUD 玻璃圆角和 12pt 卡片圆角，都有明确角色区分。

唯一比较具体的可改进点不是外观重做，而是**圆角 token 与实际使用不一致**：

- `PanelTheme.swift:11-16` 定义了：
  - `controlRadius = 14`
  - `pillRadius = 16`
- 但整个 `Sources/SoulTouchApp` 没有引用这两个 token。
- 实际控件圆角散落在多个文件：`6 / 7 / 8 / 9 / 10 / 12`。

如果以后要统一，建议做成两级小圆角，而不是继续增加 token：

```swift
static let controlRadius: CGFloat = 12
static let compactRadius: CGFloat = 8
```

然后按以下位置替换：

- `ControlPanelView.swift:538` 的 `12` → `PanelTheme.controlRadius`
- `ControlPanelView.swift:583` 的 `6` → `PanelTheme.compactRadius`
- `PanelInspector.swift:148` 的 `10` → `PanelTheme.controlRadius`
- `PanelInspector.swift:272 / 337 / 372 / 526` 的 `8 / 7 / 8 / 7` → `PanelTheme.compactRadius`
- `PanelSheets.swift:78 / 162 / 433` 的 `9 / 8 / 10` → 分别使用 `compactRadius / compactRadius / controlRadius`
- `PanelSystemGestures.swift:136 / 139 / 262` 的 `10` → `controlRadius`
- `PanelSystemGestures.swift:348` 的 `8` → `compactRadius`
- `PanelTextInput.swift:79 / 82` 的 `8` → `compactRadius`
- 未使用的 `pillRadius = 16` 可以直接删除；如果确实希望 `PanelStatusPill` 显示成实心胶囊，再把它作为该结构 `GlassCapsule(shadow: false)` 的圆角依据。

除此之外，不建议增加更多阴影、材质或装饰元素。
