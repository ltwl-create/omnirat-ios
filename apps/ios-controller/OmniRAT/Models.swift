import Foundation

enum PlatformMeta {
    static let order = ["android", "ios", "harmony"]

    static func label(_ platform: String) -> String {
        switch platform {
        case "android": return "Android"
        case "ios": return "iOS / 苹果"
        case "harmony": return "HarmonyOS / 鸿蒙"
        default: return platform
        }
    }
}

struct AnyJSON: Decodable {
    let display: String

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            display = s
        } else if let b = try? c.decode(Bool.self) {
            display = b ? "是" : "否"
        } else if let d = try? c.decode(Double.self) {
            display = d == d.rounded() ? String(Int(d)) : String(d)
        } else if c.decodeNil() {
            display = "-"
        } else {
            display = "…"
        }
    }
}

struct Device: Identifiable, Decodable {
    let id: String
    let platform: String
    let name: String
    let model: String
    let osVersion: String
    let online: Bool
    let sessions: Int
    let lastSeenText: String?
    let telemetry: [String: AnyJSON]?

    var platformLabel: String { PlatformMeta.label(platform) }
    var batteryText: String {
        guard let b = telemetry?["battery"]?.display else { return "-" }
        return b + "%"
    }
    var networkText: String {
        let net = telemetry?["network"]?.display ?? "-"
        if let carrier = telemetry?["carrier"]?.display, !carrier.isEmpty {
            return net + " · " + carrier
        }
        return net
    }
    var foreground: String { telemetry?["foreground"]?.display ?? "-" }
}

struct CommandResult: Decodable {
    let id: String
    let op: String
    let status: String
    let ok: Bool?
    let output: String?
    let dataB64: String?
    let mime: String?
    let error: String?
}

struct Campaign: Decodable, Identifiable {
    let id: String
    let platform: String
    let stage: String
    let status: String
}

struct Target: Decodable {
    let id: String
    let platform: String
    let online: Bool
    let infected: Bool
}

struct DevicesResponse: Decodable { let devices: [Device] }
struct CampaignsResponse: Decodable { let campaigns: [Campaign] }
struct TargetsResponse: Decodable { let targets: [Target] }
struct ExecResponse: Decodable { let command: CommandResult }
