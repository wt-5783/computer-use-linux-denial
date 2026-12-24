# Computer Use Linux for Denial

[computer-use-linux](https://github.com/agent-sh/computer-use-linux) 的原生 [Denial](https://github.com/denialwm/denial) 插件兼容层。

纯 Dart/Flutter Denial 插件实现：**无需安装脚本、无需外部 Python 守护进程、无需额外的 systemd 服务，也不修改 Denial 合成器或 `computer-use-linux` 本体**。

## 为什么需要这个插件？

Denial `0.7.10+` 已内置自动化输入协议（**Settings → Remote control**，开放 `zwp_virtual_keyboard_v1` / `zwlr_virtual_pointer_manager_v1`），搭配 `grim` 和 `ydotool` 可以完成基础键鼠输入与截屏；但未安装本插件时，`computer-use-linux` 只能回退到通用 Wayland 协议 `wlr-foreign-toplevel`，存在明显能力缺口：

| 能力 | 仅用 Denial 原生协议（`wlr-foreign-toplevel`） | 安装本插件后 |
| --- | --- | --- |
| 窗口列表与基础激活 | 仅 `title` / `app_id` / `focused` / `hidden` | 完整支持 |
| 真实 `pid` 与终端上下文（PTY / `cwd` / 进程） | ❌ `pid: null`，终端识别失效 | ✅ 真实 `pid`，完整终端上下文 |
| 窗口坐标与尺寸（`bounds` / `buffer_bounds`） | ❌ `bounds: null`，窗口裁剪截图与相对点击失效 | ✅ 精确 `bounds` 与 `buffer_bounds` |
| 同应用同标题多窗口消歧 | ❌ 哈希 ID 冲突并报错拒绝 | ✅ Denial 原生持久化 `window_id` |
| 工作区信息（`workspace` / `on_active_workspace`） | ❌ `workspace: null` | ✅ 精确工作区与当前工作区状态 |
| 客户端类型（`wayland` / `x11`） | ❌ `client_type: null` | ✅ 精确区分原生 Wayland 与 Xwayland |
| `move_window` / `resize_window` | ❌ 不支持 | ✅ 支持自由布局与滚动/平铺布局并回读确认 |

## 前置要求

1. **Denial `0.7.10+`** 及匹配版本的 **`denial-plugin-manager`**：
   - Arch / Arch ARM / CachyOS / Omarchy：`sudo pacman -S denial-plugin-manager`
   - NixOS：`programs.denial.plugins.enable = true;`
2. **[computer-use-linux](https://github.com/agent-sh/computer-use-linux)**（AUR `computer-use-linux-bin` / `computer-use-linux`、npm 或 Cargo 安装均可）。
3. 截屏与输入工具：`grim`、`ydotool`（用户加入 `input` 组并启用 `systemctl --user enable --now ydotoold`）、`wtype`（用于自动化键盘输入）。

## 安装

### 方式一：通过 Denial 设置界面安装（推荐）

1. 打开 Denial **Settings → Plugins → Add plugin**。
2. 粘贴本仓库地址：
   ```text
   https://github.com/wt-5783/computer-use-linux-denial.git
   ```
3. 点击搜索，选中 **Computer Use Linux for Denial** 并点击 **Apply**。

### 方式二：通过 `denial-plugins` CLI 安装

```bash
denial-plugins add https://github.com/wt-5783/computer-use-linux-denial.git
denial-plugins apply
```

激活过程采用 Denial 官方插件热替换流程，**无需注销、无需重启合成器、不关闭当前窗口**，且保留你原有的其他插件选择。首次编译插件通常耗时约 1–2 分钟。

> [!TIP]
> **中国大陆网络提示**：若 `denial-plugins apply` 卡在 `Resolving packages with Pub`，可配置国内镜像后重试：
> ```bash
> PUB_HOSTED_URL=https://pub.flutter-io.cn FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn denial-plugins apply
> ```

## 推荐配合配置

### 1. 开启 Denial 自动化输入协议（用于原版 `wtype`）

在 Denial **Settings → Remote control** 中打开自动化协议开关（`automation.protocols`）。开启后，原版 `/usr/bin/wtype` 可直接在 Denial 上发送按键以及经 `text-input-v3` 提交中文/Unicode 文本；锁屏或关闭开关后立即停止生效。

### 2. 启用 AT-SPI 无障碍树

`computer-use-linux` 需要会话总线上的 AT-SPI 服务以读取应用控件树。

> [!NOTE]
> `at-spi2-core 2.62.2+` 已移除 `/usr/lib/at-spi-bus-launcher` 的 `--a11y=1` 参数，传该参数会导致 `at-spi-dbus-bus.service` 崩溃（`SIGABRT`）。请使用以下一键配置命令，在启动后通过 `busctl` 启用 `IsEnabled`：

```bash
mkdir -p ~/.config/systemd/user/at-spi-dbus-bus.service.d ~/.config/environment.d

cat > ~/.config/systemd/user/at-spi-dbus-bus.service.d/a11y-enabled.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/lib/at-spi-bus-launcher --launch-immediately
ExecStartPost=-/usr/bin/busctl --user set-property org.a11y.Bus /org/a11y/bus org.a11y.Status IsEnabled b true
EOF

cat > ~/.config/environment.d/96-accessibility.conf <<'EOF'
QT_ACCESSIBILITY=1
QT_LINUX_ACCESSIBILITY_ALWAYS_ON=1
ACCESSIBILITY_ENABLED=1
GTK_A11Y=atspi
EOF

gsettings set org.gnome.desktop.interface toolkit-accessibility true
systemctl --user daemon-reload
systemctl --user restart at-spi-dbus-bus.service
```

> 环境变量 `96-accessibility.conf` 在重新登录后对所有新启动应用生效。Chromium / Electron 应用需带 `--force-renderer-accessibility` 参数启动才会暴露网页渲染区控件树；从 Electron/Chromium 派生终端运行诊断命令时，需加上 `env -u NO_AT_BRIDGE`。

## 插件设置

安装后，在 **Denial Settings → Plugins → Computer Use Linux** 可直接开关：

- **Enable window-control D-Bus bridge**（默认开启）：动态启用/停用窗口控制 D-Bus 服务，无需重新编译插件。
- **Restrict callers to computer-use-linux**（默认开启）：纵深防御开关，默认仅允许同用户且可执行文件名以 `computer-use-linux` 开头的进程调用窗口控制接口（与上游扩展策略一致）；仅在本地使用 `busctl`/`gdbus` 调试时按需关闭。

## 验证安装

```bash
denial-plugins status
env -u NO_AT_BRIDGE computer-use-linux doctor
env -u NO_AT_BRIDGE computer-use-linux windows
```

正常情况下：
- `computer-use-linux doctor` 中 `windowing.computer_use_linux_gnome_shell_extension.ok` 为 `true`，`readiness.blockers` 为空；
- `computer-use-linux windows` 输出的 `"backend"` 字段会显示 **`gnome-shell-extension`**——这是 `computer-use-linux` 协议层的固定标签，实际合成器仍是 **Denial**，**请勿运行 `setup_window_targeting`**；
- 未授权进程（如 `busctl`）直接调用 `ListWindows` 会被 `AccessDenied` 拒绝。

## 更新与卸载

- **更新**：在 Denial **Settings → Plugins** 中更新，或运行 `denial-plugins apply --update`。
- **卸载**：在 Denial **Settings → Plugins** 中关闭并 Apply，或运行：
  ```bash
  denial-plugins remove computer_use_linux_denial
  denial-plugins apply
  ```

## 安全与架构边界

- **D-Bus 占名说明**：为兼容未修改的 `computer-use-linux`，本插件在同一个会话 D-Bus 连接上以 `DO_NOT_QUEUE` 申请 `dev.avifenesh.ComputerUseLinux.WindowControl` 与 `org.gnome.Shell`。若任一名称已被占用（例如真实的 GNOME Shell），插件立即回滚退出，绝不抢占。它不实现完整 GNOME Shell，也不对外监听网络端口。
- **调用方限制与锁屏保护**：所有窗口变更命令在锁屏或 Shell 浮层接管键盘时均拒绝执行；默认仅响应同用户的 `computer-use-linux*` 可执行文件。
- **多屏混合缩放**：当多个启用的显示器缩放比不一致时，为避免猜错坐标，窗口几何返回 `null` 并保守拒绝 `MoveWindow` / `ResizeWindow`。
- **活动指示器**：当前 `ShowIndicator` / `HideIndicator` / `GetIndicatorState` 返回兼容的未启用状态，不在桌面绘制额外视觉浮层。

详细架构见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)，本地开发与测试见 [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)。

## 许可证、商标与第三方声明

- **许可证**：本仓库原创源码采用 **GNU General Public License v3.0 or later（`GPL-3.0-or-later`）** 开源发布，完整文本见 [LICENSE](LICENSE)（与 Denial SDK 及官方插件集合保持一致）。
- **商标声明**：Denial™ and the Denial logo are trademarks of Doctor Logix. This is an independent community project and is not affiliated with, sponsored by, or endorsed by the Denial project.
- **第三方依赖与接口**：见 [THIRD_PARTY.md](THIRD_PARTY.md) 及 [LICENSES/computer-use-linux-MIT.txt](LICENSES/computer-use-linux-MIT.txt)。
