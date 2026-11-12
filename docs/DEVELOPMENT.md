# 开发与项目布局

| 位置 | 用途 |
| --- | --- |
| `native_plugin/lib/bridge.dart` | Denial 插件：公开 SDK 原生窗口事件与私有端点 |
| `bin/denial-mcp-dbus` | 原版 MCP 的 D-Bus 窗口协议兼容层 |
| `bin/niri`、`bin/niri-ipcd` | niri CLI 与 IPC 兼容层 |
| `bin/denial-wm`、`bin/denial-toplevels` | 底层 Wayland 捕获及诊断工具 |
| `lib/denial_bridge.py` | 私有 IPC、原生状态、坐标与状态文件处理 |
| `lib/*.c` | 图像匹配、连通域和特定内核的校准指针 |
| `systemd/` | 用户会话服务 |
| `tests/` | 无桌面单元测试与手动 GTK 集成 fixture |
| `build.py`、`Makefile` | 不安装、不操作桌面的构建检查入口 |
| `install_native.py` | 编译、激活匹配的 Denial 插件并安装外挂 |
| `install.py` | 仅更新外部适配器和用户服务 |

## Python/C 检查

需要 C 编译器、make、Python 3.10+、Pillow、PyGObject/Gio。例如 Ubuntu 开发环境：

```bash
sudo apt-get install build-essential make python3-gi python3-pil
make check PYTHON=/usr/bin/python3
```

使用发行版 Python，确保可以导入 `gi`。部分独立 Python/Conda 环境无法看到发行版的 PyGObject。

`make build` 只生成被 Git 忽略的 C 产物；`make test` 构建后运行单元测试；`make check` 另检查 Python 语法。三者不会安装服务、激活插件或操作桌面。

## 原生插件

编辑 `native_plugin/` 原始源码，使用目标机器版本匹配的 Denial Plugin Manager。安装器按其配置生成 `pubspec_overrides.yaml`，不要提交该文件或随意换成另一套 Flutter/Denial SDK。

```bash
./install_native.py
```

此命令会构建并激活插件组合，再安装外挂和重启两个外挂用户服务。原生插件必须持续位于选择的组合中，且保留本地源码目录供后续重建。`./install.py` 不重新编译 Dart 插件。

## 手动集成 fixture

在专门用于验证的当前图形会话运行：

```bash
GDK_BACKEND=wayland python3 tests/gtk_fixture.py "$XDG_RUNTIME_DIR/denial-bridge/fixture"
```

它创建两个同标题/同内容 GTK3 窗口，将应用侧焦点与尺寸写入该目录。可向 `command.json` 写入 `{"action":"quit"}` 退出；另支持 `minimize`、`present`、`maximize`、`fullscreen`、`unfullscreen` 及 `index`。这是交互测试，不属于 CI 或普通单元测试。

## 提交内容

只提交源码、服务模板、说明和测试。`backups/`、`reports/`、`.research/`、SDK 覆盖、构建产物、缓存及环境文件均排除在版本控制之外。
