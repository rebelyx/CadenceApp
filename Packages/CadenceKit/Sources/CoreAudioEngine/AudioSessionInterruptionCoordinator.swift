import AVFoundation
import Foundation

/// AVAudioSession category/interruption/route-change plumbing shared by every concrete
/// `AudioEnginePlaying` implementation — extracted once a second engine (the chunked-streaming
/// one) needed the exact same handling the whole-file engine already had.
@MainActor
final class AudioSessionInterruptionCoordinator {
    private var wasPlayingBeforeInterruption = false
    private var notificationTokens: [NSObjectProtocol] = []
    private let isPlaying: () -> Bool
    private let pause: () -> Void
    private let resume: () -> Void

    init(isPlaying: @escaping () -> Bool, pause: @escaping () -> Void, resume: @escaping () -> Void) {
        self.isPlaying = isPlaying
        self.pause = pause
        self.resume = resume
        configureAudioSession()
        observeInterruptions()
        observeRouteChanges()
    }

    isolated deinit {
        notificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func configureAudioSession() {
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            // Best-effort: surfacing audio-session configuration errors to the UI isn't handled
            // yet, so this just logs-and-continues rather than crashing or blocking playback.
        }
        #endif
    }

    private func observeInterruptions() {
        #if os(iOS)
        let token = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Pull out plain Sendable values *before* hopping — `Notification` itself
            // (its `userInfo: [AnyHashable: Any]?`) isn't Sendable, so it can't cross
            // into the MainActor-isolated closure below.
            guard let info = notification.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            // queue: .main only guarantees this *at runtime* — Swift's isolation checker
            // doesn't know that statically, hence the explicit bridge.
            MainActor.assumeIsolated {
                self?.handleInterruption(typeValue: typeValue, optionsValue: optionsValue)
            }
        }
        notificationTokens.append(token)
        #endif
    }

    private func observeRouteChanges() {
        #if os(iOS)
        let token = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let reasonValue = info[AVAudioSessionRouteChangeReasonKey] as? UInt else { return }
            MainActor.assumeIsolated {
                self?.handleRouteChange(reasonValue: reasonValue)
            }
        }
        notificationTokens.append(token)
        #endif
    }

    #if os(iOS)
    private func handleInterruption(typeValue: UInt, optionsValue: UInt) {
        guard let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying()
            if isPlaying() { pause() }
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            if options.contains(.shouldResume), wasPlayingBeforeInterruption {
                resume()
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonValue: UInt) {
        guard let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }
        if reason == .oldDeviceUnavailable, isPlaying() {
            pause()
        }
    }
    #endif
}
