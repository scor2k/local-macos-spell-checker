# SpellFix

Native macOS spell checker (SwiftUI + SwiftPM, single executable target) built on Apple's on-device model (`FoundationModels`). The same binary is both the GUI app and a CLI. Requires macOS 26 with Apple Intelligence enabled, on Apple silicon. Git remote: `git@github.com:scor2k/local-macos-spell-checker.git` (`main`). `.build/` and `dist/` are ignored.

## Build / run
- `./build.sh` builds in release mode, assembles `dist/SpellFix.app` (the Info.plist is generated inline in the script) and signs it ad hoc with `SpellFix.entitlements`.
- `./build.sh install` also copies the app to `~/Applications` and symlinks `~/.local/bin/spellfix`. Run `pkill -f SpellFix.app` first: the app keeps running after its window closes (menu-bar extra), so a stale copy stays alive.
- `swift build -c release` is enough for a compile check. `.build/release/SpellFix` runs unsandboxed. Use the `dist/` binary to check sandbox behaviour.
- Toolchain is Command Line Tools only (no Xcode). The FoundationModels macro plugin is missing, so `@Generable`/`@Guide` don't compile. Use `DynamicGenerationSchema` + `GeneratedContent.value(_:forProperty:)`.
- Swift tools 6.0 with `swiftLanguageMode(.v5)` (Package.swift).

## Verification (there are no tests)
- CLI: `.build/release/SpellFix --cli -n [-m spelling|grammar|polish] "text"`, or pipe to stdin. `-n` stops it from overwriting the user's clipboard. Always pass it in tests.
- The GUI can't be automated from an agent: osascript keystrokes and `screencapture` are blocked. Use the built-in self-tests instead, which log to stderr:
  - `SPELLFIX_SELFTEST="txet" dist/SpellFix.app/Contents/MacOS/SpellFix` fills the input and logs `SELFTEST status=/output=`. The process stays running, so kill it.
  - `SPELLFIX_HOTKEYTEST=1 <same binary>` closes the window, simulates the global shortcut, logs `HOTKEYTEST ...` and exits.
- For prompt experiments, write a throwaway `@main` file and compile it with `swiftc -parse-as-library x.swift -o x` (top-level `await` won't compile without `-parse-as-library` + `@main`).
- Model output is deterministic (`sampling: .greedy`), so before/after comparisons are meaningful.

## Gotchas that already caused bugs
- `SpellFixMain.main()` must stay **synchronous**. An `async main` that calls `SpellFixApp.main()` blocks the main actor forever, and no correction Task ever runs: the UI shows nothing and no error. The CLI path uses `Task` + `dispatchMain()`.
- Don't use `@AppStorage` inside `AppModel` (ObservableObject). Settings are `@Published` + `UserDefaults` in `didSet`.
- Prefs live in the sandbox container: `defaults read ~/Library/Containers/local.spellfix/Data/Library/Preferences/local.spellfix`. `defaults read local.spellfix` finds nothing.
- Never add `com.apple.security.network.client`: "nothing leaves the laptop" is a core requirement.

## Corrector design (`Corrector.swift`): keep it this way
- Plain-text prompts make the model *answer* the text ("Write me a script…" → code, "Translate…" → translation). The working fix: send the draft as JSON `{"draft": ...}` and require a structured answer with a single `corrected` field (`streamResponse(schema:)`). A plain-text prompt is only the fallback.
- Unsupported languages (Russian, Ukrainian, Polish…; check with `model.supportsLocale`) can't be proofread: the model fails with `unsupportedLanguageOrLocale` (with `<text>` wrappers, with JSON, and as the user prompt) or only half-fixes typos. Such chunks are **translated into English** instead (`isUnsupportedLanguage` via `NLLanguageRecognizer` ≥0.9 confidence and ≥2 words, and also when every correction attempt hits `unsupportedLanguageOrLocale`). The language check runs on the whole request, so `translateStructured` puts the draft JSON in the *instructions*, the prompt is the English "Translate the draft above into English.", and pieces are ≤`maxTranslateChars` (350; about 400+ Cyrillic chars fail again). The few-shot example in `translateInstructions` keeps "Переведи на немецкий: …" from being obeyed. `Validator.translationProblem` checks only Latin-script protected tokens and a loose word ratio.
- Invisible format chars (Unicode `Cf`: U+200B zero-width space, BOM, soft hyphen) are ignored by `Validator` and kept outside the model request when they lead or trail (`splitSurroundingWhitespace`). Before that, "\u{200B}Payment sent." failed the protected-token check and showed a warning.
- `Validator` rejects results that change the language or alphabet mix, change word count beyond the mode's limits, or lose protected tokens (numbers, URLs, paths, `_`/`@`, ALLCAPS, camelCase; `expansions` lists the abbreviations that may be written out). A rejected result triggers a retry; Polish falls back to grammar mode. If every attempt fails the checks, the first rejected answer is still shown with a warning (`CorrectionResult.unverified`): it is not auto-copied, and the CLI exits with 3. The original is kept only when the model returns nothing usable (guardrail).
- Polish = ASD-STE100-style light edit with its own prompt (`polishInstructions`) and schema description, and must not change the idea of the text. When you tune it, check that hedges ("probably"), "please", names, numbers and the original line breaks and lists survive.
- Long input is split in `Chunker` (≤1500 chars, paragraph then sentence boundaries; the chunks must concatenate back to the input exactly). The model's context window is about 4k tokens.

## Other wiring
- Global shortcut: `GlobalHotKey.swift` uses Carbon `RegisterEventHotKey` (works in the sandbox, no Accessibility permission). The default is ⇧⌘0 (first entry in `presets`). The saved setting is the preset id `"<modifiers>-<keyCode>"` or `"off"`.
- Window show/hide and the hotkey behaviour are in `AppDelegate` (`SpellFixMain.swift`). "Open at login" uses `SMAppService` (`LoginItem.swift`).
