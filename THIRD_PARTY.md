# 上游接口与依赖

本项目通过公开协议和 SDK 与以下项目互操作，不打包它们的可执行文件、运行时或 SDK 副本：

- [computer-use-linux](https://github.com/agent-sh/computer-use-linux)：Copyright (c) 2026 Avi Fenesh，MIT。窗口控制兼容协议参照其公开接口；许可证文本保留于 [LICENSES/computer-use-linux-MIT.txt](LICENSES/computer-use-linux-MIT.txt)。
- [Denial](https://github.com/denialwm/denial)：Copyright (C) 2026 Doctor Logix；本机匹配版本的原始源码声明为 GPL-3.0-or-later。插件构建使用安装的 Denial SDK，构建与运行依赖保留各自原始许可证。
- [niri](https://github.com/YaLTeR/niri)：本项目实现部分兼容 IPC/CLI 协议，不携带 niri 实现或二进制。
- Python、Pillow、PyGObject、Flutter 和 Dart：由系统或版本匹配的 Denial 工具链提供，遵循各自上游许可证。

当前仓库未单独指定项目的开源许可证；第三方许可声明不构成对本项目全部源码的另行授权。
