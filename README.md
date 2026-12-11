# CanopyDeck

> macOS 工具台。

授权协议是 [GPL-3.0](LICENSE)。

[![Platform](https://img.shields.io/badge/Platform-macOS%2014.0%2B-orange.svg)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%206.4%2B-brightgreen.svg)](https://swift.org)
[![Dependencies](https://img.shields.io/badge/Dependencies-0%20(Pure%20Native)-blue.svg)](Package.swift)
[![Tests](https://img.shields.io/badge/Tests-passed-success.svg)](Tests/CanopyDeckTests)
[![License](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)

---

## 用法

CanopyDeck 常驻菜单栏。

- 左键打开命令面板。右键是设置和退出；有更新时多一项更新。
- 刘海默认关闭。打开后只在物理刘海处放一条短指标和一行提醒。把文件拖到这块屏幕顶部正中时，暂存架在刘海里打开。
- 自带系统监控、在终端打开、剪贴板和暂存架。各自一个进程，某一个退出不会把应用带走。
- 命令面板里搜「暂存架」可以打开。刘海没开，或这块屏幕没有物理刘海时，把文件拖到屏幕顶部正中也会打开。可以用隔空投送或其他系统分享发出去。
- 设置从状态项的「设置…」打开。改语言后要点「重启 Canopy」才生效；关上窗口且没重启，恢复原语言。Dock 默认隐藏，设置窗口打开时暂时显示。第一次打开会说明辅助功能。控制访达的权限在真正使用「在终端打开」时再问。

## 外部工具

插件页的「发现」列出作者自己打了 topic `canopydeck-plugin` 的公开仓库。点某一行的安装才会下载。没在列表里的，用最后一行的地址，写成 `owner/repo` 或 GitHub 仓库链接。装好的出现在「已安装」里，标成 GitHub，展开后更新和卸载。标识已经被内置插件占用、安装记录还在时，「已安装」底部「没出现在列表里」可以卸载。提交没变时不重新下载；登记没成功时原来的版本还在。卸掉后才能再装。更新进行时不能卸载。装好后单独一个进程，下次启动会再拉起。仓库根上要有 `canopy.json`，并且这个提交的 Release 里要有清单写的可执行文件，否则装不上。

写一个外部工具的约定见 `AGENTS.md`。示例仓库是 [CanopyText](https://github.com/AeroSheepZ/CanopyText)。

## 安装与更新

新机器用浏览器下载 DMG 时，系统会提示无法验证开发者，需要到「系统设置 → 隐私与安全性」里选择仍要打开。要避开这次提示，把下面三条整段贴进终端。第一条把安装脚本存成文件，第二条核对校验和，第三条才执行。

```bash
curl -fsSL https://github.com/AeroSheepZ/CanopyDeck/releases/latest/download/install_release.sh -o /tmp/canopydeck-install.sh
echo "09c60198c1803134487ca58d0fb1ee199a6b6d0f6fdac288033abf42d5ed2569  /tmp/canopydeck-install.sh" | shasum -a 256 -c -
bash /tmp/canopydeck-install.sh
```

源码仓库打不开时，用备用地址：https://github.com/AeroSheepZ/CanopyDeckReleases/releases/latest/download/install_release.sh 。脚本相同，校验和不变。

它会在源码仓库和安装包仓库里取较新的一版，核对校验和与签名，再放进「应用程序」。辅助功能和访达自动化仍按应用里的说明询问，需要你自己授权。

从 [源码仓库](https://github.com/AeroSheepZ/CanopyDeck/releases) 或 [安装包仓库](https://github.com/AeroSheepZ/CanopyDeckReleases/releases) 下载 DMG 再打开里面的应用，确认后也会进入「应用程序」并收走安装包；取消则安装包留在原地。这条路径仍会遇到上面的系统提示。已经装好的正式版发现更新后，菜单栏图标上会出现标记。右键菜单和设置窗口侧栏有同一项，点一下下载并重新打开。

从源码构建见 `AGENTS.md`。
