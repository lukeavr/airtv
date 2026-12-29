import Foundation
import NaturalLanguage
#if os(iOS)
import Translation
#endif

/// Reads names that are not in English. Translating happens on this device, with languages that have been downloaded in iOS.
enum Translator {
    private static let english = Locale.Language(identifier: "en")

    /// The language a name seems to be in, or nil for English and for names that are too short to tell.
    static func language(of name: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(name)
        let guesses = recognizer.languageHypotheses(withMaximum: 5)
        guard let best = guesses.max(by: { $0.value < $1.value }), best.key != .english, best.value >= 0.5, guesses[.english, default: 0] < 0.2 else { return nil }
        return best.key.rawValue
    }

    /// The name in English. `isMissing` means that iOS could translate it after downloading the language.
    static func translate(_ name: String, from language: String) async -> (name: String?, isMissing: Bool) {
        #if os(iOS)
        let source = Locale.Language(identifier: language)
        switch await LanguageAvailability().status(from: source, to: english) {
        case .installed:
            let session = TranslationSession(installedSource: source, target: english)
            return ((try? await session.translate(name))?.targetText, false)
        case .supported: return (nil, true)
        default: return (nil, false)
        }
        #else
        // An Apple TV cannot translate. It gets these titles from a paired iPad or iPhone.
        return (nil, false)
        #endif
    }
}
