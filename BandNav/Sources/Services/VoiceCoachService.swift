import Foundation
import AVFoundation

/// Vietnamese Text-to-Speech coach with smart headphone detection:
/// - `.headphonesOnly` (default): speaks ONLY when Bluetooth or wired headphones are connected (never blasts from pocket!)
/// - `.always`: speaks even over iPhone loudspeaker
/// - `.off`: silent
final class VoiceCoachService: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = VoiceCoachService()

    private let synthesizer = AVSpeechSynthesizer()
    private var keepSessionOwnedExternally: Bool = false

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// True if iPhone audio is routed to Bluetooth headphones/helmet intercom or wired headphones.
    var isHeadphoneConnected: Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.contains { port in
            switch port.portType {
            case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .usbAudio:
                return true
            default:
                return false
            }
        }
    }

    func speak(_ text: String, mode: VoiceMode, remoteControlActive: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        switch mode {
        case .off:
            return
        case .headphonesOnly:
            guard isHeadphoneConnected else { return }
        case .always:
            break
        }

        keepSessionOwnedExternally = remoteControlActive

        if !remoteControlActive {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .mixWithOthers])
            try? session.setActive(true)
        }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: "vi-VN")
        utterance.rate = 0.52
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        synthesizer.speak(utterance)
    }

    func stopSpeaking() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if !keepSessionOwnedExternally {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        if !keepSessionOwnedExternally {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
