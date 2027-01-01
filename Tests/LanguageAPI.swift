import Foundation

@main struct LanguageAPI {
    static func main() async throws {
        guard CommandLine.arguments.count >= 2 else { throw VoiceError.message("Usage: LanguageAPI PRIVATE_KEY_FILE") }
        let key = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let tests: [(OutputLanguage, String)] = [
            (.roman, "नमस्ते, मेरा नाम हेमंत है। मुझे आज अपना काम पूरा करना है।"),
            (.english, "नमस्ते, मेरा नाम हेमंत है। मुझे आज अपना काम पूरा करना है।"),
            (.hindi, "Hello, my name is Hemnth. I need to finish my work today.")
        ]
        for (language, input) in tests where CommandLine.arguments.count == 2 || CommandLine.arguments[2] == language.rawValue {
            let start = Date()
            let result = try await GeminiText.convert(input, language: language, key: key, model: "gemini-flash-lite-latest")
            print(language.title + " [" + String(format: "%.2fs", Date().timeIntervalSince(start)) + "]: " + result)
            if language == .roman || language == .english {
                guard result.unicodeScalars.allSatisfy({ !(0x0900...0x097F).contains($0.value) }) else { throw VoiceError.message("Expected Latin output") }
            }
            if language == .hindi {
                guard result.unicodeScalars.contains(where: { (0x0900...0x097F).contains($0.value) }) else { throw VoiceError.message("Expected Devanagari output") }
                guard result.contains("काम"), !result.contains("माय वर्क") else { throw VoiceError.message("Expected Hindi translation rather than English transliteration") }
            }
        }
        print("Language API smoke tests passed.")
    }
}
