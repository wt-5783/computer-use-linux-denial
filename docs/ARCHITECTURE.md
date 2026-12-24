# 架构说明

## 总体设计

`computer_use_linux_denial` 是一个完全运行在 Denial Flutter Shell 进程内的标准插件，不依赖外部守护进程：

```text
computer-use-linux (MCP / CLI)
  │  Session D-Bus (dev.avifenesh.ComputerUseLinux.WindowControl)
  ▼
WindowControlDBusServer (plugins/computer_use_linux_denial/lib/src/dbus_service.dart)
  ├─ Caller verification (caller_policy.dart: UID + /proc/<pid>/exe prefix)
  ├─ Bounded concurrency (max 8 in-flight, serialized mutations)
  ▼
DenialWindowController (lib/src/window_controller.dart)
  ├─ In-process Denial SDK providers:
  │    shellControllerProvider, displayLayoutProvider, denialBridgeProvider
  ├─ Async Unix control socket (control_client.dart -> $DENIAL_SOCKET):
  │    windows.get (real PID, X11/Wayland client_type, cold-reload focus)
  │    ui.get      (authoritative locked / shell_captures_keyboard state)
  └─ Pure protocol & geometry engine (window_protocol.dart):
       bounds, buffer_bounds, on_active_workspace, monitor layout, validation
```

## 模块职责

| 文件 | 依赖边界 | 职责 |
| --- | --- | --- |
| `lib/computer_use_linux_denial.dart` | Denial SDK + Flutter | `@Plugin()` 入口；声明 `@Provides(ShellSurface)` 与 `@Provides(ShellSettingsPage)`，响应设置动态启停 D-Bus 服务 |
| `lib/src/settings.dart` | Denial SDK | 定义持久化 `SwitchOption` 与设置页行项 |
| `lib/src/window_controller.dart` | Denial SDK + Riverpod | 订阅 `windowActivations`、采集窗口/输出快照、执行 `focusWindow` / `switchWorkspace` / `placeWindow` + `configureWindow(exact: true)` 回退 |
| `lib/src/dbus_service.dart` | 纯 Dart + `package:dbus` | 导出 8 个 D-Bus 方法与 Introspection 元数据、管理 `org.gnome.Shell` 与 `WindowControl` 同连接 `DO_NOT_QUEUE` 生命周期 |
| `lib/src/caller_policy.dart` | 纯 Dart (`dart:io`) | 校验调用方同 UID、`/proc/<pid>/exe` 文件名前缀（兼容升级中的 ` (deleted)` 后缀）与读取时进程 UID 一致性 |
| `lib/src/control_client.dart` | 纯 Dart (`dart:io`) | 有超时（2s）、有长度上限（4 MiB）的异步 `deniald` control socket 客户端 |
| `lib/src/window_protocol.dart` | 纯 Dart | 逻辑坐标 ↔ 桌面像素换算、`buffer_bounds` 阴影投影、焦点判定、`on_active_workspace` 与范围校验 |

## 关键行为细节

1. **不抢占已有桌面**：启动时以 `DBusRequestNameFlag.doNotQueue` 请求 `org.gnome.Shell` 和 `dev.avifenesh.ComputerUseLinux.WindowControl`。只要任一名称已被占用，立即回滚释放并关闭连接。
2. **坐标与 `buffer_bounds`**：
   - `bounds` 由 `DenialWindow.geometry` 按统一输出缩放比换算为桌面整数像素（半进位远离零）。
   - `buffer_bounds` 将 `presentationCoordinateRect` 相对于 `contentCoordinateRect` 投影到 `geometry` 场景坐标，供 `computer-use-linux 0.7.73+` 在带客户端阴影（CSD）的 Wayland 窗口下精确对齐 AT-SPI 坐标原点。
   - 多显示器存在不同缩放比时，拒绝猜测，返回 `bounds: null` 并拒绝 `MoveWindow` / `ResizeWindow`。
3. **自由布局与滚动/平铺布局兼容**：
   - `MoveWindow` / `ResizeWindow` 先调用 Denial 0.7.6+ 的 `DenialBridge.placeWindow(window, DenialWindowPlace.free(rect))` 获取合成器直接确认结果；
   - 当用户使用滚动（`scrolling`）或平铺布局导致 `placeWindow` 返回 `refused` 时，自动回退到 `configureWindow(window, rect, exact: true)` 并轮询回读确认几何生效（上限 1.5s，容差 2 逻辑像素）。
4. **冷重载焦点兜底**：插件热加载后首次收到 `windowActivations` 之前，焦点回退读取 `deniald` `windows.get` 的 `focused` 标记，同时严格校验窗口未最小化、位于当前工作区且未被锁屏/浮层遮挡。
