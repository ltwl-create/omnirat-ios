import Foundation
import AVFoundation
import CoreLocation
import Combine
import UIKit

/// 后台保活 (非越狱可用):
/// 1) 静音音频循环 (UIBackgroundModes: audio): App 退到后台/锁屏后继续运行, C2 长轮询不断。
/// 2) 显著位置变化监听 (UIBackgroundModes: location): App 被系统回收/手机重启后由系统在后台拉起。
/// 3) 20 秒看门狗: 音频被电话/Siri/路由切换打断后自动恢复播放。
@MainActor
final class KeepAlive: NSObject, ObservableObject {
    static let shared = KeepAlive()

    @Published private(set) var audioRunning = false
    @Published private(set) var locationMonitoring = false

    private var player: AVAudioPlayer?
    private var watchdog: Timer?
    private var observers: [NSObjectProtocol] = []
    private let loc = CLLocationManager()
    private var wanted = false

    override init() {
        super.init()
        loc.delegate = self
        loc.desiredAccuracy = kCLLocationAccuracyHundredMeters
        loc.pausesLocationUpdatesAutomatically = false
        loc.allowsBackgroundLocationUpdates = true
    }

    func start() {
        wanted = true
        startAudio()
        startLocation()
    }

    func stop() {
        wanted = false
        player?.stop()
        player = nil
        audioRunning = false
        watchdog?.invalidate()
        watchdog = nil
        loc.stopMonitoringSignificantLocationChanges()
        locationMonitoring = false
    }

    // MARK: - 静音音频保活

    private func makeSilentWav() -> Data {
        let rate = 8000, seconds = 1, dataSize = rate * seconds * 2
        var d = Data()
        func le32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); le32(UInt32(36 + dataSize))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); le32(16); le16(1); le16(1)
        le32(UInt32(rate)); le32(UInt32(rate * 2)); le16(2); le16(16)
        d.append(contentsOf: Array("data".utf8)); le32(UInt32(dataSize))
        d.append(Data(count: dataSize))
        return d
    }

    func startAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        if player == nil {
            if let p = try? AVAudioPlayer(data: makeSilentWav()) {
                p.numberOfLoops = -1
                p.prepareToPlay()
                player = p
            }
        }
        if let p = player {
            audioRunning = p.play()
        }
        installObservers()
        startWatchdog()
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) ?? 0
            if raw == AVAudioSession.InterruptionType.ended.rawValue {
                Task { @MainActor in self?.resumeAudio() }
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resumeAudio() }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.player = nil
                if self?.wanted == true { self?.startAudio() }
            }
        })
    }

    func resumeAudio() {
        guard wanted else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        if let p = player, !p.isPlaying { audioRunning = p.play() }
    }

    private func startWatchdog() {
        watchdog?.invalidate()
        let t = Timer(timeInterval: 20, repeats: true) { _ in
            Task { @MainActor in
                KeepAlive.shared.tick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    private func tick() {
        guard wanted else { return }
        if player == nil { startAudio(); return }
        if let p = player, !p.isPlaying {
            try? AVAudioSession.sharedInstance().setActive(true)
            audioRunning = p.play()
        }
    }

    // MARK: - 显著位置变化 (被系统回收/重启后后台拉起)

    func startLocation() {
        loc.allowsBackgroundLocationUpdates = true
        let s = loc.authorizationStatus
        if s == .notDetermined {
            loc.requestAlwaysAuthorization()
            return
        }
        if s == .authorizedAlways {
            loc.startMonitoringSignificantLocationChanges()
            locationMonitoring = true
        } else if s == .authorizedWhenInUse {
            loc.startMonitoringSignificantLocationChanges()
            locationMonitoring = false
        } else {
            locationMonitoring = false
        }
    }
}

extension KeepAlive: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let s = manager.authorizationStatus
            if s == .authorizedAlways {
                manager.allowsBackgroundLocationUpdates = true
                manager.startMonitoringSignificantLocationChanges()
                self.locationMonitoring = true
            } else if s == .authorizedWhenInUse {
                manager.startMonitoringSignificantLocationChanges()
                self.locationMonitoring = false
            } else if s == .denied || s == .restricted {
                self.locationMonitoring = false
            }
            if s == .authorizedAlways || s == .authorizedWhenInUse {
                Agent.shared.autoStart()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            self.locationMonitoring = true
            Agent.shared.autoStart()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
