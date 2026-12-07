// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "McDiff",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "McDiff", targets: ["McDiff"])],
    dependencies: [
        .package(url: "https://github.com/raspu/Highlightr.git", exact: "2.3.0"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.8.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter", exact: "0.25.10"),
        .package(url: "https://github.com/fwcd/tree-sitter-kotlin", exact: "0.3.8"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-go", exact: "0.25.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-java", exact: "0.23.5"),
        // These upstream PR revisions explicitly compile the grammars' external scanners.
        .package(url: "https://github.com/tree-sitter/tree-sitter-javascript", revision: "8d2992c1071befdc0146e9e1d335d9f50f459030"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-python", revision: "9651b37ae5ee2b9e2fa757d3c6a9a5299b90d105"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-rust", exact: "0.24.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-typescript", exact: "0.23.2")
    ],
    targets: [
        .target(name: "McDiffCore", dependencies: [
            .product(name: "TreeSitter", package: "tree-sitter"),
            .product(name: "TreeSitterGo", package: "tree-sitter-go"),
            .product(name: "TreeSitterJava", package: "tree-sitter-java"),
            .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
            .product(name: "TreeSitterKotlin", package: "tree-sitter-kotlin"),
            .product(name: "TreeSitterPython", package: "tree-sitter-python"),
            .product(name: "TreeSitterRust", package: "tree-sitter-rust"),
            .product(name: "TreeSitterTypeScript", package: "tree-sitter-typescript")
        ]),
        .executableTarget(
            name: "McDiff",
            dependencies: ["McDiffCore", "Highlightr", .product(name: "Markdown", package: "swift-markdown")],
            resources: [.copy("Resources")]),
        .testTarget(name: "McDiffCoreTests", dependencies: ["McDiffCore"]),
        .testTarget(name: "McDiffUITests", dependencies: ["McDiff", "McDiffCore"])
    ],
    swiftLanguageModes: [.v5]
)
