# Apple 标志灯

一个常驻菜单栏的 macOS 小工具，可以切换支持机型的机盖 Apple 标志背光，也可以在内置屏幕上显示旧款 MacBook Pro 风格的贴顶刘海。

## 下载

[下载 Mac 版（Apple 芯片）](https://github.com/biaobiao711/apple-logo-lamp/releases/latest/download/Apple-Logo-Lamp-macOS-arm64.zip) · [查看发布记录](https://github.com/biaobiao711/apple-logo-lamp/releases)

下载并解压 ZIP，将 `Apple 标志灯.app` 移到「应用程序」后打开。应用启动后，点按菜单栏的苹果图标即可使用。

发布包采用临时签名（ad hoc）。首次打开从网页下载的应用时，macOS 可能提示无法验证开发者。[Apple 的打开应用说明](https://support.apple.com/zh-cn/102445)

## 使用

| 功能 | 默认快捷键 |
| --- | --- |
| 切换机盖标志灯 | `⌃⌥⌘L` |
| 切换贴顶刘海 | `⌃⌥⌘N` |

在菜单中选择对应项目即可切换开关。在「设置…」里可以分别录制、清除或恢复默认快捷键。

贴顶刘海通过鼠标可穿透的浮层显示。它支持普通桌面切换，进入全屏后暂停，回到普通桌面后恢复。

## 兼容性

- 发布包为 Apple 芯片版本，构建目标为 macOS 14.0 或更新版本。已在 MacBook Pro（M5 Pro，`Mac17,12`）与 macOS 27.2.1 上验证。
- 机盖标志灯需要机器具备相应的背光硬件和系统接口。无法读取背光时，菜单会显示「机盖灯暂不可用」。
- 贴顶刘海需要带摄像头安全区域的内置屏幕。

## 从源码构建

安装 Xcode 命令行工具后，在终端执行以下命令。

```bash
git clone https://github.com/biaobiao711/apple-logo-lamp.git
cd apple-logo-lamp
/bin/bash build.sh
open "../output/Apple 标志灯.app"
```

构建的应用位于仓库上一级的 `output` 目录。

## GitHub Packages

GitHub Packages 提供与 Release 相同的 ZIP。安装 ORAS 后可从终端下载。[查看已发布的包](https://github.com/users/biaobiao711/packages/container/package/apple-logo-lamp) · [安装 ORAS](https://oras.land/docs/installation/)

```bash
oras pull ghcr.io/biaobiao711/apple-logo-lamp:v1.5.3
```
