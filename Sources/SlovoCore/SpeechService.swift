import AVFoundation
import Foundation

@MainActor
public final class SpeechService: ObservableObject {
    public static let shared = SpeechService()

    private let synthesizer = AVSpeechSynthesizer()

    public init() {}

    public func speak(_ text: String, language: StudyLanguage, slow: Bool = false) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = bestVoice(for: language)
        utterance.rate = slow ? 0.12 : 0.47
        utterance.pitchMultiplier = 1.0
        synthesizer.speak(utterance)
    }

    public func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func bestVoice(for language: StudyLanguage) -> AVSpeechSynthesisVoice? {
        let preferredLocales = language.preferredVoiceLocales
        let prefix = language.rawValue.lowercased()

        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(prefix)
        }

        let sorted = candidates.sorted { lhs, rhs in
            if lhs.quality != rhs.quality {
                return lhs.quality.rawValue > rhs.quality.rawValue
            }
            let lhsRank = preferredLocales.firstIndex(of: lhs.language) ?? Int.max
            let rhsRank = preferredLocales.firstIndex(of: rhs.language) ?? Int.max
            return lhsRank < rhsRank
        }

        return sorted.first ?? AVSpeechSynthesisVoice(language: language.voiceLocale)
    }
}
