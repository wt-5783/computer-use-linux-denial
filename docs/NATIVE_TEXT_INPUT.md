# 原生 Unicode 输入：设计依据与边界

## 为什么不是再安装 wtype 或伪装 KDE

原版 computer-use-linux 0.7.53 的 KDE 路径以“保存剪贴板 → 替换文本 → 粘贴快捷键 → 恢复”为事务，明确禁止不确定输入后换后端重放。GNOME 路径使用授权 portal 和可用时的 AT-SPI。它们说明 wtype 不是电脑控制的必需接口，但不意味着任何桌面可以冒充这两种后端。

Denial 的公开架构明确：Rust 持有 seat、窗口、焦点和文本端点；插件通过 SDK 请求能力，不复制 Wayland 资源所有权。普通 virtual-keyboard 只能归属于活动 input-method 客户端；本适配不修改这个规则。

进一步阅读发现 **现有 Denial 已有 Unicode 文本提交能力**。此前适配漏接了这条公开 API，并非需要新写整个 RemoteDesktop portal。

## 采用的路径

```text
原版 Pi / ZCode MCP / Codex MCP type_text
  → 原版调用的 wtype 命令
  → 仅对已知原版 MCP 父进程生效的外部 shim
  → 已有 AT-SPI 可编辑字段：保留精确回读路径
  → 否则 Unicode：同用户私有 socket → 独立 Denial 插件
  → 公共 SDK DenialBridge.sendKeyboardText
  → Rust 文本端点 broker
  → 原生 Wayland text-input-v3 commit_string / done
  → 应用自身的 UTF-8 / PTY 输入
```

ASCII 保留现有 ydotool 路径和 Fcitx5/Rime 模式恢复。不能把纯 ASCII 直接送到 `sendKeyboardText` 后声称是文本提交：运行版本的这个 API 对 ASCII 仍采用物理按键路径。

没有读取、替换或恢复剪贴板；没有 Klipper 模拟服务；没有改变原版 MCP 工具目录或 npm 文件；没有开放第三方 Wayland 虚拟键盘，也没有增加公共网络服务。

## 保护与返回语义

- 现有 socket 为当前用户私有，Python 验证 socket 类型、所有者和 SO_PEERCRED 的 deniald 身份。插件属于 Denial 文档定义的可信本地 shell 代码边界，不是一个新的沙箱或通用 portal 授权服务。
- 每次请求绑定原生窗口 ID、焦点 revision、SDK 文本状态的 activation serial 和内容类型；锁屏、shell overlay、焦点变化、legacy/inactive 端点均拒绝。
- SDK 报告的是**全局 seat 文本状态**，并不提供每窗口的文本资源 ID；不能根据两个事件流到达先后虚构所有权。本适配分别校验窗口焦点和全局端点状态。activation serial 也不应宣传成每次输入或每个编辑器都唯一的资源句柄。
- password/PIN purpose，以及 hidden-text/sensitive-data hint 拒绝。NUL、ESC 等控制字符拒绝；允许字面 tab/newline。
- 原生路径每次最多 4096 字节 UTF-8，与运行版本 wire.rs 的 MAX_STRING_BYTES 一致；更长内容需调用者明确拆分，不自动拆分后在不确定失败时重试。实测曾发现 9 KiB 文本被底层格式拒绝，已把检查提前到投递前，不能只按 Wayland 单消息上限估算。
- 插件串行处理变更；最近 256 个 request ID 禁止重复投递。回复丢失、超时或事后焦点不符，不换另一后端重放。
- SDK 的发送 API 返回 void，不提供应用消费确认。因此成功 receipt 是 `dispatched: true, verified: false`，不是精确内容确认。功能测试由无 shell 的临时接收程序逐字节核对；实际工作仍需回读目标应用。
- 并发用户操作仍非原子事务；这不是桌面独占锁。输入路由的 `wtype` 标签来自未修改的上游命令路由，不代表真实使用 virtual-keyboard。

## 仍不应承诺的范围

Xwayland 或没有启用 text-input-v3 的应用可能只有 legacy seat；没有 AT-SPI 时该类 Unicode 请求仍安全拒绝。不会擅自切换到会影响剪贴板历史的粘贴方法，也不会启用 Kitty 全局 remote control 来掩盖缺口。

这条实现补齐的是**原生文本端点可用但没有 AT-SPI 的应用**，其中包括本机 Kitty 的普通终端输入。不是对所有 GUI/TUI、编辑器、密码提示和应用自定义键盘模式的无限保证。

## 源码依据

以本机运行版本 `3f08a93ec42b9851ebdd73039def1ff12a639858` 和匹配 SDK 为准，而非把移动开发分支当作已安装能力：

- [Denial architecture / Input](https://github.com/denialwm/denial/blob/3f08a93ec42b9851ebdd73039def1ff12a639858/docs/architecture.md)
- [Wayland text-input-v3 设计](https://github.com/denialwm/denial/blob/3f08a93ec42b9851ebdd73039def1ff12a639858/docs/protocol/text-input-v3.md)
- [公开 SDK sendKeyboardText](https://github.com/denialwm/denial/blob/3f08a93ec42b9851ebdd73039def1ff12a639858/packages/denial_flutter_sdk/lib/src/platform/denial_bridge.dart)
- [原生 shell keyboard 路由](https://github.com/denialwm/denial/blob/3f08a93ec42b9851ebdd73039def1ff12a639858/compositor/src/bin/deniald/wayland_frontend/input.rs)：Unicode 进入 commit_shell_keyboard_text，ASCII 使用物理键；无文本端点时会退回物理键，所以适配必须先检查端点。
- [文本端点提交](https://github.com/denialwm/denial/blob/3f08a93ec42b9851ebdd73039def1ff12a639858/compositor/src/bin/deniald/wayland_frontend/text_input.rs)
- [可信插件边界](https://github.com/denialwm/denial/blob/3f08a93ec42b9851ebdd73039def1ff12a639858/SECURITY.md)
- [computer-use-linux KDE 事务实现](https://github.com/agent-sh/computer-use-linux/blob/v0.7.53/src/server.rs)：run_kde_clipboard_paste_text、replace_kde_clipboard、KdeClipboardPasteError。

## 检查

`make check` 运行普通 Python 测试；`make check-native-policy DART=/匹配的/dart` 直接测试插件使用的纯 Dart 策略，不构建调试引擎，也不操作桌面。功能接收测试和原始回读保留于本机私有 reports/。
