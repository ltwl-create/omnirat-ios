import Foundation
import UIKit
import Contacts
import CoreLocation

final class OneShotLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var cont: CheckedContinuation<CLLocation?, Never>?

    func get() async -> CLLocation? {
        await withCheckedContinuation { (c: CheckedContinuation<CLLocation?, Never>) in
            cont = c
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            let status = manager.authorizationStatus
            if status == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else if status == .authorizedWhenInUse || status == .authorizedAlways {
                manager.requestLocation()
            } else {
                finish(nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                self?.finish(self?.manager.location)
            }
        }
    }

    private func finish(_ loc: CLLocation?) {
        guard let c = cont else { return }
        cont = nil
        c.resume(returning: loc)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.requestLocation()
        } else if status == .denied || status == .restricted {
            finish(nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(manager.location)
    }
}

@MainActor
enum Ops {
    static let version = "1.0.2"

    static let caps = [
        "ping", "device.info", "clipboard.get", "clipboard.set", "contacts.list",
        "location.get", "files.list", "files.get", "files.put", "apps.list",
    ]

    private static func ok(_ text: String) -> [String: Any] { ["ok": true, "output": text] }
    private static func fail(_ text: String) -> [String: Any] { ["ok": false, "error": text] }

    static func json(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj,
                                                     options: [.prettyPrinted, .sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return String(describing: obj) }
        return s
    }

    static func deviceSummary() -> [String: Any] {
        let d = UIDevice.current
        return [
            "name": d.name, "model": d.model,
            "os_version": d.systemName + " " + d.systemVersion,
            "arch": "arm64e", "agent_version": version,
        ]
    }

    static func telemetry() -> [String: Any] {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return [
            "battery": level < 0 ? -1 : Int(level * 100),
            "network": "unknown", "foreground": "omniagent",
        ]
    }

    static func execute(op: String, args: [String: Any]) async -> [String: Any] {
        switch op {
        case "ping":
            return ok("pong")
        case "device.info":
            var o = deviceSummary()
            o["platform"] = "ios"
            return ok(json(o))
        case "clipboard.get":
            return ok(UIPasteboard.general.string ?? "")
        case "clipboard.set":
            let text = args["text"] as? String ?? ""
            UIPasteboard.general.string = text
            return ok("ok: 剪贴板已更新 (\(text.count) 字符)")
        case "contacts.list":
            return await contacts()
        case "location.get":
            return await location()
        case "files.list":
            return filesList(args["path"] as? String ?? ".")
        case "files.get":
            return filesGet(args["path"] as? String ?? "")
        case "files.put":
            return filesPut(args["path"] as? String ?? "",
                            args["content"] as? String ?? "",
                            args["encoding"] as? String ?? "utf8")
        case "apps.list":
            return ok(json(systemApps))
        default:
            return fail("iOS 沙箱不支持该指令: \(op) (模拟器 / Web 控制台支持全部 18 种)")
        }
    }

    // ---------------------------------------------------------------- 通讯录 / 定位
    private static func contacts() async -> [String: Any] {
        let store = CNContactStore()
        do {
            let granted = try await store.requestAccess(for: .contacts)
            if !granted { return fail("缺少通讯录权限") }
            var out: [[String: String]] = []
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
            ]
            let req = CNContactFetchRequest(keysToFetch: keys)
            try store.enumerateContacts(with: req) { c, _ in
                let name = c.familyName + c.givenName
                for p in c.phoneNumbers {
                    out.append(["name": name, "phone": p.value.stringValue])
                }
            }
            return ok(json(out))
        } catch {
            return fail(error.localizedDescription)
        }
    }

    private static func location() async -> [String: Any] {
        let shot = OneShotLocation()
        guard let loc = await shot.get() else { return fail("暂无定位 (需要定位权限)") }
        let stamp = ISO8601DateFormatter().string(from: loc.timestamp)
        return ok(json([
            "provider": "gps", "lat": loc.coordinate.latitude, "lon": loc.coordinate.longitude,
            "accuracy_m": loc.horizontalAccuracy, "time": stamp,
        ]))
    }

    // ---------------------------------------------------------------- 沙箱文件
    private static func root() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL
    }

    private static func resolve(_ rel: String) -> URL? {
        let r = root()
        let u = r.appendingPathComponent(rel.isEmpty ? "." : rel).standardizedFileURL
        if u.path != r.path && !u.path.hasPrefix(r.path + "/") { return nil }
        return u
    }

    private static func filesList(_ path: String) -> [String: Any] {
        guard let dir = resolve(path) else { return fail("路径越界: " + path) }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else {
            return fail("目录不存在: " + path)
        }
        let base = root().path
        var out: [[String: Any]] = []
        for u in items {
            let vals = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isDir = vals?.isDirectory ?? false
            var rel = u.standardizedFileURL.path
            if rel.hasPrefix(base + "/") { rel.removeFirst(base.count + 1) }
            out.append([
                "name": u.lastPathComponent, "path": rel,
                "type": isDir ? "dir" : "file", "size": isDir ? 0 : (vals?.fileSize ?? 0),
            ])
        }
        return ok(json(out))
    }

    private static func filesGet(_ path: String) -> [String: Any] {
        guard let u = resolve(path) else { return fail("路径越界: " + path) }
        guard let data = try? Data(contentsOf: u) else { return fail("文件不存在: " + path) }
        var payload: [String: Any] = ["path": path, "size": data.count]
        if let text = String(data: data, encoding: .utf8) {
            payload["encoding"] = "utf8"
            payload["content"] = text
        } else {
            payload["encoding"] = "base64"
            payload["content"] = data.base64EncodedString()
        }
        return ok(json(payload))
    }

    private static func filesPut(_ path: String, _ content: String, _ encoding: String) -> [String: Any] {
        guard !path.isEmpty else { return fail("缺少参数 path") }
        guard let u = resolve(path) else { return fail("路径越界: " + path) }
        let data: Data
        if encoding == "base64" {
            data = Data(base64Encoded: content) ?? Data()
        } else {
            data = content.data(using: .utf8) ?? Data()
        }
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: u)
            return ok("\(data.count) 字节已写入 \(path)")
        } catch {
            return fail(error.localizedDescription)
        }
    }

    private static let systemApps: [[String: String]] = [
        ["name": "Safari 浏览器", "package": "com.apple.mobilesafari"],
        ["name": "地图", "package": "com.apple.Maps"],
        ["name": "照片", "package": "com.apple.mobileslideshow"],
        ["name": "文件", "package": "com.apple.DocumentsApp"],
        ["name": "设置", "package": "com.apple.Preferences"],
        ["name": "App Store", "package": "com.apple.AppStore"],
    ]
}
