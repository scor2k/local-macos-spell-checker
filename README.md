# SpellFix

A spell checker for macOS that uses the Apple Intelligence model on your Mac.
Your text does not leave the laptop.

## Idea

Many spell checkers send your text to a server. SpellFix does not.
It uses the on-device Apple model (the `FoundationModels` framework).
The app cannot connect to the network: the macOS sandbox blocks all connections.

## What it does

- Shows two panes: the original text on the left, the corrected text on the right.
- Corrects the text when you paste it, and again when you stop typing.
- Copies the corrected text to the clipboard. You can paste it back immediately.
- Highlights changes: added words are green, removed words are red.
- Has three modes:
  - **Spelling**: fixes typos only.
  - **Spelling + Grammar**: fixes spelling, grammar and punctuation with minimal edits.
  - **Polish**: also makes the wording simpler, with the rules of ASD-STE100 Simplified Technical English. It keeps the idea of the text.
- Opens from any app with the global shortcut **⇧⌘0**. Press it again to hide the app.
- Stays in the menu bar when you close the window.
- Has a command-line mode.

## How it works

1. The app sends your text to the on-device model as a JSON field, not as a chat message.
   This stops the model from answering questions or obeying requests in your text.
2. The model returns a structured answer with one field: the corrected text.
3. The app checks the answer. It rejects the answer if:
   - the language changed,
   - too many words were added or removed,
   - a number, URL, path, name or abbreviation changed.
4. If the check fails, the app tries again. If it fails again, the app shows the result with a warning.
   The app does not copy this result to the clipboard. Read it, then press Copy (⇧⌘C).
5. The app splits long text into parts of about 1,500 characters, because the model has a small context window.
6. If the text is in a language that the model does not support (for example Russian), the app translates it
   into English instead of correcting it, and shows a note.

## Requirements

- A Mac with Apple silicon.
- macOS 26 or later, with Apple Intelligence turned on
  (System Settings > Apple Intelligence & Siri).
- Xcode or the Command Line Tools (`xcode-select --install`).

## Install

```sh
git clone git@github.com:scor2k/local-macos-spell-checker.git
cd local-macos-spell-checker
./build.sh install
open ~/Applications/SpellFix.app
```

`./build.sh install` puts the app in `~/Applications` and the `spellfix` command in `~/.local/bin`.
To build only, run `./build.sh`. The app is in `dist/SpellFix.app`.

## Use

| Shortcut | Action |
|---|---|
| ⇧⌘0 | Show or hide SpellFix (from any app) |
| ⇧⌘V | Paste the clipboard and correct it |
| ⇧⌘C | Copy the corrected text |
| ⌘↩ | Correct now |
| ⌘1 / ⌘2 / ⌘3 | Spelling / Spelling + Grammar / Polish |
| ⌘K | Clear both panes |

Use the **Options** menu to change the shortcut, stop the automatic copy, or open SpellFix at login.

Command line:

```sh
spellfix --cli "teh text"          # correct the text
pbpaste | spellfix --cli           # correct text from stdin
spellfix --cli -c -m polish        # correct the clipboard in Polish mode
spellfix --cli -n "teh text"       # do not copy the result to the clipboard
```

## Limits

- The model supports English, German, French, Spanish, Italian, Portuguese, Dutch, Danish, Swedish,
  Norwegian, Turkish, Vietnamese, Japanese, Korean and Chinese. Text in other languages is translated into
  English. A single sentence in another language inside an English text can be translated too.
- The model is small. Sometimes it selects the wrong word. Look at the highlighted changes before you use the text.
- In Polish mode, the model can remove words such as "probably". Check the text when this is important.
