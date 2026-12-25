import Foundation

/// The compiled Rime folder ships once, inside the keyboard extension. The host
/// app (settings, tests) reads the same copy from its embedded extension.
enum TypingResources {
    static let directory: URL? = {
        if let own = Bundle.main.url(forResource: "Rime", withExtension: nil) { return own }
        guard let plugins = Bundle.main.builtInPlugInsURL else { return nil }
        let embedded = plugins.appendingPathComponent("vvhisperKeyboard.appex/Rime", isDirectory: true)
        return FileManager.default.fileExists(atPath: embedded.path) ? embedded : nil
    }()
}
