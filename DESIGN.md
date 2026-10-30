---
name: CanopyDeck
description: macOS 工具台——吸光刘海与跟系统走的甲板/设置
colors:
  island-void: "#000000"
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
    textColor: "{colors.island-void}"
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
    backgroundColor: "transparent"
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
    backgroundColor: "{colors.island-void}"
    textColor: "{colors.ink-primary-dark}"
    rounded: "{rounded.extended-bottom}"
---

# Design System: CanopyDeck

## Overview

**Creative North Star: "吸光树冠"**

刘海是树冠下的吸光实体：纯黑底座、喇叭耳翼、流体弹簧开合。甲板与设置是树冠下的工作台——跟系统深浅走，用同一套 `FluidTheme.Canvas` / `Ink` / `Surface`，密度高、装饰少。品牌几乎只通过琥珀主操作与单色模板 Logo 出场。

气质是克制、密、系统原生。岛上不把设置页做成第二产品；展开实况与甲板共用一页。反参考：网页风卡片堆、紫粉渐变、为「好看」加的同进程插件原生皮肤、把刘海做成唯一入口。

岛底与深色工作台页底同源纯黑（`Color.black` / `#000000`），用于盖住物理刘海硬件死区；只改 `FluidTheme.ColorPalette.BACKGROUND` 与深色 `Canvas.page`，禁止在形状层另写灰色。

**Key Characteristics:**

- 双表面：岛锁深色吸光；设置/甲板自适应系统外观
- 琥珀强调极省用：一屏一个主操作或警示
- 度量唯一出处 `FluidTheme`；禁止视图层字面量
- 形变用流体弹簧，透明度不用弹簧过冲
- 耳翼内容贴可见外沿，不居中浪费槽宽

## Colors

双表面调色：岛体固定深色；工作台随系统。

### Primary

- **树冠琥珀** (`{colors.canopy-amber}` / `FluidTheme.ColorPalette.ACCENT`): 唯一品牌强调。用于设置行主操作按钮、需被看见的单一 CTA；不拿来铺大底。

### Secondary

- **在线绿** (`{colors.status-live}` / `FluidTheme.ColorPalette.STATUS_ACTIVE_GREEN`): 就绪/授权通过状态点与语义「已授权」。不是第二品牌色。

### Neutral

- **吸光炭黑** (`{colors.island-void}` / `FluidTheme.ColorPalette.BACKGROUND`): 岛体底座与深色页底，真黑 `#000000`，对齐硬件刘海死区。
- **工作台纸白** (`{colors.canvas-page-light}`): 浅色外观下设置/甲板页底（`Canvas.page` light ≈ calibratedWhite 0.96）。
- **墨色三档**（深色底示例）: primary 0.9 / secondary 0.6 / caption 0.5 / disabled 0.35 白（浅色底同透明度黑）——`FluidTheme.Ink`。
- **表面**（深色底示例）: selected 0.12 / hairline 0.1 / card 0.06 白——`FluidTheme.Surface`。

### Named Rules

**The One Amber Rule.** 任一屏最多一个琥珀主操作；其余动作用幽灵/次要样式。琥珀不是装饰条。

**The Split Surface Rule.** 岛面板 `appearance = darkAqua` 且底座只用 `ColorPalette.BACKGROUND`；设置与甲板只用 `Canvas` / `Ink` / `Surface`，禁止改 `NSApp.appearance`。

**The Void Must Cover Hardware Rule.** 岛底必须盖住物理刘海死区：只用纯黑主题常量，不在渲染层打补丁灰；若仍透出硬件轮廓，先查面板不透明与几何覆盖，再动令牌。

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

以色调分层为主，不用大投影堆层级。岛体深度来自吸光填充 + 顶部开口描边微光渐变（`ColorPalette.BORDER_GRADIENT`，白 0.18→0.02），不是 Material elevation。设置卡无圆角底铺色时靠发丝线分隔（`Surface.hairline`）；选中态靠 `Surface.selected` 浅罩。

### Shadow Vocabulary

- **无产品级 drop-shadow 令牌。** 深度用透明度表面与描边表达。

### Named Rules

**The Flat Workbench Rule.** 设置/甲板默认平面；不要为「高级感」加多层阴影卡片。

## Shapes

岛体剪影是签名：顶边喇叭耳（`CornerRadius.TOP_EAR` 5，上限 6）、底边紧凑 11 / 展开 24 连续曲率圆角；描边形状顶边开口，避免顶边反光白线。工作台：卡片/芯片 8px 连续圆角；输入与键帽 4px；主操作为胶囊。

### Named Rules

**The Ear Is Not Centered Rule.** 耳翼槽内内容贴可见外沿撑满，留白集中在靠硬件刘海一侧；禁止在插件内把内容水平居中浪费槽宽。

## Components

### Buttons

- **Shape:** 胶囊（主/次动作）
- **Primary:** 琥珀底 + 岛黑字；内边距垂直 2 / 水平 6（`Panel.ACTION_*`）
- **Secondary / Ghost:** 透明底 + `Ink.secondary` 字
- **Press:** `PressButtonStyle`，缩放到 `Scale.PRESS_ACK` (0.96)，时长 `Timing.PRESS_ACK_DURATION`

### Chips

- **Style:** 实况顶栏工具芯片；选中用 `Surface.selected`；标题宽上限 `Chrome.CHIP_TITLE_MAX_WIDTH` (88)，指标槽固定 `CHIP_METRIC_SLOT_WIDTH` (64)
- **State:** 可横向拖；选中/未选中靠表面罩，不靠描边描成按钮

### Cards / Containers

- **设置分组:** 标题在上、行间发丝线，不再铺大圆角色块底（`SettingsCard`）
- **岛内/列表面板卡:** `Surface.card` 或 `faceCard`，圆角 8，内边距 8–10
- **岛底座:** `IslandBaseShape` + `ColorPalette.BACKGROUND`

### Inputs / Fields

- **Style:** 圆角 4，水平 8 / 垂直 4 内边距，底 `Surface.card` 量级
- **Focus:** 系统焦点环；不另做彩色 glow

### Navigation

- **设置侧栏:** 选中行 `Surface.selected`；跟窗口 `appAppearance`，不跟岛锁深色
- **实况芯片条:** 唯一工具切换导航；底栏仅设置/退出（及更新）

### Island capsule (signature)

- 紧凑/展开由布局引擎定宽高；Hit-Test 与悬停共用胶囊矩形
- 右耳翼可承载一行提示撑开；悬停唤出区仍按未撑开胶囊
- 切换 chrome 与插件面孔度量只引 `FluidTheme.Chrome`

## Do's and Don'ts

### Do:

- **Do** 新 UI 颜色与间距只引 `FluidTheme`（及设置侧已有的 `SettingsChrome` 组合）。
- **Do** 岛上深色、工作台自适应；主操作琥珀一屏一个。
- **Do** 岛形变用 `Animation.FLUID_SPRING`；内容入场用同源弹簧 + `EXPANDED_CONTENT_REVEAL_DELAY`。
- **Do** 岛底与深色页底保持 `Color.black`；实机确认展开态硬件刘海被盖住。

### Don't:

- **Don't** 在视图里写 `Color(red:green:blue:)` 或魔法数字间距。
- **Don't** 改 `NSApp.appearance` 来「统一」深浅。
- **Don't** 把设置页塞进岛展开主槽当常驻产品面。
- **Don't** 用比形变更快的曲线让内容先于胶囊出现。
- **Don't** 把岛底改回接近黑的灰（如 0.05）——会再次透出物理刘海轮廓。
