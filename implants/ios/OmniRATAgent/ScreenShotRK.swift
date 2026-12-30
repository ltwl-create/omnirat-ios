import Foundation
import UIKit
import ReplayKit
import CoreImage
import CoreMedia

/// 截屏辅助: ① 裁掉顶部状态栏 (去掉 iOS 状态栏左上角的绿色/红色录屏标记) ② 不依赖「屏幕直播」开关的 ReplayKit 应用内整屏抓帧。
enum ShotUtil {
    /// 顶部状态栏高度 (刘海屏 ~54pt, 非刘海屏 ~20pt) 换算成该图的像素高度
    static func statusBarHeightPx(width: CGFloat, height: CGFloat) -> CGFloat {
        let notched = height / max(width, 1) >= 1.95
        let pt: CGFloat = notched ? 54 : 20
        let baseWidth: CGFloat = notched ? 390 : 375
        return min(height * 0.3, (pt * width / baseWidth).rounded())
    }

    /// 裁掉图像顶部状态栏 (宽度不变)
    static func cropStatusBar(_ img: UIImage) -> UIImage {
        guard let cg = img.cgImage else { return img }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let top = statusBarHeightPx(width: w, height: h)
        guard top > 0, let cropped = cg.cropping(to: CGRect(x: 0, y: top, width: w, height: h - top)) else { return img }
        return UIImage(cgImage: cropped, scale: img.scale, orientation: img.imageOrientation)
    }

    private static let ciCtx = CIContext(options: [.useSoftwareRenderer: false])

    /// ReplayKit 视频帧 (CMSampleBuffer) → UIImage (已按录制方向摆正)
    static func image(from sampleBuffer: CMSampleBuffer) -> UIImage? {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }
        var ci = CIImage(cvPixelBuffer: pb)
        if let num = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
           let o = CGImagePropertyOrientation(rawValue: UInt32(num.intValue)) {
            ci = ci.oriented(o)
        }
        guard let cg = ciCtx.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// 未开启「屏幕直播」时, 用 ReplayKit 应用内采集 (RPScreenRecorder.startCapture) 自动抓一帧整屏, 抓完立即 stopCapture。
final class ReplayKitShot {
    static let shared = ReplayKitShot()

    static func grab(maxWait: TimeInterval = 2.5) async -> UIImage? {
        await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let img = ReplayKitShot.shared.grabSync(maxWait: maxWait)
                cont.resume(returning: img)
            }
        }
    }

    private func grabSync(maxWait: TimeInterval) -> UIImage? {
        let rec = RPScreenRecorder.shared()
        guard rec.isAvailable, !rec.isRecording else { return nil }
        rec.isMicrophoneEnabled = false
        rec.isCameraEnabled = false
        let lock = NSLock()
        var frame: UIImage?
        var finished = false
        let sem = DispatchSemaphore(value: 0)
        func finish() {
            lock.lock(); defer { lock.unlock() }
            if !finished { finished = true; sem.signal() }
        }
        DispatchQueue.main.async {
            rec.startCapture(handler: { sb, type, _ in
                guard type == .video else { return }
                lock.lock(); let have = frame != nil; lock.unlock()
                if have { return }
                if let img = ShotUtil.image(from: sb) {
                    lock.lock(); frame = img; lock.unlock()
                    finish()
                }
            }, completionHandler: { err in
                if err != nil { finish() }
            })
        }
        _ = sem.wait(timeout: .now() + maxWait)
        lock.lock(); let out = frame; lock.unlock()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            rec.stopCapture { _ in done.signal() }
        }
        _ = done.wait(timeout: .now() + 1.5)
        return out
    }
}
