import AppKit
import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var input: String = "" {
        didSet { if input != oldValue { inputChanged() } }
    }
    @Published private(set) var output: String = ""
    @Published private(set) var segments: [WordDiff.Segment] = []
    @Published private(set) var isWorking = false
    @Published private(set) var status: String = ""
    @Published private(set) var progress: String = ""
    @Published private(set) var warnings: [String] = []
    @Published private(set) var modelError: String?
    @Published private(set) var lastCopied: Date?

    private static let defaults = UserDefaults.standard

    @Published var mode: CorrectionMode =
        CorrectionMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .grammar {
        didSet {
            Self.defaults.set(mode.rawValue, forKey: "mode")
            if mode != oldValue {
                corrector.prewarm(mode: mode)
                scheduleCorrection(delay: 0)
            }
        }
    }
    @Published var autoCorrect = defaults.object(forKey: "autoCorrect") as? Bool ?? true {
        didSet { Self.defaults.set(autoCorrect, forKey: "autoCorrect") }
    }
    @Published var autoCopy = defaults.object(forKey: "autoCopy") as? Bool ?? true {
        didSet { Self.defaults.set(autoCopy, forKey: "autoCopy") }
    }
    @Published var showDeletions = defaults.object(forKey: "showDeletions") as? Bool ?? true {
        didSet { Self.defaults.set(showDeletions, forKey: "showDeletions") }
    }
    @Published var highlight = defaults.object(forKey: "highlight") as? Bool ?? true {
        didSet { Self.defaults.set(highlight, forKey: "highlight") }
    }

    // MARK: Global shortcut and login item

    /// nil = global shortcut disabled.
    @Published var hotKey: GlobalHotKey.Shortcut? =
        defaults.object(forKey: "hotKey") == nil
            ? GlobalHotKey.Shortcut.presets[0]
            : GlobalHotKey.Shortcut.preset(id: defaults.string(forKey: "hotKey") ?? "") {
        didSet {
            Self.defaults.set(hotKey?.id ?? "off", forKey: "hotKey")
            applyHotKey()
        }
    }
    /// When the global shortcut brings the window up, also paste the clipboard and fix it.
    @Published var hotKeyPastes = defaults.object(forKey: "hotKeyPastes") as? Bool ?? false {
        didSet { Self.defaults.set(hotKeyPastes, forKey: "hotKeyPastes") }
    }
    @Published private(set) var hotKeyError: String?
    var onHotKey: (() -> Void)?

    func applyHotKey() {
        let ok = GlobalHotKey.shared.register(hotKey) { [weak self] in self?.onHotKey?() }
        hotKeyError = ok ? nil : "\(hotKey?.label ?? "") is already used by another app. Choose another shortcut."
        if !ok { status = hotKeyError ?? "" }
    }

    @Published var openAtLogin = LoginItem.isEnabled {
        didSet {
            guard openAtLogin != oldValue else { return }
            if let error = LoginItem.set(openAtLogin) {
                status = "Open at login: \(error)"
                openAtLogin = LoginItem.isEnabled
            }
        }
    }

    private let corrector = Corrector()
    private var task: Task<Void, Never>?
    private var correctedInput: String?
    private var correctedMode: CorrectionMode?

    init() {
        refreshAvailability()
        corrector.prewarm(mode: mode)

        // Diagnostics: SPELLFIX_SELFTEST="some txet" fills the input at launch and logs the result to stderr.
        if let sample = ProcessInfo.processInfo.environment["SPELLFIX_SELFTEST"] {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.input = sample
                while self.correctedInput != sample && !self.status.hasPrefix("Error") {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                FileHandle.standardError.write(Data("SELFTEST status=\(self.status)\nSELFTEST output=\(self.output)\n".utf8))
            }
        }
    }

    func refreshAvailability() {
        modelError = corrector.unavailableReason
        if modelError == nil && status.isEmpty { status = "Ready. On-device model, nothing leaves this Mac." }
    }

    // MARK: - Actions

    /// Replace the input with the clipboard contents and correct immediately.
    func pasteAndFix() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            status = "Clipboard has no text."
            return
        }
        input = text
        scheduleCorrection(delay: 0)
    }

    func fixNow() { scheduleCorrection(delay: 0, force: true) }

    func copyOutput() {
        guard !output.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output, forType: .string)
        lastCopied = Date()
        status = "Corrected text copied to clipboard."
    }

    /// Move the corrected text into the input pane, so it can be edited further.
    func acceptIntoInput() {
        guard !output.isEmpty else { return }
        input = output
    }

    func clear() {
        task?.cancel()
        input = ""
        output = ""
        segments = []
        warnings = []
        progress = ""
        isWorking = false
        correctedInput = nil
        status = "Cleared."
    }

    func cancel() {
        task?.cancel()
    }

    // MARK: - Correction pipeline

    private func inputChanged() {
        guard autoCorrect else {
            status = "Auto-correct is off. Press ⌘↩ (Fix) to correct."
            return
        }
        // A paste (large jump in length) is corrected immediately; typing is debounced.
        let delay: Double = abs(input.count - (correctedInput?.count ?? 0)) > 20 ? 0.15 : 1.2
        scheduleCorrection(delay: delay)
    }

    private func scheduleCorrection(delay: Double, force: Bool = false) {
        task?.cancel()
        let text = input
        let mode = self.mode

        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            output = ""
            segments = []
            warnings = []
            progress = ""
            isWorking = false
            correctedInput = nil
            return
        }
        if !force && text == correctedInput && mode == correctedMode { return }
        status = "Waiting for you to stop typing…"

        task = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let self else { return }
            await self.run(text: text, mode: mode)
        }
    }

    private func run(text: String, mode: CorrectionMode) async {
        refreshAvailability()
        if let modelError {
            status = modelError
            return
        }

        isWorking = true
        warnings = []
        status = "Correcting with the on-device model…"
        let started = Date()

        do {
            let result = try await corrector.correct(text, mode: mode) { [weak self] partial, index, count in
                guard let self else { return }
                self.output = partial
                self.progress = count > 1 ? "part \(index + 1)/\(count)" : ""
            }
            try Task.checkCancellation()

            output = result.text
            warnings = result.warnings
            segments = WordDiff.segments(from: text, to: result.text)
            correctedInput = text
            correctedMode = mode
            progress = ""
            isWorking = false

            let edits = WordDiff.editCount(segments)
            let secs = String(format: "%.1fs", Date().timeIntervalSince(started))
            var msg = edits == 0 ? "No mistakes found (\(secs))." : "\(edits) edit\(edits == 1 ? "" : "s") (\(secs))."
            if result.unverified {
                // Do not put an unchecked result on the clipboard silently; the user can press Copy after review.
                msg += " Not copied: review the result first, then press Copy (⇧⌘C)."
            } else if autoCopy {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(result.text, forType: .string)
                lastCopied = Date()
                msg += " Copied to clipboard."
            }
            status = msg
        } catch is CancellationError {
            // A newer request replaced this one.
        } catch {
            if Task.isCancelled { return }
            isWorking = false
            progress = ""
            status = "Error: \(error.localizedDescription)"
        }
    }

    var highlightedOutput: AttributedString {
        if isWorking || segments.isEmpty || !highlight { return AttributedString(output) }
        return WordDiff.attributed(segments, showDeletions: showDeletions)
    }
}
