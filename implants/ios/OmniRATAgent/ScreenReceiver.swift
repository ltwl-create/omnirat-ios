import Foundation
import Network

/// 接收 ReplayKit 广播扩展发来的整屏 JPEG (127.0.0.1:17879, 4 字节大端长度 + JPEG)。
final class ScreenReceiver {
    static let shared = ScreenReceiver()
    static let port: UInt16 = 17879

    private var listener: NWListener?
    private let q = DispatchQueue(label: "com.omnirat.screen.recv")
    private var latest: Data?
    private var latestAt: Date = .distantPast
    private var lastSize: (Int, Int) = (0, 0)

    func start() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let p = NWEndpoint.Port(rawValue: ScreenReceiver.port) else { return }
            let l = try NWListener(using: params, on: p)
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.start(queue: q)
            listener = l
        } catch {}
    }

    func freshFrame(maxAge: TimeInterval = 5.0) -> (Data, TimeInterval)? {
        var r: (Data, TimeInterval)?
        q.sync {
            if let d = latest {
                let age = Date().timeIntervalSince(latestAt)
                if age <= maxAge { r = (d, max(0, age)) }
            }
        }
        return r
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: q)
        readLen(c)
    }

    private func readLen(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, err in
            guard let self = self, err == nil, let d = data, d.count == 4 else { return }
            let b = [UInt8](d)
            let len = Int(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
            guard len > 100, len < 12_000_000 else { return }
            self.readBody(c, len)
        }
    }

    private func readBody(_ c: NWConnection, _ len: Int) {
        c.receive(minimumIncompleteLength: len, maximumLength: len) { [weak self] data, _, _, err in
            guard let self = self, err == nil, let d = data, d.count == len else { return }
            self.latest = d
            self.latestAt = Date()
            self.readLen(c)
        }
    }
}
