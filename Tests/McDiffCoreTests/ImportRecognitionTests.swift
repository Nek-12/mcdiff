import XCTest
@testable import McDiffCore

final class ImportRecognitionTests: XCTestCase {
    func testRustImportsBelongToFileOrModuleScope() {
        let source = """
            use foo::bar;
            mod nested {
                pub(crate) use foo::{
                    bar,
                    baz,
                };
                fn local() {
                    use hidden::in_function;
                    let closure = || {
                        use hidden::in_closure;
                    };
                }
            }
            macro_call! {
                use hidden::in_macro;
            }
            const TEXT: &str = r#"
            use hidden::in_string;
            "#;
            fn inline() { use hidden::inline; }
            """
        XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: "lib.rs"), [1, 3, 4, 5, 6])
    }

    func testPythonOnlyFoldsStandaloneModuleImports() {
        let source = """
            from __future__ import annotations
            from .tools import (
                alpha as beta,
                gamma,
            )
            def f():
                import hidden
            class C:
                import hidden
            if condition:
                import hidden
            if condition: import hidden
            import alongside; f()
            import with_comment # explanation
            blob = '''
            import hidden
            '''
            import after
            """
        for filename in ["module.py", "module.pyi"] {
            XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: filename), [1, 2, 3, 4, 5, 18])
        }
    }

    func testPythonRecoveryDoesNotTreatUnexpectedIndentationAsModuleScope() {
        let source = """
                import unexpectedly_indented
            import top
            def broken(
                import hidden
            import after
            """
        XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: "module.py"), [2])
    }

    func testKotlinAndJavaKeepCommentsStringsAndPackageAnnotationsVisible() {
        let kotlin = #"""
            package project.gradle
            import path.`when` as actual
            /* import fake.comment */
            val glob = "src/**/*.kt"
            val text = """
            import fake.string
            """
            fun use() {
                import(fake.local)
            }
            """#
        for filename in ["build.gradle.kts", "Build.kt"] {
            XCTAssertEqual(ImportRecognition.lineNumbers(in: kotlin, filename: filename), [1, 2])
        }
        let java = #"""
            @Deprecated
            package demo;
            import java.util.List;
            import static java.lang.Math.*;
            /* import fake.Comment; */
            class Demo {
                String literal = """
                import fake.TextBlock;
                """;
                void local() {
                    import fake.Local;
                }
            }
            """#
        XCTAssertEqual(ImportRecognition.lineNumbers(in: java, filename: "Demo.java"), [3, 4])
    }

    func testKotlinStandaloneCommentsBreakFoldsWithoutHidingAdjacentDeclarations() {
        let source = """
            package sample
            
            // Why
            
            import sample.Type
            
            /* A standalone comment */
            import sample.Other // Same line
            import sample./* Mixed into a declaration */Another
            import sample.Final
            """
        XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: "sample.kt"), [1, 5, 10])
    }

    func testGoGroupedImportsRawPathsAndCommentBoundaries() {
        let source = """
            package main
            import (
                _ `example.org/é`
                . "net/http"
            )
            import "C" // cgo preamble
            import (
                // explanation
                "bytes"
            )
            var s = `
            import "hidden"
            `
            func f() {
                import "hidden"
            }
            """
        XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: "main.go"), [1, 2, 3, 4, 5])
    }

    func testJavaScriptTypescriptAndJSXRecognizeStaticModuleImports() {
        let source = """
            import "side-effects";
            import Value from "value";
            const source = `
            import fake from "template";
            `;
            const match = /import fake from "regex"/;
            function f() {
                import("dynamic").then(use);
                import fake from "local";
            }
            import ("also-dynamic");
            import Compound from "same-line"; f();
            """
        for name in ["test.js", "test.jsx", "test.cjs", "test.mjs", "test.ts", "test.tsx"] {
            XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: name), [1, 2], name)
        }
        let tsx = """
            import type { UI } from "ui";
            const component = <div>
                import text from "jsx";
            </div>;
            """
        XCTAssertEqual(ImportRecognition.lineNumbers(in: tsx, filename: "test.tsx"), [1])
    }

    func testMalformedImportsStayVisibleWithAdjacentValidImports() {
        for (name, source) in [
            ("test.rs", "use ordinary;\nuse broken::{\n"),
            ("test.py", "import ordinary\nfrom broken import (\n"),
            ("test.ts", "import 'ordinary';\nimport { broken } from '\n"),
            ("test.go", "import \"ordinary\"\nimport (\n"),
            ("test.java", "import a.Ordinary;\nimport b.Broken\n"),
            ("test.kts", "import a.Ordinary\n\nfun broken(\n")
        ] {
            XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: name), [1], name)
        }
        XCTAssertEqual(ImportRecognition.lineNumbers(in: "import a.Ordinary\nimport b.\n",
                                                      filename: "test.kts"), [])
    }

    func testImportsAfterUnclosedLiteralsOrCommentsStayVisibleDuringRecovery() {
        for (filename, source) in [
            ("lib.rs", "use ordinary;\nconst TEXT: &str = r#\"\nuse fake::first;\nuse fake::second;\n"),
            ("Test.java", "import regular.Type;\n/* unfinished\nimport fake.First;\nimport fake.Second;\nclass Example {}\n"),
            ("test.js", "import 'ordinary';\nconst text = `\nimport fake from \"first\";\nimport fake from \"second\";\n")
        ] {
            XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: filename), [1], filename)
        }
    }

    func testByteCoordinatesHandleCRLFAndUnicode() {
        let source = "use café::é;\r\nconst É: &str = \"é\";\r\nuse éclair::à;"
        XCTAssertEqual(ImportRecognition.lineNumbers(in: source, filename: "lib.rs"), [1, 3])
    }
}
