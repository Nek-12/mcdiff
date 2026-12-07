import Foundation
import TreeSitter
import TreeSitterGo
import TreeSitterJava
import TreeSitterJavaScript
import TreeSitterKotlin
import TreeSitterPython
import TreeSitterRust
import TreeSitterTSX
import TreeSitterTypeScript

enum ImportRecognition {
    private enum Grammar {
        case go, java, javascript, kotlin, python, rust, ts, tsx

        init?(filename: String) {
            switch (filename as NSString).pathExtension.lowercased() {
            case "kt", "kts": self = .kotlin
            case "java": self = .java
            case "go": self = .go
            case "rs": self = .rust
            case "py", "pyi": self = .python
            case "ts": self = .ts
            case "tsx": self = .tsx
            case "js", "jsx", "mjs", "cjs": self = .javascript
            default: return nil
            }
        }

        var language: OpaquePointer? {
            switch self {
            case .go: tree_sitter_go()
            case .java: tree_sitter_java()
            case .javascript: tree_sitter_javascript()
            case .kotlin: tree_sitter_kotlin()
            case .python: tree_sitter_python()
            case .rust: tree_sitter_rust()
            case .ts: tree_sitter_typescript()
            case .tsx: tree_sitter_tsx()
            }
        }

        func isImport(_ type: String) -> Bool {
            switch self {
            case .go: type == "package_clause" || type == "import_declaration"
            case .java: type == "package_declaration" || type == "import_declaration"
            case .kotlin: type == "package_header" || type == "import_header"
            case .python: type == "import_statement" || type == "import_from_statement" || type == "future_import_statement"
            case .rust: type == "use_declaration"
            case .javascript, .ts, .tsx: type == "import_statement"
            }
        }

        func mayContainImports(in source: String) -> Bool {
            // Every eligible grammar production has a literal keyword. Any
            // occurrence is enough to defer the decision to the parser.
            switch self {
            case .go, .java, .kotlin: source.contains("import") || source.contains("package")
            case .rust: source.contains("use")
            case .javascript, .python, .ts, .tsx: source.contains("import")
            }
        }
    }

    static func supports(filename: String) -> Bool {
        Grammar(filename: filename) != nil
    }

    /// Kotlin and Java declarations eligible for folding begin with a required
    /// keyword; any Java package annotation makes its declaration ineligible.
    static func mayContainImportInPrefix(_ lines: [DiffLine], filename: String) -> Bool {
        switch Grammar(filename: filename) {
        case .kotlin, .java: return lines.contains { Grammar.kotlin.mayContainImports(in: $0.text) }
        default: return true
        }
    }

    /// One-based lines occupied by complete, standalone declarations in complete comparison-side source.
    static func lineNumbers(in source: String, filename: String) -> Set<Int> {
        guard let grammar = Grammar(filename: filename), grammar.mayContainImports(in: source) else { return [] }
        let bytes = Array(source.utf8)
        guard let size = UInt32(exactly: bytes.count), let parser = ts_parser_new() else { return [] }
        defer { ts_parser_delete(parser) }
        guard ts_parser_set_language(parser, grammar.language) else {
            assertionFailure("Incompatible Tree-sitter grammar for \(filename)")
            return []
        }
        let tree = bytes.withUnsafeBufferPointer {
            $0.baseAddress?.withMemoryRebound(to: CChar.self, capacity: $0.count) {
                ts_parser_parse_string(parser, nil, $0, size)
            }
        }
        guard let tree else { return [] }
        defer { ts_tree_delete(tree) }

        var numbers: Set<Int> = []
        var scopes = [ts_tree_root_node(tree)]
        while let scope = scopes.popLast() {
            var child = ts_node_named_child(scope, 0)
            while !ts_node_is_null(child) {
                let type = nodeType(child)
                if grammar.isImport(type) {
                    // Python can recover an unexpectedly indented import as a module child.
                    if (grammar != .python || ts_node_start_point(child).column == 0),
                       let lines = standaloneLines(child, bytes: bytes) {
                        numbers.formUnion(lines)
                    }
                } else if grammar == .rust, type == "mod_item" {
                    let body = ts_node_child_by_field_name(child, "body", 4)
                    if !ts_node_is_null(body) { scopes.append(body) }
                } else if grammar == .kotlin, type == "import_list" {
                    scopes.append(child)
                }
                // Recovery can promote text inside an unclosed comment, literal,
                // or block to a seemingly valid sibling. Scope past the error is uncertain.
                if ts_node_has_error(child) { break }
                child = ts_node_next_named_sibling(child)
            }
        }
        return numbers
    }

    private static func nodeType(_ node: TSNode) -> String {
        String(cString: ts_node_type(node))
    }

    private static func standaloneLines(_ node: TSNode, bytes: [UInt8]) -> ClosedRange<Int>? {
        let childCount = ts_node_child_count(node)
        guard childCount > 0, !ts_node_has_error(node) else { return nil }
        // Kotlin can attach a standalone following comment to the declaration.
        // Trim it from the syntax span, then check whether it shares a source line.
        var lastToken = ts_node_child(node, childCount - 1)
        while !ts_node_is_null(lastToken), nodeType(lastToken).hasSuffix("comment") {
            lastToken = ts_node_prev_sibling(lastToken)
        }
        guard !ts_node_is_null(lastToken) else { return nil }
        let endPoint = ts_node_end_point(lastToken)
        let endByte = Int(ts_node_end_byte(lastToken))
        func horizontalWhitespace(_ byte: UInt8) -> Bool {
            byte == 0x20 || byte == 0x09 || byte == 0x0D || byte == 0x0C
        }
        var start = Int(ts_node_start_byte(node))
        while start > 0 && bytes[start - 1] != 0x0A {
            guard horizontalWhitespace(bytes[start - 1]) else { return nil }
            start -= 1
        }
        var end = endByte
        var semicolon = false
        while endPoint.column > 0, end < bytes.count, bytes[end] != 0x0A {
            if bytes[end] == 0x3B, !semicolon { semicolon = true }
            else if !horizontalWhitespace(bytes[end]) { return nil }
            end += 1
        }
        guard !containsNonImportContent(node, before: endByte) else { return nil }
        let firstLine = Int(ts_node_start_point(node).row) + 1
        let lastLine = Int(endPoint.row) + (endPoint.column == 0 ? 0 : 1)
        return firstLine <= lastLine ? firstLine...lastLine : nil
    }

    private static func containsNonImportContent(_ node: TSNode, before offset: Int) -> Bool {
        // Leaving the whole declaration visible preserves comments within a multiline
        // import and Java package annotations, including their edit/review status.
        var pending = [ts_node_named_child(node, 0)]
        while let child = pending.popLast() {
            guard !ts_node_is_null(child), ts_node_start_byte(child) < offset else { continue }
            let type = nodeType(child)
            if type.hasSuffix("comment") || type.hasSuffix("annotation") { return true }
            pending.append(ts_node_next_named_sibling(child))
            pending.append(ts_node_named_child(child, 0))
        }
        return false
    }
}
