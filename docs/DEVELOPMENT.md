# 开发与验证指南

## 目录结构

```text
.
├── plugins.yaml                          # Denial Plugin Manager 目录入口
├── Makefile                              # 常用本地检查与应用命令
├── plugins/
│   └── computer_use_linux_denial/
│       ├── analysis_options.yaml         # 严格静态分析规则
│       ├── pubspec.yaml                  # 插件元数据与 SDK 约束
│       ├── lib/
│       │   ├── computer_use_linux_denial.dart
│       │   └── src/
│       └── test/
└── docs/
```

## 1. 准备本机 Denial 构建工具链

确保已安装与当前 Denial 版本匹配的 `denial-plugin-manager`，并执行一次：

```bash
denial-plugins prepare
```

运行本地完整检查（自动读取 `~/.local/state/denial/plugins/configuration.json` 生成临时 `pubspec_overrides.yaml`，该文件已被 `.gitignore` 忽略）：

```bash
make check
```

包含：
- `dart format --output=none --set-exit-if-changed lib test`
- `dart analyze --fatal-infos lib test`
- 4 组共 80 项纯 Dart 单元测试（`caller_policy_test.dart`、`control_client_test.dart`、`dbus_service_test.dart`、`window_protocol_test.dart`）

## 2. 本地热编译并激活测试

```bash
make apply
```

`make apply` 会先删除本机开发用的 `pubspec_overrides.yaml`（确保与最终用户通过 Git 安装时的构建输入一致），再执行 `denial-plugins add` 和 `denial-plugins apply`。

## 3. 现场验证清单

在 Denial 图形会话中验证：

```bash
# 1. 确认插件运行中，且两个 D-Bus 名称均直接由 deniald 持有
denial-plugins status
busctl --user list | grep -E 'WindowControl|org\.gnome\.Shell'

# 2. 确认调用方校验生效（busctl 必须被 AccessDenied 拒绝）
busctl --user call dev.avifenesh.ComputerUseLinux.WindowControl \
  /dev/avifenesh/ComputerUseLinux/WindowControl \
  dev.avifenesh.ComputerUseLinux.WindowControl ListWindows

# 3. 确认 computer-use-linux 识别并读写正常
env -u NO_AT_BRIDGE computer-use-linux doctor
env -u NO_AT_BRIDGE computer-use-linux windows
env -u NO_AT_BRIDGE computer-use-linux screenshot
```

## 4. CI 说明

`.github/workflows/check.yml` 在无 Denial SDK 与无图形会话的 Ubuntu Runner 上运行：
- 校验全部 Dart 文件格式；
- 隔离测试全部 4 个纯 Dart 核心模块（`caller_policy`、`control_client`、`window_protocol`、`dbus_service`）的 `dart analyze --fatal-infos` 及全部单元测试。

Flutter/Denial SDK 层的编译与实机验证需在安装有匹配 Denial 构建套件的目标环境中运行 `make check` 和 `make apply`。
