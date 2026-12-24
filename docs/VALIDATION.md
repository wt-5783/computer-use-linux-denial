# 验证记录

## 2026-11-13：补齐无 AT-SPI 的原生终端 Unicode

- 阅读并核对运行版 Denial `3f08a93ec42b9851ebdd73039def1ff12a639858` 的架构、text-input-v3、公开 SDK 及安全/插件设计。采用已存在的 `sendKeyboardText` → Rust broker → `commit_string`/`done` 路径；不是新增或伪装 RemoteDesktop portal，不借用剪贴板，不修改 virtual-keyboard 授权规则。
- 在独立插件增加有边界的 Unicode 请求，绑定窗口焦点 revision、全局 seat 文本状态、内容类型和一次性请求标识；密码/PIN/敏感 hint、锁屏/overlay、过期请求、重复请求均拒绝。SDK 状态没有窗口资源 ID，不能按事件先后虚构归属。
- 实测发现原生 wire 的单字符串硬上限为 **4096 UTF-8 字节**。9 KiB 测试被底层丢弃，已在 Python 与插件两侧投递前拒绝超限；不把 SDK void 发送函数当作应用确认，receipt 仍标记 verified=false。
- 最终激活候选 `1794576619456200-238727`；plugin_healthy=true，映射库和候选相符，compositor PID 927 未变化。未修改 Rust、SDK 或原版两处 npm 安装，原有插件选择保留。
- **62 项 Python 测试、23 项纯 Dart 策略检查通过，Dart analyze 无问题。**
- **33 项现场功能检查通过**：三个独立连接分别使用 Pi 原生 MCP 客户端及 ZCode/Codex 实际配置；无 AT-SPI 的临时原生 Kitty 精确接收到中文、Emoji、阿拉伯文、希腊文、组合音符、字面转义样式文本及约 3.9 KiB 中文；ASCII/Rime 恢复、过期焦点/serial/内容类型、关闭窗口、NUL、超限和重复请求拒绝、原 AT-SPI 设值路径均通过。临时程序以 raw PTY 逐字节记录，不执行 shell 命令。
- 本会话 **Pi 原生 type_text 工具也直接输入并精确回读中文/Emoji**，不仅测试新建 MCP 连接。
- 这消除了“原生 Kitty 没有 AT-SPI 就不能自动输入中文”的旧边界。Xwayland/没有原生文本端点且无 AT-SPI 的应用仍安全拒绝；不宣称任意应用、编辑器和模式均支持。

设计依据见 [NATIVE_TEXT_INPUT.md](NATIVE_TEXT_INPUT.md)。原始调用、应用读回、失败发现过程、构建及备份保留在本机私有 `reports/native-text-20261113-210441/`；结束后关闭临时窗口与诊断连接，无截图视觉 QA。

## 2026-11-13：官方 0.7.53 升级与输入兼容（下面为补齐前记录）

- Pi 独立 npm 包、ZCode/Codex 共用的全局 npm 包均升级到 0.7.53。两处各 14 个 npm 发布文件与官方 tarball 逐字节相同；每处 3 个执行文件与官方 SHA-256 校验后的 ARM64 release 文件相同。没有修改原包、Denial compositor 或 SDK。
- 复现 npm 12 拦截 postinstall；仅在 Pi 扩展安装目录批准 `@agent-sh/computer-use-linux` 安装脚本。提前通过原版安装器放置已验证二进制，避免首次调用才静默下载。
- 按 Pi 原生 MCP 客户端及 ZCode、Codex 的实际 command/args 分别启动三个独立 0.7.53 连接，版本和完整工具目录校验成功。每路 24 项、共 72 项检查通过：树、分页、应用/窗口枚举、准确焦点、移动/缩放、裁剪截图、语义点击、AT-SPI 动作、文本/数值设值、相对坐标、组合键、Unicode 输入/Enter、校准点击、右键、双击、拖拽和双向滚动、旧 snapshot 拒绝、截图后 readiness。输入、按钮、拖拽和滚动另由临时应用回读确认，并非只检查工具返回成功。
- 本会话中的 Pi 原生工具也实测了中文/Unicode 输入和 include_tree 回读。当前已启动的旧客户端仍需 `/reload` / 重连才能换成新版本；没有中断用户现有宿主。
- 另验证文件截图、拒绝覆盖已有文件、同调用动作后截图及树；三路各验证无 shell 的临时终端 ASCII 精确输入、Rime 模式恢复，以及无 AT-SPI 的中文请求拒绝且不注入任何字符。
- 发现并修复两个此前未通过真实输入回读暴露的问题：Denial 拒绝普通 wtype 客户端但系统 wtype 返回 0；物理 ASCII 经 Rime 被转换。修复位于外部 shim，剪贴板保持不动，系统 wtype 及其他调用者不变。
- 原 40 项测试及新增 17 项输入测试共 57 项通过。新测试覆盖调用者隔离、npm 退休进程、Unicode/选区、输入长度/NUL、焦点变化、未确认写入不重放、IME 恢复及失败拒绝。
- 运行时 AT-SPI 一次性启用，保存的 toolkit-accessibility 本来就为 true；没有启动常驻 guard。已经运行的 Electron 应用仍可能需要重启并加 `--force-renderer-accessibility`。没有无障碍可编辑接口的终端中文目前不支持；多屏/混合缩放仍未实测，不声称“全功能完美”。

详细 MCP 调用、截图、应用回读与备份位于本机私有 `reports/update-20261113-165950/`，不纳入 Git。测试窗口和新建诊断 MCP 进程在结束后关闭。

## 2026-11-12：原生窗口适配基线

验证日期：2026-11-12，Asia/Singapore。单屏 Arch Linux ARM / Denial / Wayland，显示模式 3048×2032，比例 1.75。MCP 包版本 `@agent-sh/computer-use-linux` 0.7.49；插件使用本机匹配的 Flutter 3.47.5 / Dart 3.13.4 SDK 编译。

## 原生路径

| 项目 | 结果 |
| --- | --- |
| 连续焦点查询 | 100 次约 0.167 秒，平均约 1.67ms；激活计数与全部窗口几何不变 |
| 全屏焦点查询 | 连续 20 次精确焦点正确，边界不变，无最大化探测 |
| 空工作区 | 切到空工作区后返回没有聚焦窗口，随后恢复原窗口 |
| MCP 调整大小 | 请求 1050×700 桌面像素，原生回读 600×400 逻辑像素，MCP 回读 1050×700；GTK 应用侧尺寸同步变化 |
| MCP 移动 | 请求 (350,210)，原生回读 (200,120) 逻辑坐标，MCP 回读 (350,210) |
| 最大化后调整大小 | 先确认测试窗口已最大化，再调用 MCP resize，回读目标尺寸正确 |
| 最小化恢复 | MCP hidden=true；直接激活后 hidden=false、exact_window_focused=true，无遍历其他窗口 |
| 跨工作区激活 | 直接激活其他工作区窗口，目标工作区与精确焦点回读一致 |
| 同标题双窗口 | 两个原生 GTK 测试窗口标题和内容相同，使用不同 ID 分别准确激活 |
| 原版 MCP 接入 | 自动选择 D-Bus 兼容接口；实际操作由 Denial 插件确认 |
| daemon 重启 | 原生焦点与激活计数不变，两个服务 active/enabled |
| 插件部署 | 插件健康，活动 libapp.so 与编译候选一致，compositor 未重启 |
| npm 完整性 | 两处 npm 安装的全部 npm/bin 可执行文件 SHA-256 均未变化 |
| 枚举性能 | 完整 MCP CLI windows 约 0.175 秒，niri CLI windows 约 0.093 秒 |

底层查询计时不包括 MCP 宿主与进程启动开销，且这些数字来自指定硬件和窗口数量，不作为其他设备的性能保证。

临时测试窗口已退出。原始运行日志、窗口标题、进程信息、候选目录、用户路径和本机备份保留在本机，没有纳入 Git 仓库。

## 自动检查

```bash
make check
```

40 项单元测试覆盖焦点事件与失效、原生服务缺失时不探测、空工作区、锁定、最小化、坐标换算、无效目标、混合缩放拒绝、协议兼容、状态原子写入及旧式匹配算法。

CI 只编译 C 辅助程序并运行不依赖图形会话的 Python 单元测试，不启动插件或操作桌面。Dart 插件必须使用目标 Denial 提供的匹配 SDK 在本机构建；CI 不声称验证了该原生集成。

## 尚未覆盖

多显示器、混合缩放、热插拔和旋转尚无真实硬件验证。插件首次收到原生激活事件前可返回未知，查询不会为此改变窗口。更多运行约束见 [README](../README.md#明确边界)。
