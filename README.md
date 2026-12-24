# Denial 的 computer-use-linux 外挂适配

当前默认路径为 **独立 Denial 插件 + 外部协议兼容服务**。原生 Wayland 焦点查询不再最大化窗口，MCP 的 `move_window` / `resize_window` 已可操作 Denial 窗口。另有仅供原版 MCP 进程使用的外部输入适配。`@agent-sh/computer-use-linux` 两处 npm 包均使用未修改的官方文件，Denial compositor 和 SDK 源码也未修改。

## 架构

- `native_plugin/`：通过 Denial 公开的 `ShellSurface` 扩展挂载无绘制、无输入的后台组件，用 SDK 原生窗口快照、激活事件、`focusWindow` / `configureWindow(exact:true)` 提供私有 Unix 端点。
- `denial-mcp-dbus`：实现原版 MCP 已支持的窗口控制 D-Bus 协议，启用真正的 `ListWindows`、`ActivateWindow`、`MoveWindow`、`ResizeWindow`，并回读原生状态确认结果。
- `niri` / `niri-ipcd`：仍提供兼容入口，有原生插件时同样直接读取原生窗口数据。
- `denial-wm`：诊断、低层捕获和旧路径的显式备用工具。
- 用户目录的 `wtype` shim + `denial_input.py`：仅在 Denial 且父进程为已知 npm 安装中的原版 MCP 二进制时生效；其他调用原样转发 `/usr/bin/wtype`。绕开 Denial 对普通 virtual-keyboard 客户端的限制，不改变 compositor 的输入授权策略。

MCP 使用该兼容协议时会显示 **`gnome-shell-extension`**，这是原包固定的协议标签，实际 compositor 仍是 **Denial**。服务在同一连接申请 `org.gnome.Shell` 和 `dev.avifenesh.ComputerUseLinux.WindowControl`；绝不替换已有名称所有者，因此真实 GNOME 会话里不会抢占 Shell。它不实现完整 GNOME Shell，也不声称在运行 GNOME。

## 安装与更新

克隆源码后，在准备使用的 Denial 图形会话中执行：

```bash
git clone https://github.com/wt-5783/computer-use-linux-denial.git
cd computer-use-linux-denial
./install_native.py   # 编译、激活独立插件，然后安装外挂
```

保留其他插件选择，使用本机版本匹配的 Plugin Manager/SDK/编译器；AOT 编译最多使用允许 CPU 数减四个的核心。激活通过 Denial 正式插件流程替换 Flutter 插件组合，不注销会话、不重启 compositor、不关闭应用。安装前的组合选择和外挂文件保留于 `backups/`。

仅更新 Python/C 外挂：

```bash
./install.py
```

要求：已有匹配版本的 Denial Plugin Manager、系统 Python 3/PyGObject/Pillow、C 编译器；旧捕获工具另用 grim、ydotool、可写 `/dev/uinput`。两个外挂 daemon 均为 enabled 的 systemd 用户服务，登录自动启动；原生端点随 Denial 插件初始化。

## 当前能力

- 原生事件驱动的焦点查询，不截图、不改窗口大小、不注入输入。
- 同标题、同内容窗口使用不同原生 ID，准确聚焦；原生工作区、最小化、最大化、全屏及几何状态直接读取。
- 跨工作区激活先请求目标工作区，再激活指定窗口，等待原生激活确认。不遍历或恢复无关最小化窗口。
- MCP `move_window` / `resize_window` 直接配置原生窗口并回读确认；可退出最大化后调整大小。
- 单屏桌面像素与 Denial 逻辑坐标按实际输出比例转换。原生几何不再靠图像猜测。
- 原生 ID 同时用于 MCP 与 niri 入口。升级自旧版后 ID 会改变，应重新 `list_windows`。
- 原生端点检查 socket 类型、同用户所有权、SO_PEERCRED 和 `deniald` 进程身份；端点按插件实例命名，通过原子 manifest 发现，避免旧实例清理新 socket。
- 坏请求、关闭窗口、锁定、未知目标、无效尺寸及不可确认状态均拒绝；桌面命令在插件内串行化。

## 输入兼容与升级

2026-11-13 已验证 Pi 原生客户端、ZCode MCP、Codex MCP 使用官方 0.7.53。Pi 包和全局 CLI 是独立安装，两处都需更新。npm 12 可能拦截 postinstall，出现“包已更新、二进制未下载”；Pi 首次调用才会补下载。应在安装阶段完成官方 SHA-256 校验及二进制准备，并仅批准该包的安装脚本，而非放开所有依赖脚本。版本切换后 Pi `/reload`，其他宿主重连 MCP。

输入适配不读取或修改剪贴板，不把文本放入进程参数：

- 对经原生窗口焦点和 AT-SPI 活动窗口确认的可编辑字段，按光标/选区插入 Unicode 文本，并精确回读。
- 没有 AT-SPI 可编辑接口但有原生 text-input-v3 端点时，Unicode 经独立插件调用公开 SDK `sendKeyboardText`，由 Rust broker 使用 `commit_string` / `done` 投递；支持原生 Kitty 等应用。校验焦点 revision、全局文本端点状态和内容类型，使用一次性请求标识；每次最多 4096 字节 UTF-8（运行版本原生消息的单字符串限制）。返回仅表示已投递，仍需应用回读。
- 没有可编辑接口时，ASCII/换行/制表符仍经 ydotool 发送；临时关闭活动 Fcitx5/Rime 并回读、恢复原状态，避免 ASCII 被输入法转换。该路径需要 `/usr/bin/fcitx5-remote`，仍需应用侧回读。
- AT-SPI 和原生文本端点均不可用时的 Unicode、密码字段、焦点歧义、探测超时或写入无法确认均安全拒绝；不盲目重试，不偷偷改用剪贴板。Xwayland/legacy 应用仍有明确边界，详见[设计及源码依据](docs/NATIVE_TEXT_INPUT.md)。
- 原包仍将该命令标为 `wtype`，这是命令路由标签，不代表实际使用了 Wayland virtual-keyboard。不要只凭 `ok: true` 宣称输入内容正确。
- 删除 `~/.local/bin/wtype` 可撤回输入 shim，原版 npm 安装和系统 `/usr/bin/wtype` 不受影响。安装器不会覆盖其他来源的同名用户命令。

## 使用

原 MCP 的 `list_windows`、`activate_window`、`move_window`、`resize_window` 直接使用即可，无需修改 npm 或 MCP 配置。

```bash
computer-use-linux windows
computer-use-linux doctor
niri msg --json windows
niri msg --json focused-window
denial-wm focused --force
systemctl --user status denial-mcp-dbus niri-ipcd
```

项目布局与开发步骤见 [开发说明](docs/DEVELOPMENT.md)，本机实测结果见 [验证记录](docs/VALIDATION.md)。

## 明确边界

- 插件刚热加载、尚未收到首次原生激活事件时，焦点可能为未知。不会为获得答案而改变窗口。冷登录后应用映射/激活会建立状态；外挂 daemon 重启不会丢失插件中的焦点。
- 原生插件不可用时，自动最大化探测默认关闭。只有明确运行 `denial-wm focused --probe`，或主动设置 `DENIAL_BRIDGE_ALLOW_FOCUS_PROBE=1` 才允许旧式可见探测。通常应修复插件端点，而非使用探测。
- 多显示器、混合缩放、热插拔尚未实测；混合缩放的移动/大小换算保守拒绝。
- `configureWindow(exact:true)` 对指定窗口建立精确几何，会覆盖其当前平铺尺寸/位置及最大化约束，这是应用移动/resize 请求的实际效果。
- 原生 SDK 的位置范围为非负场景坐标、尺寸至少 64 逻辑像素，上限 16384；超出请求明确失败。比例缩放后的整数逻辑像素可能使实际桌面像素有 1–2 像素舍入差，返回实际结果。
- SDK 没有导出可靠的客户端 PID，因此不猜测。现有兼容服务不绘制 GNOME 活动指示器。
- 这里只提供当前用户会话的本地控制端点，不提供远程网络服务。与同时发生的用户操作仍非原子事务；原生 compositor 继续执行权限和锁屏约束。

## 验证

```bash
make check
```

构建及 62 项 Python 单元测试可在没有图形会话的环境运行；另有 23 项纯 Dart 原生输入策略检查（`make check-native-policy`），不需要 Flutter 调试引擎；不会激活插件或发送桌面输入。详见 [开发说明](docs/DEVELOPMENT.md)。

协议依据：[MCP GNOME backend](https://github.com/agent-sh/computer-use-linux/blob/main/src/windowing/backends/gnome.rs)、[窗口控制接口](https://github.com/agent-sh/computer-use-linux/blob/main/gnome-shell-extension/computer-use-linux%40avifenesh.dev/extension.js)。Denial SDK 与插件生命周期使用本机匹配版本的公开接口。
