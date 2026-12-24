# 第三方接口与依赖声明

本项目通过公开协议与 SDK 与以下上游项目互操作，不打包它们的源码副本、可执行文件或运行时：

- [computer-use-linux](https://github.com/agent-sh/computer-use-linux)：Copyright (c) 2026 Avi Fenesh，MIT 许可证。本插件实现的 `dev.avifenesh.ComputerUseLinux.WindowControl` D-Bus 接口与调用方校验策略参照其公开协议与扩展源码；原始 MIT 许可证文本保留于 [LICENSES/computer-use-linux-MIT.txt](LICENSES/computer-use-linux-MIT.txt)。
- [Denial](https://github.com/denialwm/denial)：Copyright (C) 2026 Doctor Logix，原始源码采用 GPL-3.0-or-later 许可证。本插件使用目标主机上安装的匹配版本 Denial SDK（`denial_sdk`、`denial_flutter_sdk`）与插件管理器在本地静态组合编译。Denial™ 与 Denial 标志为 Doctor Logix 的商标。
- [dbus (Dart package)](https://pub.dev/packages/dbus)：Mozilla Public License 2.0（MPL-2.0），通过 Pub 解析并与 Denial SDK 共享同一依赖图。
- Flutter 与 Dart：由匹配版本的 Denial 构建工具链提供，遵循各自上游许可证。

本仓库的原创源码采用 GNU General Public License v3.0 or later（`GPL-3.0-or-later`）授权，详见根目录 [LICENSE](LICENSE)。第三方许可声明仅说明上游组件归属，不改变上述上游组件各自的原始许可条款。
