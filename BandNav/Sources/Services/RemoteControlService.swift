import Foundation
import Combine
import AVFoundation
import MediaPlayer

/// Optional "Nút hỏi đường trên Band" feature (OFF by default so Spotify/YouTube Music stay untouched).
/// Verified on Huawei Band 11 Pro (iOS): Music widget hides track title on iOS,
/// but hardware/touch buttons ⏭ / ⏮ / ⏯ reliably trigger MPRemoteCommandCenter on iPhone:
/// - ⏭ Next: fire an immediate ANCS turn refresh card + repeat voice
/// - ⏮ Previous: force manual re-route immediately
/// - ⏯ Play/Pause: cycle/toggle voice guidance while keeping remote session alive
@MainActor
final class RemoteControlService: ObservableObject {
    @Published private(set) var isActive: Bool = false

    var onNextPressed: (() -> Void)?
    var onPreviousPressed: (() -> Void)?
    var onPlayPausePressed: (() -> Void)?

    private var silencePlayer: AVAudioPlayer?
    private var commandsRegistered: Bool = false

    func start(initialTitle: String, initialSubtitle: String) {
        guard !isActive else {
            updateLockScreenInfo(title: initialTitle, subtitle: initialSubtitle)
            return
        }

        do {
            // Standalone `.playback` (no `.mixWithOthers`) is required by iOS to claim MPRemoteCommandCenter
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)

            if let url = Bundle.main.url(forResource: "silence", withExtension: "wav") {
                let player = try AVAudioPlayer(contentsOf: url)
                player.numberOfLoops = -1
                player.volume = 0.01
                player.prepareToPlay()
                player.play()
                self.silencePlayer = player
            }

            registerRemoteCommands()
            isActive = true
            updateLockScreenInfo(title: initialTitle, subtitle: initialSubtitle)
        } catch {
            isActive = false
        }
    }

    func updateLockScreenInfo(title: String, subtitle: String) {
        guard isActive else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: subtitle,
            MPMediaItemPropertyAlbumTitle: "BandNav · ⏭ Hỏi đường",
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 1.0,
            MPMediaItemPropertyPlaybackDuration: 60.0
        ]
        if #available(iOS 17.0, *) {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = .playing
    }

    func stop() {
        silencePlayer?.stop()
        silencePlayer = nil
        unregisterRemoteCommands()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isActive = false
    }

    private func registerRemoteCommands() {
        guard !commandsRegistered else { return }
        let cc = MPRemoteCommandCenter.shared()

        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.onNextPressed?()
            }
            return .success
        }

        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.onPreviousPressed?()
            }
            return .success
        }

        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.keepPlayingAndToggleVoice()
            }
            return .success
        }

        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.keepPlayingAndToggleVoice()
            }
            return .success
        }

        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.keepPlayingAndToggleVoice()
            }
            return .success
        }

        commandsRegistered = true
    }

    private func keepPlayingAndToggleVoice() {
        if silencePlayer?.isPlaying == false {
            silencePlayer?.play()
        }
        MPNowPlayingInfoCenter.default().playbackState = .playing
        onPlayPausePressed?()
    }

    private func unregisterRemoteCommands() {
        guard commandsRegistered else { return }
        let cc = MPRemoteCommandCenter.shared()
        cc.nextTrackCommand.removeTarget(nil)
        cc.previousTrackCommand.removeTarget(nil)
        cc.togglePlayPauseCommand.removeTarget(nil)
        cc.playCommand.removeTarget(nil)
        cc.pauseCommand.removeTarget(nil)
        cc.nextTrackCommand.isEnabled = false
        cc.previousTrackCommand.isEnabled = false
        cc.togglePlayPauseCommand.isEnabled = false
        cc.playCommand.isEnabled = false
        cc.pauseCommand.isEnabled = false
        commandsRegistered = false
    }
}
