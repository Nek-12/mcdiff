import AppKit
import McDiffCore
import XCTest
@testable import McDiff

final class ToolbarAvatarTests: XCTestCase {
    @MainActor
    func testAvatarIsCircularAndKeepsItsColor() throws {
        func bitmap(_ image: NSImage) throws -> NSBitmapImageRep {
            NSBitmapImageRep(cgImage: try XCTUnwrap(
                image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        }
        func center(_ image: NSBitmapImageRep) throws -> NSColor {
            try XCTUnwrap(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        }
        let source = sourceImage()
        let avatar = ReviewWindowController.toolbarAvatar(from: source)
        let result = try bitmap(avatar)
        XCTAssertFalse(avatar.isTemplate)
        XCTAssertEqual(try XCTUnwrap(result.colorAt(x: 0, y: 0)).alphaComponent, 0)
        // Compare both rasterized colors under the same display profile.
        let expected = try center(bitmap(source))
        let actual = try center(result)
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.01)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.01)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.01)
        XCTAssertEqual(actual.alphaComponent, 1)
    }

    @MainActor
    func testAvatarRendersAt24PointsCenteredInNativeGlassButton() throws {
        _ = NSApplication.shared
        let controller = ReviewWindowController(github: GitHubClient(
            clientID: "test", credentials: AvatarCredentials()))
        let window = try XCTUnwrap(controller.window)
        window.isReleasedWhenClosed = false
        defer { window.delegate = nil; controller.close() }
        let item = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "account" })
        let avatar = ReviewWindowController.toolbarAvatar(from: sourceImage())
        item.image = avatar
        let chrome = try XCTUnwrap(window.contentView?.superview)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            chrome.layoutSubtreeIfNeeded()
            let button = try XCTUnwrap(descendants(chrome).compactMap { $0 as? NSButton }
                .first { $0.image === avatar })
            XCTAssertNil(item.view, "The system must generate the toolbar button.")
            XCTAssertTrue(item.isBordered)
            XCTAssertTrue(button.isBordered)
            let imageRect = try XCTUnwrap(button.cell).imageRect(forBounds: button.bounds)
            XCTAssertEqual(imageRect.size, NSSize(width: 24, height: 24))
            XCTAssertTrue(button.bounds.contains(imageRect))
            XCTAssertEqual(imageRect.midX, button.bounds.midX)
            XCTAssertEqual(imageRect.midY, button.bounds.midY)
            XCTAssertFalse(window.isVisible)
        }
    }

    @MainActor
    private func sourceImage() -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).setFill()
            rect.fill()
            return true
        }
    }

    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}

private struct AvatarCredentials: GitHubCredentialStore {
    func load() throws -> Data? { nil }
    func save(_ data: Data?) throws {}
}
