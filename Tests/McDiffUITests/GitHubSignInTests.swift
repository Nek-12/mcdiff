import AppKit
import XCTest
@testable import McDiff

final class GitHubSignInTests: XCTestCase {
    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor
    func testCodeLayoutCopyAndCancellation() async throws {
        _ = NSApplication.shared
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DeviceCodeTransport.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = testGitHubClient(session: session)
        let pasteboard = try XCTUnwrap(NSPasteboard.withUniqueName())
        defer { pasteboard.releaseGlobally() }
        var browserURL: URL?
        var cancellations = 0
        let controller = GitHubSignInController(client: client, onSignedIn: { _ in XCTFail("Unexpected sign-in") },
            onCancelled: { cancellations += 1 }, pasteboard: pasteboard, openBrowser: { browserURL = $0; return true })
        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentView)
        defer { controller.close() }
        let buttons = descendants(content).compactMap { $0 as? NSButton }
        let primary = try XCTUnwrap(buttons.first { $0.keyEquivalent == "\r" })
        let cli = try XCTUnwrap(buttons.first { $0.title == "Use GitHub CLI" })
        let cancel = try XCTUnwrap(buttons.first { $0.keyEquivalent == "\u{1b}" })
        XCTAssertFalse(primary.isEnabled)
        controller.requestCode()
        for _ in 0..<300 where !primary.isEnabled { try await Task.sleep(for: .milliseconds(10)) }
        let labels = descendants(content).compactMap { $0 as? NSTextField }
        let title = try XCTUnwrap(labels.first { $0.stringValue == "Sign in to GitHub" })
        let code = try XCTUnwrap(labels.first { $0.stringValue == "ABCD-EFGH" })
        let expiry = try XCTUnwrap(labels.first { $0.stringValue.hasPrefix("Code expires at ") })
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(expiry.font).pointSize, 14)
        XCTAssertLessThan(content.bounds.width, 400)
        XCTAssertNil(browserURL)
        XCTAssertNil(pasteboard.string(forType: .string))
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            content.layoutSubtreeIfNeeded()
            let codeFrame = code.convert(code.bounds, to: content)
            let closeFrame = cancel.convert(cancel.bounds, to: content)
            let mainFrame = primary.convert(primary.bounds, to: content)
            let localFrame = cli.convert(cli.bounds, to: content)
            XCTAssertEqual(cancel.borderShape, .circle)
            XCTAssertEqual(closeFrame.width, closeFrame.height, accuracy: 1)
            XCTAssertTrue(content.bounds.contains(closeFrame))
            for view in [title, code, expiry, primary, cli] {
                XCTAssertEqual(view.convert(view.bounds, to: content).midX, content.bounds.midX, accuracy: 1)
            }
            XCTAssertGreaterThanOrEqual(mainFrame.height, 40)
            XCTAssertEqual(mainFrame.height, localFrame.height, accuracy: 1)
            XCTAssertGreaterThan(mainFrame.width, content.bounds.width * 0.8)
            XCTAssertGreaterThanOrEqual(codeFrame.width, code.intrinsicContentSize.width)
            XCTAssertEqual(mainFrame.width, localFrame.width, accuracy: 1)
            XCTAssertGreaterThan(mainFrame.minY, localFrame.maxY)
            let expiryFrame = expiry.convert(expiry.bounds, to: content)
            XCTAssertGreaterThan(codeFrame.minY, expiryFrame.maxY)
            XCTAssertGreaterThan(expiryFrame.minY, mainFrame.maxY)
            XCTAssertFalse(window.isVisible)
        }
        primary.performClick(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), "ABCD-EFGH")
        XCTAssertEqual(browserURL?.absoluteString, "https://github.com/login/device")
        XCTAssertFalse(primary.isEnabled)
        XCTAssertFalse(cli.isEnabled)
        XCTAssertTrue(cancel.isEnabled)
        cancel.performClick(nil)
        XCTAssertEqual(cancellations, 1)
    }
}

private final class DeviceCodeTransport: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTAssertEqual(request.url?.path, "/login/device/code")
        let data = Data("""
        {"device_code":"test-device","user_code":"ABCD-EFGH","verification_uri":"https://github.com/login/device",
         "expires_in":900,"interval":5}
        """.utf8)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200,
            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
