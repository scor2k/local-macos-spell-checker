import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("fontSize") private var fontSize: Double = 14
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        VStack(spacing: 0) {
            if let err = model.modelError {
                banner(err, color: .orange, icon: "exclamationmark.triangle.fill")
            }
            ForEach(model.warnings, id: \.self) { w in
                banner(w, color: .yellow, icon: "exclamationmark.circle.fill")
            }

            HSplitView {
                inputPane
                    .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                outputPane
                    .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()
            statusBar
        }
        .toolbar { toolbar }
        .frame(minWidth: 720, minHeight: 360)
        .background(WindowLevelSetter(floating: alwaysOnTop))
    }

    // MARK: - Panes

    private var inputPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            paneHeader("Original", systemImage: "doc.plaintext") {
                Text("\(model.input.count) chars").foregroundStyle(.secondary)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.input)
                    .font(.system(size: fontSize))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                if model.input.isEmpty {
                    Text("Paste text here (⌘V), or press ⇧⌘V to paste from the clipboard and fix in one step.")
                        .font(.system(size: fontSize))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private var outputPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            paneHeader("Corrected", systemImage: "checkmark.seal") {
                if model.isWorking {
                    ProgressView().controlSize(.small)
                    if !model.progress.isEmpty { Text(model.progress).foregroundStyle(.secondary) }
                }
                Button {
                    model.copyOutput()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .disabled(model.output.isEmpty)
                .help("Copy corrected text (⇧⌘C)")
            }
            ScrollView {
                Text(model.highlightedOutput)
                    .font(.system(size: fontSize))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
            }
            .background(Color(nsColor: .textBackgroundColor).opacity(0.6))
        }
    }

    private func paneHeader<Trailing: View>(
        _ title: String, systemImage: String, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: systemImage).font(.headline)
            Spacer()
            trailing()
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield").foregroundStyle(.green)
                .help("Runs on Apple's on-device model. No text is sent over the network.")
            Text(model.status).lineLimit(1).truncationMode(.tail)
            Spacer()
            if model.highlight && !model.segments.isEmpty && !model.isWorking {
                legend("inserted", .green.opacity(0.28))
                if model.showDeletions { legend("removed", .red.opacity(0.18)) }
            }
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 10)
            Text(title).foregroundStyle(.secondary)
        }
    }

    private func banner(_ text: String, color: Color, icon: String) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(color)
            Text(text)
            Spacer()
            if model.modelError != nil {
                Button("Retry") { model.refreshAvailability() }
            }
        }
        .font(.callout)
        .padding(8)
        .background(color.opacity(0.15))
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Picker("Mode", selection: $model.mode) {
                ForEach(CorrectionMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Spelling: typos only · Spelling + Grammar: minimal fixes · Polish: also smooths awkward phrasing")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { model.pasteAndFix() } label: {
                Label("Paste & Fix", systemImage: "doc.on.clipboard")
            }
            .help("Replace the original with the clipboard and fix it (⇧⌘V)")

            Button { model.fixNow() } label: {
                Label("Fix", systemImage: "wand.and.stars")
            }
            .help("Correct now (⌘↩)")
            .disabled(model.input.isEmpty)

            Button { model.acceptIntoInput() } label: {
                Label("Use Corrected", systemImage: "arrow.left.square")
            }
            .help("Move the corrected text into the left pane for further editing (⌘⌥←)")
            .disabled(model.output.isEmpty || model.isWorking)

            Button { model.clear() } label: {
                Label("Clear", systemImage: "trash")
            }
            .help("Clear both panes (⌘K)")

            Menu {
                Toggle("Correct automatically while typing/pasting", isOn: $model.autoCorrect)
                Toggle("Copy result to clipboard automatically", isOn: $model.autoCopy)
                Divider()
                Toggle("Highlight changes", isOn: $model.highlight)
                Toggle("Show removed words (strikethrough)", isOn: $model.showDeletions)
                    .disabled(!model.highlight)
                Divider()
                Toggle("Keep window on top", isOn: $alwaysOnTop)
                Divider()
                Picker("Global shortcut to show SpellFix", selection: $model.hotKey) {
                    Text("Off").tag(GlobalHotKey.Shortcut?.none)
                    ForEach(GlobalHotKey.Shortcut.presets) { s in
                        Text(s.label).tag(GlobalHotKey.Shortcut?.some(s))
                    }
                }
                Toggle("Global shortcut also pastes the clipboard and fixes it", isOn: $model.hotKeyPastes)
                    .disabled(model.hotKey == nil)
                Toggle("Open at login", isOn: $model.openAtLogin)
                Divider()
                Button("Bigger text") { fontSize = min(fontSize + 1, 32) }
                Button("Smaller text") { fontSize = max(fontSize - 1, 10) }
            } label: {
                Label("Options", systemImage: "gearshape")
            }
        }
    }
}

/// Toggles the "float above other windows" level of the hosting NSWindow.
private struct WindowLevelSetter: NSViewRepresentable {
    var floating: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            view.window?.level = floating ? .floating : .normal
        }
    }
}
