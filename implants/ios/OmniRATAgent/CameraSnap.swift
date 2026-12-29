import Foundation
import AVFoundation
import UIKit

/// 单次拍照 (前置/后置), 不需要预览界面, 返回 JPEG 数据。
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
    private let queue = DispatchQueue(label: "com.omnirat.camera")
    private let front: Bool
    private let lock = NSLock()
    private var cont: CheckedContinuation<Data?, Never>?
    private var finished = false

    init(front: Bool) {
        self.front = front
        super.init()
    }

    func snap() async -> Data? {
        await withCheckedContinuation { (c: CheckedContinuation<Data?, Never>) in
            cont = c
            queue.async { [weak self] in self?.configureAndFire() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) { [weak self] in
                self?.finish(nil)
            }
        }
    }

    private func configureAndFire() {
        session.beginConfiguration()
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        let pos: AVCaptureDevice.Position = front ? .front : .back
        let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: pos)
            ?? AVCaptureDevice.default(for: .video)
        guard let d = dev, let input = try? AVCaptureDeviceInput(device: d), session.canAddInput(input) else {
            finish(nil)
            return
        }
        session.addInput(input)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        session.startRunning()
        queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self else { return }
            let settings: AVCapturePhotoSettings
            if self.output.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if error != nil { finish(nil); return }
        finish(photo.fileDataRepresentation())
    }

    private func finish(_ data: Data?) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        let c = cont
        cont = nil
        lock.unlock()
        queue.async { [weak self] in self?.session.stopRunning() }
        c?.resume(returning: data)
    }
}
