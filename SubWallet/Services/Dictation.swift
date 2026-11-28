import Foundation
import Speech
import AVFoundation
import Observation

/// Live speech-to-text for voice quick add, using the Speech framework.
@Observable
final class Dictation {
    private(set) var isRecording = false
    /// 0…1 input level, for the listening animation.
    private(set) var level: Double = 0
    var error: String?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var onText: ((String) -> Void)?
    @ObservationIgnored private var tapInstalled = false
    @ObservationIgnored private var sessionActive = false

    struct Language: Identifiable, Hashable {
        let id: String
        let name: String
    }

    /// Languages offered in voice quick add, shown in their own language.
    static let languages: [Language] = [
        Language(id: "zh-CN", name: "中文（普通话）"),
        Language(id: "en-US", name: "English"),
        Language(id: "zh-HK", name: "粵語"),
        Language(id: "ms-MY", name: "Bahasa Melayu"),
    ]

    /// The offered languages this device can recognise.
    static var availableLanguages: [Language] {
        let supported = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") })
        return languages.filter { supported.contains($0.id) }
    }

    /// The chosen language, or the system's: Chinese UI → Mandarin (it still catches names like
    /// "YouTube"); otherwise the device locale when supported, else US English.
    static var locale: Locale {
        let chosen = UserDefaults.standard.string(forKey: Prefs.speechLanguage) ?? ""
        if !chosen.isEmpty { return Locale(identifier: chosen) }
        if ServiceCatalog.isChinese { return Locale(identifier: "zh-CN") }
        let current = Locale.current
        let supported = SFSpeechRecognizer.supportedLocales()
        if supported.contains(where: { $0.identifier == current.identifier }) { return current }
        return Locale(identifier: "en-US")
    }

    @MainActor
    func start(onText: @escaping (String) -> Void) async {
        guard !isRecording else { return }
        error = nil
        guard await authorize() else { return }
        guard let recognizer = SFSpeechRecognizer(locale: Self.locale) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            error = String(localized: "Speech recognition isn’t available right now. You can type instead.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            sessionActive = true

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.addsPunctuation = true
            request = req

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw NSError(domain: "Dictation", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "The microphone isn’t available right now.")])
            }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                req.append(buffer)
                let v = Dictation.level(of: buffer)
                DispatchQueue.main.async { self?.level = v }
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            self.onText = onText
            isRecording = true

            task = recognizer.recognitionTask(with: req) { [weak self] result, err in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let result { self.onText?(result.bestTranscription.formattedString) }
                    if err != nil || (result?.isFinal ?? false) { self.finish() }
                }
            }
        } catch {
            self.error = error.localizedDescription
            finish()
        }
    }

    /// Stops listening; the final transcript still arrives through `onText`.
    func stop() {
        guard isRecording else { return }
        stopAudio()
        request?.endAudio()
    }

    /// Stops at once and drops anything not yet delivered.
    func cancel() {
        task?.cancel()
        finish()
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        isRecording = false
        level = 0
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
    }

    private func finish() {
        stopAudio()
        request?.endAudio()
        request = nil
        task = nil
        onText = nil
    }

    @MainActor
    private func authorize() async -> Bool {
        let speech: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard speech == .authorized else {
            error = String(localized: "Allow Speech Recognition for SubWallet in Settings to talk instead of typing.")
            return false
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = String(localized: "Allow Microphone access for SubWallet in Settings to talk instead of typing.")
            return false
        }
        return true
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let ch = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += ch[i] * ch[i] }
        let db = 20 * log10(max(sqrt(sum / Float(n)), 1e-6))
        return Double(max(0, min(1, (db + 50) / 42)))
    }
}
