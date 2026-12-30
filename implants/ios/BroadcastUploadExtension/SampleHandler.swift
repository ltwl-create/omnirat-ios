import ReplayKit
import UIKit
import Network
import CoreImage

/// ReplayKit 广播上传扩展: 用户在控制中心/App 内开启「屏幕直播」后,
/// 扩展会拿到整屏 CMSampleBuffer; 这里每秒约 2 帧转成 JPEG, 通过本机 TCP 127.0.0.1:17879 发给主 App。
final class SampleHandler: RPBroadcastSampleHandler {
    private let queue = DispatchQueue(label: "com.omnirat.broadcast.send")
    private var conn: NWConnection?
    private let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
    private var last = CFAbsoluteTimeGetCurrent()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        queue.async { [weak self] in self?.connect() }
    }

    /// 顶部状态栏高度换算为像素 (刘海屏 ~54pt, 非刘海屏 ~20pt)
    private func statusBarHeightPx(width: CGFloat, height: CGFloat) -> CGFloat {
        let notched = height / max(width, 1) >= 1.95
        let pt: CGFloat = notched ? 54 : 20
        return min(height * 0.3, (pt * width / (notched ? 390 : 375)).rounded())
    }

    override func broadcastFinished() {
        queue.async { [weak self] in
            self?.conn?.cancel()
            self?.conn = nil
        }
    }

    private func connect() {
        conn?.cancel()
        let c = NWConnection(host: "127.0.0.1", port: 17879, using: .tcp)
        c.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .waiting, .cancelled:
                if self?.conn === c { self?.conn = nil }
            default:
                break
            }
        }
        conn = c
        c.start(queue: queue)
    }

    private func send(_ jpeg: Data) {
        guard let c = conn, c.state == .ready else {
            if conn == nil { connect() }
            return
        }
        var out = Data(capacity: jpeg.count + 4)
        var n = UInt32(jpeg.count).bigEndian
        withUnsafeBytes(of: &n) { out.append(contentsOf: $0) }
        out.append(jpeg)
        c.send(content: out, completion: .contentProcessed { [weak self] err in
            if err != nil { self?.conn = nil }
        })
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if now - last < 0.45 { return }
        last = now
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var ci = CIImage(cvPixelBuffer: pb)
        if let num = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
           let o = CGImagePropertyOrientation(rawValue: UInt32(num.intValue)) {
            ci = ci.oriented(o)
        }
        guard let cg = ciCtx.createCGImage(ci, from: ci.extent) else { return }
        let full = UIImage(cgImage: cg)
        let fw = full.size.width, fh = full.size.height
        guard fw > 1, fh > 1 else { return }
        // 裁掉顶部状态栏: 去掉左上角的绿色/红色录屏标记
        let topPx = statusBarHeightPx(width: fw, height: fh)
        let shot: UIImage = full.cgImage?.cropping(to: CGRect(x: 0, y: topPx, width: fw, height: fh - topPx)).map { UIImage(cgImage: $0) } ?? full
        let w = shot.size.width, h = shot.size.height
        let scale = min(1.0, 540.0 / w)
        let sz = CGSize(width: w * scale, height: h * scale)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let img = UIGraphicsImageRenderer(size: sz, format: fmt).image { _ in
            shot.draw(in: CGRect(origin: .zero, size: sz))
        }
        guard let jpeg = img.jpegData(compressionQuality: 0.6), !jpeg.isEmpty else { return }
        let data = jpeg
        queue.async { [weak self] in self?.send(data) }
    }
}
