import Foundation

public struct DiffPair: Sendable {
    public let old: DiffLine?
    public let new: DiffLine?
    public init(old: DiffLine?, new: DiffLine?) { self.old = old; self.new = new }
}

public enum PresentedRow: Sendable {
    case hunk(String)
    case code(DiffPair)
    case imports([DiffPair])
    case context(UnchangedSection)
}

public enum DiffPresentation {
    /// Import scope can only be established from complete source.
    static func mayBeWhitespaceAndImportsOnly(_ file: FileDiff) -> Bool {
        if ImportRecognition.supports(filename: file.oldPath) ||
           ImportRecognition.supports(filename: file.path) {
            // Only a single hunk starting at the beginning of both files rules
            // out imports that start outside the displayed source.
            guard file.oldPath == file.path,
                  file.hunks.count == 1, let hunk = file.hunks.first,
                  hunk.oldRange?.lowerBound == 0, hunk.newRange?.lowerBound == 0 else { return true }
            if ImportRecognition.mayContainImportInPrefix(hunk.lines, filename: file.path) { return true }
        }
        return file.hunks.allSatisfy { hunk in
            let old = hunk.lines.filter { $0.kind == .deletion }
            let new = hunk.lines.filter { $0.kind == .addition }
            return old.map { $0.text.filter { !$0.isWhitespace } }.joined() ==
                new.map { $0.text.filter { !$0.isWhitespace } }.joined()
        }
    }

    static func mayHaveWhitespaceLines(_ file: FileDiff) -> Bool {
        for hunk in file.hunks {
            var old: [String: String] = [:]
            for line in hunk.lines where line.kind == .deletion {
                let key = line.text.filter { !$0.isWhitespace }
                if key.isEmpty { return true }
                if let previous = old[key], !previous.utf8.elementsEqual(line.text.utf8) { return true }
                old[key] = line.text
            }
            for line in hunk.lines where line.kind == .addition {
                let key = line.text.filter { !$0.isWhitespace }
                if key.isEmpty { return true }
                if let previous = old[key], !previous.utf8.elementsEqual(line.text.utf8) { return true }
            }
        }
        return false
    }

    /// Presentation-only projection. Raw lines, side texts, counts and review
    /// identity stay unchanged; neutral counterparts share both original numbers.
    public static func ignoringWhitespace(in pairs: [DiffPair], file: FileDiff) -> [DiffPair] {
        guard !file.whitespaceChanges.isEmpty else { return pairs }
        let matches = file.whitespaceChanges.pairsByOld
        let blankOld = file.whitespaceChanges.oldBlankLines
        let blankNew = file.whitespaceChanges.newBlankLines
        let pairedNew = file.whitespaceChanges.pairedNewLines
        var result: [DiffPair] = []
        func neutral(_ old: DiffLine?, _ new: DiffLine?) -> DiffPair {
            let oldNumber = old?.oldNumber, newNumber = new?.newNumber
            return DiffPair(
                old: old.map { .init(kind: .context, text: $0.text, oldNumber: oldNumber, newNumber: newNumber) },
                new: new.map { .init(kind: .context, text: $0.text, oldNumber: oldNumber, newNumber: newNumber) })
        }
        func project() {
            let old = pairs.compactMap(\.old), new = pairs.compactMap(\.new)
            let newIndices = Dictionary(uniqueKeysWithValues: new.enumerated().compactMap { index, line -> (Int, Int)? in
                line.newNumber.map { ($0, index) }
            })
            let anchors = old.enumerated().compactMap { index, line -> (old: Int, new: Int)? in
                guard let oldNumber = line.oldNumber else { return nil }
                let newNumber: Int?
                if let matched = matches[oldNumber] {
                    newNumber = matched
                } else if line.kind == .context, !blankOld.contains(oldNumber),
                          let counterpart = line.newNumber, !pairedNew.contains(counterpart), !blankNew.contains(counterpart) {
                    newNumber = counterpart
                } else {
                    newNumber = nil
                }
                guard let newNumber, let newIndex = newIndices[newNumber] else { return nil }
                return (index, newIndex)
            }
            var oldIndex = 0, newIndex = 0
            for anchor in anchors + [(old.count, new.count)] {
                while oldIndex < anchor.old || newIndex < anchor.new {
                    let lhs = oldIndex < anchor.old ? old[oldIndex] : nil
                    let rhs = newIndex < anchor.new ? new[newIndex] : nil
                    let leftBlank = lhs?.oldNumber.map(blankOld.contains) == true
                    let rightBlank = rhs?.newNumber.map(blankNew.contains) == true
                    if leftBlank || rightBlank {
                        result.append(neutral(leftBlank ? lhs : nil, rightBlank ? rhs : nil))
                        if leftBlank { oldIndex += 1 }
                        if rightBlank { newIndex += 1 }
                    } else {
                        result.append(DiffPair(old: lhs, new: rhs))
                        if lhs != nil { oldIndex += 1 }
                        if rhs != nil { newIndex += 1 }
                    }
                }
                if anchor.old < old.count && anchor.new < new.count {
                    result.append(neutral(old[anchor.old], new[anchor.new]))
                }
                oldIndex = anchor.old + 1; newIndex = anchor.new + 1
            }
        }
        project()
        return result
    }

    /// Keeps the paired counterpart for word emphasis while ordering each
    /// contiguous edit as deletions followed by additions in a unified view.
    public static func sourceRows(_ pairs: [DiffPair], layout: DiffLayout) -> [(pair: DiffPair, side: DiffSide?)] {
        guard layout == .unified else { return pairs.map { ($0, nil) } }
        var result: [(pair: DiffPair, side: DiffSide?)] = []
        var changed: [DiffPair] = []
        func flush() {
            result += changed.filter { $0.old != nil }.map { ($0, .old) }
            result += changed.filter { $0.new != nil }.map { ($0, .new) }
            changed.removeAll(keepingCapacity: true)
        }
        for pair in pairs {
            if pair.new?.kind == .context || pair.old?.kind == .context {
                flush()
                result.append((pair, pair.new == nil ? .old : .new))
            } else {
                changed.append(pair)
            }
        }
        flush()
        return result
    }

    public static func rows(for file: FileDiff, oldSource: String? = nil, newSource: String? = nil,
                            resolveContext: Bool = false) -> [PresentedRow] {
        var result: [PresentedRow] = []
        let oldImports = sourceImportNumbers(oldSource, file: file, filename: file.oldPath, side: .old)
        let newImports = sourceImportNumbers(newSource, file: file, filename: file.path, side: .new)
        let sections = Dictionary(uniqueKeysWithValues: file.unchangedSections.map { ($0.beforeHunkIndex, $0) })
        let sourceLines = resolveContext ? oldSource?.components(separatedBy: "\n") : nil
        let sourceCount = sourceLines.map { $0.count - ($0.last == "" ? 1 : 0) } ?? 0
        func appendContext(before hunk: Int) {
            guard let section = sections[hunk] else { return }
            guard let sourceLines, newSource != nil else {
                result.append(.context(section))
                return
            }
            let count = section.count ?? (sourceCount - section.oldStart)
            guard count > 0 else { return }
            if count >= 5 {
                result.append(.context(section))
            } else {
                let pairs = (0..<count).map { offset in
                    let line = DiffLine(kind: .context, text: sourceLines[section.oldStart + offset],
                                        oldNumber: section.oldStart + offset + 1,
                                        newNumber: section.newStart + offset + 1)
                    return DiffPair(old: line, new: line)
                }
                result += foldedRows(pairs: pairs, oldImports: oldImports, newImports: newImports)
            }
        }
        for (index, hunk) in file.hunks.enumerated() {
            appendContext(before: index)
            if !resolveContext { result.append(.hunk(hunk.header)) }
            var pairs: [DiffPair] = [], i = 0
            while i < hunk.lines.count {
                let line = hunk.lines[i]
                if line.kind == .context {
                    pairs.append(DiffPair(old: line, new: line)); i += 1
                } else {
                    var old: [DiffLine] = [], new: [DiffLine] = []
                    while i < hunk.lines.count && hunk.lines[i].kind != .context {
                        if hunk.lines[i].kind == .deletion { old.append(hunk.lines[i]) }
                        else { new.append(hunk.lines[i]) }
                        i += 1
                    }
                    for n in 0..<max(old.count, new.count) {
                        pairs.append(DiffPair(old: n < old.count ? old[n] : nil, new: n < new.count ? new[n] : nil))
                    }
                }
            }
            result += foldedRows(pairs: pairs, oldImports: oldImports, newImports: newImports)
        }
        appendContext(before: file.hunks.count)
        return result
    }

    public static func foldedRows(pairs: [DiffPair], oldImports: Set<Int>,
                                  newImports: Set<Int>) -> [PresentedRow] {
        guard !oldImports.isEmpty || !newImports.isEmpty else { return pairs.map(PresentedRow.code) }
        let oldImports = includingWhitespace(oldImports, lines: pairs.compactMap(\.old), side: .old)
        let newImports = includingWhitespace(newImports, lines: pairs.compactMap(\.new), side: .new)
        var rows: [PresentedRow] = []
        var pending: [DiffPair] = []
        func flush() {
            if !pending.isEmpty { rows.append(.imports(pending)); pending.removeAll(keepingCapacity: true) }
        }
        for pair in pairs {
            let old = pair.old == nil || pair.old?.oldNumber.map(oldImports.contains) == true
            let new = pair.new == nil || pair.new?.newNumber.map(newImports.contains) == true
            if old && new { pending.append(pair) }
            else { flush(); rows.append(.code(pair)) }
        }
        flush()
        return rows
    }

    private static func includingWhitespace(_ imports: Set<Int>, lines: [DiffLine], side: DiffSide) -> Set<Int> {
        guard !imports.isEmpty else { return [] }
        var result: Set<Int> = [], whitespace: [Int] = []
        var followsImport = false
        for line in lines {
            guard let number = side == .old ? line.oldNumber : line.newNumber else { continue }
            if line.text.allSatisfy(\.isWhitespace) {
                if followsImport { whitespace.append(number) }
            } else if imports.contains(number) {
                result.insert(number)
                if followsImport { result.formUnion(whitespace) }
                followsImport = true
                whitespace.removeAll(keepingCapacity: true)
            } else {
                followsImport = false
                whitespace.removeAll(keepingCapacity: true)
            }
        }
        return result
    }

    private static func sourceImportNumbers(_ source: String?, file: FileDiff,
                                            filename: String, side: DiffSide) -> Set<Int> {
        guard ImportRecognition.supports(filename: filename) else { return [] }
        guard let source else {
            let isWholeFile = (file.status == "A" && side == .new) || (file.status == "D" && side == .old)
            guard isWholeFile, let hunk = file.hunks.first, file.hunks.count == 1 else { return [] }
            let expectedKind: LineKind = side == .old ? .deletion : .addition
            guard hunk.lines.enumerated().allSatisfy({ offset, line in
                line.kind == expectedKind && (side == .old ? line.oldNumber : line.newNumber) == offset + 1
            }) else { return [] }
            let body = hunk.lines.map(\.text).joined(separator: "\n")
            let ending = hunk.noFinalNewlineSides.contains(side) ? "" : "\n"
            return ImportRecognition.lineNumbers(in: body + ending, filename: filename)
        }
        let texts = source.components(separatedBy: "\n")
        // The working file can change after Git produced the patch. Never fold
        // lines using source context from a different version of that file.
        guard file.hunks.allSatisfy({ hunk in
            hunk.lines.allSatisfy { line in
                guard let number = side == .old ? line.oldNumber : line.newNumber else { return true }
                return number > 0 && number <= texts.count && texts[number - 1].utf8.elementsEqual(line.text.utf8)
            }
        }) else { return [] }
        return ImportRecognition.lineNumbers(in: source, filename: filename)
    }

    /// Recognized declarations and the whitespace between them in complete source.
    static func importLines(in source: String, filename: String) -> Set<Int> {
        let numbers = ImportRecognition.lineNumbers(in: source, filename: filename)
        guard !numbers.isEmpty else { return [] }
        let lines = source.components(separatedBy: "\n").enumerated().map {
            DiffLine(kind: .context, text: $0.element, oldNumber: $0.offset + 1, newNumber: $0.offset + 1)
        }
        return includingWhitespace(numbers, lines: lines, side: .new)
    }
}

public enum WordDiff {
    private static let tokenPattern = try! NSRegularExpression(pattern: #"[\p{L}\p{N}\p{M}_$]+|\s+|[=<>!&|+\-*/%^~?:]+|[^\p{L}\p{N}\p{M}_$\s]"#)

    private struct Token {
        let text: String
        let range: NSRange
    }

    public static func ranges(old: String, new: String) -> (old: [NSRange], new: [NSRange]) {
        if old == new { return ([], []) }
        // A minified line is one bounded render unit, not a quadratic token matrix.
        guard old.utf16.count <= 16_384, new.utf16.count <= 16_384 else {
            return (old.isEmpty ? [] : [NSRange(location: 0, length: old.utf16.count)],
                    new.isEmpty ? [] : [NSRange(location: 0, length: new.utf16.count)])
        }
        let a = tokenize(old), b = tokenize(new)
        guard a.count <= 512, b.count <= 512 else {
            return (old.isEmpty ? [] : [NSRange(location: 0, length: old.utf16.count)],
                    new.isEmpty ? [] : [NSRange(location: 0, length: new.utf16.count)])
        }
        let width = b.count + 1
        var table = [Int](repeating: 0, count: (a.count + 1) * width)
        if !a.isEmpty && !b.isEmpty {
            for i in stride(from: a.count - 1, through: 0, by: -1) {
                for j in stride(from: b.count - 1, through: 0, by: -1) {
                    table[i * width + j] = a[i].text == b[j].text
                        ? table[(i + 1) * width + j + 1] + 1
                        : max(table[(i + 1) * width + j], table[i * width + j + 1])
                }
            }
        }
        var left: [NSRange] = [], right: [NSRange] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count && j < b.count && a[i].text == b[j].text { i += 1; j += 1 }
            else if i < a.count && (j == b.count || table[(i + 1) * width + j] >= table[i * width + j + 1]) {
                left.append(a[i].range); i += 1
            } else { right.append(b[j].range); j += 1 }
        }
        return (left, right)
    }

    private static func tokenize(_ text: String) -> [Token] {
        // NSString ranges match AppKit's UTF-16 attributed-string coordinates.
        let ns = text as NSString
        return tokenPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            Token(text: ns.substring(with: $0.range), range: $0.range)
        }
    }
}
