---
name: CanopyDeck
description: macOS 工具台——中心黑盖硬件、外沿跟外观的刘海与气泡甲板
colors:
  island-void-dark: "#000000"
  island-wing-light: "#F5F5F5"
  on-accent: "#000000"
  canopy-amber: "#F2A633"
  status-live: "#33D966"
  canvas-page-light: "#F5F5F5"
  canvas-page-dark: "#000000"
  ink-primary-dark: "rgba(255,255,255,0.9)"
  ink-secondary-dark: "rgba(255,255,255,0.6)"
  ink-caption-dark: "rgba(255,255,255,0.5)"
  ink-disabled-dark: "rgba(255,255,255,0.35)"
  surface-selected-dark: "rgba(255,255,255,0.12)"
  surface-hairline-dark: "rgba(255,255,255,0.1)"
  surface-card-dark: "rgba(255,255,255,0.06)"
typography:
  body:
    fontFamily: ".AppleSystemUIFont, SF Pro Text, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.3
  label:
    fontFamily: ".AppleSystemUIFont, SF Pro Text, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 600
    lineHeight: 1.2
  caption:
    fontFamily: ".AppleSystemUIFont, SF Pro Text, system-ui, sans-serif"
    fontSize: "10px"
    fontWeight: 400
    lineHeight: 1.25
  chrome-metric:
    fontFamily: ".AppleSystemUIFont, SF Pro Text, system-ui, sans-serif"
    fontSize: "8px"
    fontWeight: 500
    lineHeight: 1.125
  readout:
    fontFamily: ".AppleSystemUIFont, SF Pro Text, system-ui, sans-serif"
    fontSize: "16px"
    fontWeight: 500
    lineHeight: 1.2
rounded:
  input: "4px"
  face-logo-compact: "4px"
  face-logo-expanded: "5px"
  brand-logo: "6px"
  card: "8px"
  compact-bottom: "11px"
  extended-bottom: "24px"
  top-ear: "5px"
  action-capsule: "999px"
spacing:
  keycap: "2px"
  row-label-sub: "3px"
  wing-content: "4px"
  row-horizontal: "6px"
  section-title: "6px"
  card-row: "8px"
  notch-content: "8px"
  section-gap: "10px"
  card-padding: "10px"
  expanded-bottom: "12px"
  expanded-horizontal: "14px"
components:
  button-primary:
    backgroundColor: "{colors.canopy-amber}"
    textColor: "{colors.on-accent}"
    typography: "{typography.caption}"
    rounded: "{rounded.action-capsule}"
    padding: "2px 6px"
  button-secondary:
    backgroundColor: "transparent"
    textColor: "{colors.ink-secondary-dark}"
    typography: "{typography.caption}"
    rounded: "{rounded.action-capsule}"
    padding: "2px 6px"
  settings-card:
    backgroundColor: "{colors.surface-card-dark}"
    textColor: "{colors.ink-primary-dark}"
    typography: "{typography.body}"
    rounded: "{rounded.card}"
    padding: "{spacing.card-padding}"
  surface-card:
    backgroundColor: "{colors.surface-card-dark}"
    textColor: "{colors.ink-primary-dark}"
    rounded: "{rounded.card}"
    padding: "{spacing.card-padding}"
  chip-selected:
    backgroundColor: "{colors.surface-selected-dark}"
    textColor: "{colors.ink-primary-dark}"
    typography: "{typography.label}"
    rounded: "{rounded.card}"
  island-base:
    backgroundColor: "{colors.island-void-dark}"
    textColor: "{colors.ink-primary-dark}"
    rounded: "{rounded.extended-bottom}"
---

# Design System: CanopyDeck

## Overview

**Creative North Star: "树冠与工作台"**

刘海是树冠剪影：中心黑盖物理刘海，紧凑耳翼经 `capsuleFillGradient` 接到外观色，展开下角圆弧 `EXPANDED_NOTCH_JOIN_RADIUS`，喇叭耳翼、流体弹簧开合。甲板与设置是树冠下的工作台——与刘海共用 `appAppearance`；菜单栏甲板是指向状态项的气泡；macOS 26+ 用系统玻璃，更早系统用 Material；令牌仍是 `FluidTheme.Ink` / `Surface`。品牌几乎只通过琥珀主操作与单色模板 Logo 出场。

气质是克制、密、系统原生。岛上不把设置页做成第二产品；展开实况与甲板共用一页。反参考：网页风卡片堆、紫粉渐变、岛胶囊半透明穿帮硬件、整岛突兀纸白无黑心过渡、把刘海做成唯一入口。

收拢等宽用 `HARDWARE_VOID`；紧凑伸出叠 `capsuleFillGradient`（黑带对齐 `hardwareNotchBounds`）；展开主槽与顶带耳翼实心 `BACKGROUND`，黑只盖硬件宽度，下角圆弧 `EXPANDED_NOTCH_JOIN_RADIUS`，内侧 `EXPANDED_NOTCH_JOIN_SOLID_STOP` 保持纯黑。弹簧插值帧宽时按当前帧重新居中，不用终态 `hardwareNotchBounds.minX`（禁止从外缘涂到刘海，禁止黑带贯穿主槽）。紧凑态不假定居中。

**Key Characteristics:**

- 统一外观偏好：刘海 / 甲板 / 设置共用 `appAppearance`；展开黑只盖硬件，下角圆弧 `EXPANDED_NOTCH_JOIN_RADIUS`
- 分层材质：岛不透明；工作台玻璃 / Material；设置窗 NSVisualEffectView 托底；甲板气泡尖角对准状态项
- 琥珀强调极省用：一屏一个主操作或警示
- 度量唯一出处 `FluidTheme`；禁止视图层字面量
- 形变用流体弹簧，透明度不用弹簧过冲
- 耳翼内容贴可见外沿，不居中浪费槽宽

## Colors

岛中心恒黑；外沿与工作台浅/深随 `appAppearance`。

### Primary

- **树冠琥珀** (`{colors.canopy-amber}` / `FluidTheme.ColorPalette.ACCENT`): 唯一品牌强调。用于设置行主操作按钮、需被看见的单一 CTA；不拿来铺大底。

### Secondary

- **在线绿** (`{colors.status-live}` / `FluidTheme.ColorPalette.STATUS_ACTIVE_GREEN`): 就绪/授权通过状态点与语义「已授权」。不是第二品牌色。

### Neutral

- **硬件隐匿黑** (`ColorPalette.HARDWARE_VOID`): 恒 `#000000`。收拢等宽与渐变中心黑带。
- **耳翼/外沿底座** (`ColorPalette.BACKGROUND`): 深色 `#000000`，浅色 ≈ calibratedWhite 0.96。紧凑伸出经 `capsuleFillGradient` 过渡；展开沿 `EXPANDED_NOTCH_JOIN_RADIUS` 的下角圆弧过渡。
- **琥珀上字色** (`{colors.on-accent}` / `ColorPalette.ON_ACCENT`): 恒黑，不跟外观切换。
- **工作台页底回退** (`{colors.canvas-page-light}` / `Canvas.page`): 实心回退；浮层优先 `workbenchBackdrop`。
- **墨色三档**（深色底示例）: primary 0.9 / secondary 0.6 / caption 0.5 / disabled 0.35 白（浅色底同透明度黑）——`FluidTheme.Ink`。
- **表面**（深色底示例）: selected 0.12 / hairline 0.1 / card 0.06 白——`FluidTheme.Surface`。

### Named Rules

**The One Amber Rule.** 任一屏最多一个琥珀主操作；其余动作用幽灵/次要样式。琥珀不是装饰条。

**The Shared Appearance Rule.** 刘海、设置与甲板窗口 `appearance` 均取自 `appAppearance`；外沿与墨色令牌自适应；禁止改 `NSApp.appearance`。

**The Void Must Cover Hardware Rule.** 收拢隐匿只用 `HARDWARE_VOID`。紧凑伸出黑带对齐 `hardwareNotchBounds`（可非居中），两侧经 `capsuleFillGradient` 过渡。展开黑只盖硬件宽度，弹簧插值帧宽时按当前帧重新居中，不用终态 `hardwareNotchBounds.minX`，下角圆弧 `EXPANDED_NOTCH_JOIN_RADIUS`，内侧 `EXPANDED_NOTCH_JOIN_SOLID_STOP` 保持纯黑。禁止半透明；禁止整岛纸白无黑心过渡；紧凑态禁止假定黑带居中；若仍透出硬件轮廓，先查面板与几何覆盖，再动令牌。

## Typography

**Display Font:** SF Pro / 系统 UI（SwiftUI `.system`）
**Body Font:** 同上
**Label/Mono Font:** 读数可用系统等宽语义；默认仍 `.system`

**Character:** 全套系统字体，无展示衬线。层级靠字号与 `Ink` 透明度，不靠花体。

### Hierarchy

- **Readout** (medium, 16px / `Panel.READOUT_VALUE_FONT_SIZE`): 仪表大读数。
- **Body / Row label** (regular, 12px / `Panel.ROW_LABEL_FONT_SIZE`): 设置行主标签、甲板正文。
- **Title / Group** (semibold, 11px / `Panel.GROUP_TITLE_FONT_SIZE`): 设置分组标题、芯片标题量级。
- **Caption / Action** (medium/regular, 10px / `Panel.ROW_HINT_FONT_SIZE`): 行说明、键帽、动作按钮字。
- **Chrome metric** (medium, 8px / `Chrome.COMPACT_STATUS_TEXT_FONT_SIZE` 等): 耳翼与状态项短指标；下限缩放见 `Scale.COMPACT_TEXT_MIN_SCALE`。

### Named Rules

**The No Truncation-First Rule.** 紧凑/耳翼可变长文案先 `.lineLimit(1)` + `minimumScaleFactor`（紧凑下限 0.85，展开耳翼 0.75），禁止依赖固定槽宽硬截断当默认。

## Layout

吸顶常驻视口：宽高预留见 `Dimension.MAX_VIEWPORT_WIDTH` (640) 与 `VIEWPORT_HEIGHT` (560)；展开不改 `NSPanel` 外框套路。岛内三区由 `IslandSpatialLayout` 驱动：左右耳翼 + 刘海下主槽；耳翼留白 `WING_CONTENT_PADDING` (4) 在可见外沿与硬件边等宽。

设置窗：侧栏 + 详情；页面 `SettingsPage` 竖向 `SECTION_GAP` (10)，卡片内 `CARD_PADDING` (10) / `CARD_ROW_SPACING` (8)。甲板展开画幅宽约 `LAUNCHER_EXPANDED_WIDTH` (440)，高度含底栏 `DECK_PAGE_HEIGHT`。

密度：菜单栏工具台密度——行紧、字小、少空白叙事区。

### Named Rules

**The Single Metric Home Rule.** 一切间距/圆角/字号引用 `FluidTheme` 具名常量；文档只引常量名，不另立平行数值。

## Elevation & Depth

岛体深度来自中心黑带 + 外沿自适应填充 + 顶部开口描边微光（`BORDER_GRADIENT`，随深浅自适应）。工作台深度来自系统玻璃或 Material；菜单栏甲板另有气泡尖角指向状态项。设置窗整窗用 `NSVisualEffectView` 托底（含标题带）；卡用 `Surface.card` 做 inset 分组；选中态靠 `Surface.selected` 浅罩。

### Shadow Vocabulary

- **无产品级 drop-shadow 令牌。** 甲板面板可保留系统级窗口阴影以勾轮廓；内容层级用材质与表面透明度表达。

### Named Rules

**The Workbench Material Rule.** 设置/甲板/HUD 走 `workbenchBackdrop`；不要为「高级感」再叠手绘玻璃拟态。

## Shapes

岛体剪影是签名：顶边喇叭耳（`CornerRadius.TOP_EAR` 5，上限 6）、底边紧凑 11 / 展开 24 连续曲率圆角；描边形状顶边开口，避免顶边反光白线。工作台：卡片/芯片 8px 连续圆角；输入与键帽 4px；主操作为胶囊。

### Named Rules

**The Ear Is Not Centered Rule.** 耳翼槽内内容贴可见外沿撑满，留白集中在靠硬件刘海一侧；禁止在插件内把内容水平居中浪费槽宽。

## Components

### Buttons

- **Shape:** 胶囊（主/次动作）
- **Primary:** 琥珀底 + `ON_ACCENT` 字；内边距垂直 2 / 水平 6（`Panel.ACTION_*`）
- **Secondary / Ghost:** 透明底 + `Ink.secondary` 字
- **Press:** `PressButtonStyle`，缩放到 `Scale.PRESS_ACK` (0.96)，时长 `Timing.PRESS_ACK_DURATION`

### Chips

- **Style:** 实况顶栏工具芯片；选中用 `Surface.selected`；标题宽上限 `Chrome.CHIP_TITLE_MAX_WIDTH` (88)，指标槽固定 `CHIP_METRIC_SLOT_WIDTH` (64)
- **State:** 可横向拖；选中/未选中靠表面罩，不靠描边描成按钮

### Cards / Containers

- **设置分组:** inset 卡片（`SettingsCard` + `Surface.card`），标题在上、行间发丝线
- **岛内/列表面板卡:** `Surface.card` 或 `faceCard`，圆角 8，内边距 8–10
- **岛底座:** `IslandBaseShape`。紧凑用 `capsuleFillGradient`；展开按当前帧居中，下角圆弧 `EXPANDED_NOTCH_JOIN_RADIUS`。
- **菜单栏甲板:** `DeckBubbleShape` + `workbenchBackdrop`；尖角对准状态项
- **工作台浮层:** `workbenchBackdrop`（玻璃或 Material）；设置窗另加 AppKit 材质托底

### Inputs / Fields

- **Style:** 圆角 4，水平 8 / 垂直 4 内边距，底 `Surface.card` 量级
- **Focus:** 系统焦点环；不另做彩色 glow

### Navigation

- **设置侧栏:** 选中行 `Surface.selected`；侧栏与详情共用 `appAppearance`，侧栏用 sidebar 材质
- **实况芯片条:** 唯一工具切换导航；底栏仅设置/退出（及更新）

### Island capsule (signature)

- 紧凑/展开由布局引擎定宽高；Hit-Test 与悬停共用胶囊矩形
- 右耳翼可承载一行提示撑开；悬停唤出区仍按未撑开胶囊
- 切换 chrome 与插件面孔度量只引 `FluidTheme.Chrome`
- 面板 `appearance` 跟 `appAppearance`；耳翼指标用 `Ink`；胶囊不做半透明玻璃；浅色展开黑只盖硬件，下角经 `EXPANDED_NOTCH_JOIN_RADIUS` 过渡，紧凑伸出仍用 `capsuleFillGradient`

## Do's and Don'ts

### Do:

- **Do** 新 UI 颜色与间距只引 `FluidTheme`（及设置侧已有的 `SettingsChrome` 组合）。
- **Do** 刘海与工作台共用 `appAppearance`；岛中心黑盖硬件；浮层用 `workbenchBackdrop`；主操作琥珀一屏一个。
- **Do** 岛形变用 `Animation.FLUID_SPRING`；内容入场用同源弹簧 + `EXPANDED_CONTENT_REVEAL_DELAY`。
- **Do** 浅色实机确认：中心盖住硬件、耳翼近纸白且指标为深墨；甲板尖角对准状态项。

### Don't:

- **Don't** 在视图里写 `Color(red:green:blue:)` 或魔法数字间距。
- **Don't** 改 `NSApp.appearance` 来「统一」深浅。
- **Don't** 把设置页塞进岛展开主槽当常驻产品面。
- **Don't** 用比形变更快的曲线让内容先于胶囊出现。
- **Don't** 把岛底改成半透明或整岛突兀纸白（无黑心过渡）——会穿帮物理刘海。
- **Don't** 让设置窗标题带只靠透明 SwiftUI 而不托 AppKit 材质——红绿灯会悬空。
