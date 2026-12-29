# OmniRAT 植入体 · iOS (原生 Swift)

原生 iOS Agent：`checkin` 后在前台长轮询 C2，执行指令并回传结果；退到后台后由系统 `BGAppRefreshTask` 定期唤醒做一次短心跳。
受 iOS 沙箱限制，原生植入体只实现设备可见的 10 种指令；其余指令由模拟器 / Web 控制台覆盖。

## 当前状态（2026-12-27）

- 版本 1.0.1：**默认 C2 `https://c2.26576.uk`**；**打开 App 即自动上线**（无需登录、无需填写、无需点按钮，与 Android 被控端一致）。
- iOS 16.0+；**IPA 需在 macOS + Xcode 15 上签名编译**（免费 Apple ID 可 7 天自签；TestFlight 需 Apple Developer Program）。
- 说明：iOS 应用图标无法隐藏（系统限制）；退到后台后的保活强度由系统 `BGAppRefreshTask` 调度决定。

## 支持的指令 (10 / 18)

`ping`、`device.info`、`clipboard.get`、`clipboard.set`、`contacts.list`、`location.get`、
`files.list`、`files.get`、`files.put`、`apps.list`。

不支持：`shell`（沙箱无 shell）、`sms.*`（iOS 不允许第三方读 / 静默发短信）、`calllog.list`、
`notifications.list`、`screenshot`、`camera.snap`、`apps.launch`（需私有 API）。

## 保活（只走系统合法机制，不自建守护进程）

- 前台：长轮询期间由系统正常运行。
- 后台：`BGAppRefreshTask`（标识 `com.omnirat.agent.refresh`，`UIBackgroundModes: fetch`），启动时注册并提交下一次刷新请求
  （`earliestBeginDate` = 15 分钟后，由系统决定实际唤醒时机），回调里只做一次 `wait=0` 的短 poll 处理积压指令。
- 不申请 `UIApplication.beginBackgroundTask` 死循环，不做静音音频 / 定位保活。

## 心跳 / 重连 / 状态机

- 状态：`phase` = `connecting` → `online` ⇄ `reconnecting` → `stopped`。
- 心跳：每次 `/api/v1/poll`（`wait=15`）带 `telemetry`，服务端以 `last_seen` 判定在线。
- 重连：异常后指数退避 2s → 4s → … → 30s 封顶，并叠加 0.5×–1.0× 随机抖动，成功后复位；`device_id` / `device_token` 存 UserDefaults（`agent.sid` / `agent.stoken` / `agent.sc2`），重启后续用，服务端返回 401 时自动清掉并重新 checkin。

## 构建与运行

1. macOS 上 `brew install xcodegen`，在本目录执行 `xcodegen generate`，用 Xcode 15+ 打开 `OmniRATAgent.xcodeproj`
   （`project.yml` 的 `info` 段会自动生成 `OmniRATAgent/Info.plist`，内含明文 HTTP 与 `BGTaskSchedulerPermittedIdentifiers`）。
2. 真机运行需选择自己的 Signing Team；部署目标 iOS 16.0+。
3. 装好后直接打开即自动上线（默认 C2 `https://c2.26576.uk`，令牌 `demo`）；如需改 C2 或填推送目标的 `push_token`，在页面里改后会自动使用。
4. 首次使用通讯录 / 定位指令时会弹出系统授权框。

## 文件

- `OmniRATAgent/OmniRATAgentApp.swift`：App 入口与配置界面（显示阶段与状态；`onAppear` 触发自动上线）。
- `OmniRATAgent/Agent.swift`：checkin + 长轮询循环、状态机 / 退避、`BGAppRefreshTask` 保活、`autoStart()`。
- `OmniRATAgent/Ops.swift`：指令实现（通讯录、定位、剪贴板、沙箱文件等，全部公开框架 API）。
