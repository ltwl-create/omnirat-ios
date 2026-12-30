import Foundation
import AVFoundation
import UIKit

/// 单次拍照 (前置/后置), 不需要预览界面, 返回 JPEG 数据。
/// 必须 App 在前台 (iOS 后台禁止使用摄像头)。
final class CameraSnap: NSObject, AVCapturePhotoCaptureDelegate {
    static func permission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                AVCaptureDevice.requestAccess(for: .video) { ok in c.resume(returning: ok) }
            }
        default:
            return false
        }
    }

    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.omnirat.camera.serial")
    private let front: Bool
    private let lock = NSLock()
    private var cont: CheckedContinuation<Data?, Never>?
    private var finished = false
    private var captured = false
    var errorText = ""

    init(front: Bool) {
        self.front = front
        super.init()
    }

    func snap() async -> Data? {
        await withCheckedContinuation { (c: CheckedContinuation<Data?, Never>) in
            cont = c
            queue.async { [weak self] in self?.configureSession() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 12) { [weak self] in
                guard let self = self else { return }
                self.lock.lock()
                let done = self.finished
                let running = self.session.isRunning
                self.lock.unlock()
                if !done { self.fail("相机超时 (sessionRunning=\(running); 请让 App 保持前台且未被其它 App 占用摄像头)") }
            }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        let pos: AVCaptureDevice.Position = front ? .front : .back
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInDualCamera, .builtInTripleCamera, .builtInTrueDepthCamera],
            mediaType: .video, position: pos)
        let dev = discovery.devices.first
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: pos)
            ?? AVCaptureDevice.default(for: .video)
        guard let d = dev else {
            session.commitConfiguration()
            fail("没有可用摄像头 (\(front ? "前置" : "后置"))")
            return
        }
        do {
            let input = try AVCaptureDeviceInput(device: d)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                fail("无法添加摄像头输入")
                return
            }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            fail("打开摄像头失败: \(error.localizedDescription)")
            return
        }
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            fail("无法添加拍照输出")
            return
        }
        session.addOutput(output)
        if let conn = output.connection(with: .video), conn.isVideoOrientationSupported {
            conn.videoOrientation = .portrait
        }
        session.commitConfiguration()

        queue.async { [weak self] in
            guard let self = self else { return }
            self.session.startRunning()
            self.lock.lock()
            let running = self.session.isRunning
            self.lock.unlock()
            if !running {
                self.fail("摄像头无法启动 (请确认 App 在前台且摄像头未被占用)")
                return
            }
            self.lock.lock()
            let already = self.captured
            self.captured = true
            self.lock.unlock()
            if already { return }
            let settings: AVCapturePhotoSettings
            if self.output.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            settings.photoQualityPrioritization = .balanced
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let e = error {
            fail("处理照片失败: \(e.localizedDescription)")
            return
        }
        guard let d = photo.fileDataRepresentation(), !d.isEmpty else {
            fail("相机返回空照片数据")
            return
        }
        finish(d)
    }

    private func fail(_ msg: String) {
        lock.lock()
        if errorText.isEmpty { errorText = msg }
        lock.unlock()
        finish(nil)
    }

    private func finish(_ data: Data?) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        let c = cont
        cont = nil
        lock.unlock()
        queue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning { self.session.stopRunning() }
        }
        c?.resume(returning: data)
    }
}
