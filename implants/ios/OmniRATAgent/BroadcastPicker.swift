import SwiftUI
import ReplayKit

/// 系统「开始屏幕直播」按钮 (ReplayKit 广播扩展选择器)。
struct BroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        v.preferredExtension = BroadcastPicker.extensionBundleId()
        v.showsMicrophoneButton = false
        return v
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}

    static func extensionBundleId() -> String? {
        if let dir = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for u in items where u.pathExtension == "appex" {
                if let b = Bundle(url: u), let id = b.bundleIdentifier { return id }
            }
        }
        return nil
    }
}
