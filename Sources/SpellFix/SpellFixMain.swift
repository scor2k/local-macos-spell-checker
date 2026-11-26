import AppKit
import SwiftUI

@main
enum SpellFixMain {
    // Synchronous on purpose. The old async main started the app from inside a main-actor job, and that job never
    // returns (the app event loop runs inside it). The main actor stayed busy forever, so no other main-actor task
    // ever ran: the correction tasks were queued but never executed.
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if CLI.wants(args) {
            Task { @MainActor in exit(await CLI.run(args)) }
            dispatchMain()
        }
        SpellFixApp.main()
    }
}

struct SpellFixApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("SpellFix", id: "main") {
            ContentView()
                .environmentObject(model)
                .onAppear { delegate.openMainWindow = { openWindow(id: "main") } }
        }
        .defaultSize(width: 1100, height: 600)
        .commands {
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Paste & Fix") { model.pasteAndFix() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                Button("Copy Corrected Text") { model.copyOutput() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            CommandMenu("Correct") {
                Button("Fix Now") { model.fixNow() }
                    .keyboardShortcut(.return, modifiers: .command)
                Button("Use Corrected Text as Original") { model.acceptIntoInput() }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Stop") { model.cancel() }
                    .keyboardShortcut(".", modifiers: .command)
                Button("Clear") { model.clear() }
                    .keyboardShortcut("k", modifiers: .command)
                Divider()
                ForEach(Array(CorrectionMode.allCases.enumerated()), id: \.element) { i, m in
                    Button("Mode: \(m.title)") { model.mode = m }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
        }

        // Menu-bar icon: keeps SpellFix reachable after its window is closed.
        MenuBarExtra("SpellFix", systemImage: "text.badge.checkmark") {
            Button("Show SpellFix") { delegate.showWindow() }
            Button("Paste & Fix Clipboard") { delegate.showWindow(); model.pasteAndFix() }
            Divider()
            Text("Global shortcut: \(model.hotKey?.label ?? "off")")
            Divider()
            Button("Quit SpellFix") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by the SwiftUI scene; reopens the main window after it was closed.
    var openMainWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when started as a bare executable (`swift run`) rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        AppModel.shared.onHotKey = { [weak self] in self?.hotKeyPressed() }
        AppModel.shared.applyHotKey()

        // Diagnostics: SPELLFIX_HOTKEYTEST=1 closes the window, then simulates the shortcut and logs the result.
        if ProcessInfo.processInfo.environment["SPELLFIX_HOTKEYTEST"] != nil {
            Task { @MainActor in
                let log = { (m: String) in FileHandle.standardError.write(Data("HOTKEYTEST \(m)\n".utf8)) }
                try? await Task.sleep(for: .seconds(1))
                log("registered=\(AppModel.shared.hotKeyError == nil) shortcut=\(AppModel.shared.hotKey?.label ?? "off")")
                self.mainWindow?.close()
                try? await Task.sleep(for: .seconds(1))
                log("after close: windowVisible=\(self.mainWindow?.isVisible ?? false) appRunning=true")
                self.hotKeyPressed()
                try? await Task.sleep(for: .seconds(1))
                log("after hotkey: windowVisible=\(self.mainWindow?.isVisible ?? false) active=\(NSApp.isActive)")
                exit(0)
            }
        }
    }

    /// Keep running in the menu bar so the global shortcut still works after the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Dock icon click with no visible window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWindow() }
        return true
    }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }
    }

    func showWindow() {
        NSApp.unhide(nil)
        if let w = mainWindow {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
        bringToFront()
        // A window reopened by SwiftUI appears on the next run-loop pass.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.bringToFront() }
    }

    private func bringToFront() {
        // A global-shortcut press is user input, so macOS lets the app take focus from the current app.
        NSRunningApplication.current.activate(from: NSWorkspace.shared.frontmostApplication ?? .current, options: [])
        NSApp.activate()
        if let w = mainWindow {
            w.orderFrontRegardless()
            w.makeKey()
        }
    }

    /// Global shortcut: bring SpellFix to the front, or hide it when it is already in front.
    private func hotKeyPressed() {
        if NSApp.isActive, let w = mainWindow, w.isVisible, w.isKeyWindow {
            NSApp.hide(nil)
            return
        }
        showWindow()
        if AppModel.shared.hotKeyPastes { AppModel.shared.pasteAndFix() }
    }
}

// MARK: - Command-line mode

enum CLI {
    static let usage = """
    SpellFix - on-device spell checker (Apple Intelligence, no network)

    Usage:
      SpellFix                        open the window
      SpellFix --cli [options] [TEXT] correct TEXT, or stdin if piped, or the clipboard

    Options:
      -c, --clipboard   read the text from the clipboard (default when stdin is a terminal and no TEXT)
      -m, --mode MODE   spelling | grammar (default) | polish
      -n, --no-copy     do not put the result on the clipboard
      -h, --help        show this help
    """

    static func wants(_ args: [String]) -> Bool {
        args.contains { ["--cli", "-c", "--clipboard", "-h", "--help"].contains($0) }
    }

    @MainActor
    static func run(_ args: [String]) async -> Int32 {
        var mode = CorrectionMode.grammar
        var fromClipboard = false
        var copy = true
        var words: [String] = []

        var it = args.makeIterator()
        while let a = it.next() {
            switch a {
            case "--cli": break
            case "-c", "--clipboard": fromClipboard = true
            case "-n", "--no-copy": copy = false
            case "-m", "--mode":
                guard let v = it.next(), let m = CorrectionMode(rawValue: v) else {
                    FileHandle.standardError.write(Data("error: --mode expects spelling, grammar or polish\n".utf8))
                    return 2
                }
                mode = m
            case "-h", "--help":
                print(usage)
                return 0
            default:
                if a.hasPrefix("-") {
                    FileHandle.standardError.write(Data("error: unknown option \(a)\n\n\(usage)\n".utf8))
                    return 2
                }
                words.append(a)
            }
        }

        let text: String
        if !words.isEmpty {
            text = words.joined(separator: " ")
        } else if !fromClipboard && isatty(STDIN_FILENO) == 0 {
            text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        } else {
            text = NSPasteboard.general.string(forType: .string) ?? ""
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            FileHandle.standardError.write(Data("error: no text to correct\n".utf8))
            return 1
        }

        do {
            let result = try await Corrector().correct(text, mode: mode)
            for w in result.warnings {
                FileHandle.standardError.write(Data("warning: \(w)\n".utf8))
            }
            print(result.text, terminator: result.text.hasSuffix("\n") ? "" : "\n")
            if copy && !result.unverified {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(result.text, forType: .string)
            } else if copy {
                FileHandle.standardError.write(Data("warning: the result was not copied to the clipboard.\n".utf8))
            }
            return result.unverified ? 3 : 0
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}
