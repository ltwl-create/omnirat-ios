# OmniRAT 控制端 · iOS (原生 SwiftUI)

原生 iPhone / iPad 控制 App：连接 OmniRAT C2，按 Android / iOS / 鸿蒙 分组查看被控设备，
一键投递零点击，执行快捷指令与 Shell，支持图片（截屏 / 拍照）与 JSON 结果展示。

## 当前状态（2026-12-27）

- 源码已改为生产配置：**默认 C2 `https://c2.26576.uk`**、**账号密码登录**（`POST /api/v1/login`，会话 Cookie 存 UserDefaults `omnirat.session`，7 天有效）、设置里退出登录；API Key 仍可填作回退。
- 与网页版 `https://console.26576.uk`、Android 控制端使用同一账号（`admin`）。
- iOS 16.0+（iPhone 8 及以后机型均可）。**IPA 需在 macOS + Xcode 15 上编译**（本机为 Windows，未产出 IPA）。

## 构建

1. 在 macOS 上 `brew install xcodegen`，然后在本目录执行 `xcodegen generate` 生成 `OmniRAT.xcodeproj`。
2. 用 Xcode 15+ 打开工程，选择模拟器或真机运行（真机需在 Signing 里选择自己的 Team；免费 Apple ID 也可 7 天自签）。
3. 归档：Product > Archive 上传 App Store Connect / TestFlight，或导出 Ad-hoc IPA 放到落地页 `dl/` 目录。
   - 已通过 `INFOPLIST_KEY_NSAppTransportSecurity_NSAllowsArbitraryLoads=YES` 允许 HTTP 明文连接局域网 / 本机 C2。

## 连接 C2

- 默认 `https://c2.26576.uk`（已内置）；换服务器时在登录页或设置里改 C2 地址后重新登录。
- 本地演示：`python -m server.c2 --host 0.0.0.0`，地址填 `http://<电脑局域网IP>:8765`，仍用账号密码登录（或填 API Key）。

## 代码结构

- `OmniRAT/OmniRATApp.swift`：App 入口。
- `OmniRAT/Models.swift`：`Device` / `CommandResult` / `Campaign` 等模型与平台元数据。
- `OmniRAT/ApiClient.swift`：`URLSession` async/await 客户端（`/api/v1/login`、`/api/v1/logout`、`/api/v1/devices`、`exec?wait=25`、`zeroclick/fire`），支持 Cookie 会话与 X-API-Key。
- `OmniRAT/ContentView.swift`：`AppModel`（登录/退出/刷新/执行）+ `LoginView` / 设备列表 / 零点击面板 / 设置 / 设备详情与结果视图。
