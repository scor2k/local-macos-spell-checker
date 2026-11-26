import Foundation
import SwiftUI

/// Word-level diff between the original and the corrected text, used to highlight edits.
enum WordDiff {
    enum Kind { case same, inserted, deleted }

    struct Segment {
        var kind: Kind
        var text: String
    }

    /// Tokens: runs of word characters, runs of whitespace, and single punctuation characters.
    static func tokens(_ s: String) -> [String] {
        enum Class { case word, space, punct }
        func cls(_ ch: Character) -> Class {
            if ch.isWhitespace { return .space }
            if ch.isLetter || ch.isNumber || ch == "'" || ch == "\u{2019}" || ch == "_" { return .word }
            return .punct
        }
        var out: [String] = []
        var current = ""
        var currentClass: Class?
        for ch in s {
            let c = cls(ch)
            if c == currentClass && c != .punct {
                current.append(ch)
            } else {
                if !current.isEmpty { out.append(current) }
                current = String(ch)
                currentClass = c
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    static func segments(from old: String, to new: String) -> [Segment] {
        let a = tokens(old), b = tokens(new)
        let diff = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }

        var result: [Segment] = []
        func emit(_ kind: Kind, _ text: String) {
            if let last = result.last, last.kind == kind {
                result[result.count - 1].text += text
            } else {
                result.append(Segment(kind: kind, text: text))
            }
        }

        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                emit(.deleted, a[i]); i += 1
            } else if j < b.count, inserted.contains(j) {
                emit(.inserted, b[j]); j += 1
            } else {
                if j < b.count { emit(.same, b[j]) }
                i += 1; j += 1
            }
        }
        return result
    }

    /// Number of edited places (consecutive inserted/deleted runs count as one edit).
    static func editCount(_ segments: [Segment]) -> Int {
        var count = 0
        var inEdit = false
        for s in segments {
            if s.kind == .same {
                if !s.text.allSatisfy(\.isWhitespace) { inEdit = false }
            } else if !inEdit {
                count += 1
                inEdit = true
            }
        }
        return count
    }

    static func attributed(_ segments: [Segment], showDeletions: Bool) -> AttributedString {
        var out = AttributedString()
        for s in segments {
            switch s.kind {
            case .same:
                out += AttributedString(s.text)
            case .inserted:
                var part = AttributedString(s.text)
                part.backgroundColor = Color.green.opacity(0.28)
                out += part
            case .deleted:
                guard showDeletions else { continue }
                var part = AttributedString(s.text)
                part.backgroundColor = Color.red.opacity(0.18)
                part.strikethroughStyle = .single
                part.foregroundColor = .secondary
                out += part
            }
        }
        return out
    }
}
