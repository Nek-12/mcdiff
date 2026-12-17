import AppKit
import XCTest
@testable import McDiff
@testable import McDiffCore

final class HomeIntegrationTests: XCTestCase {
    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor
    private func waitFor(_ predicate: () -> Bool) async {
        for _ in 0..<400 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for Home")
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func profileSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProfileTransport.self]
        return URLSession(configuration: configuration)
    }

    @MainActor
    func testChangedCLITokenWhileOpeningPRClearsPreviousProfileAndInbox() async throws {
        _ = NSApplication.shared
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = profileSession()
        defer { session.invalidateAndCancel() }
        let cli = TestCLISession()
        let local = GitHubLocalAuth(choice: { .automatic }, remember: { _ in XCTFail("Unexpected change") },
                                    credential: { (await cli.token, .githubCLI) })
        let client = GitHubClient(clientID: "test", session: session, credentials: EmptyHomeCredentials(),
                                  localAuth: local)
        let controller = ReviewWindowController(github: client)
        let window = try XCTUnwrap(controller.window)
        defer { window.delegate = nil; controller.close() }
        let store = try ReviewStore(directory: directory)
        try store.savePreferences(ReviewPreferences(repositoryMappings: ["org/repo": directory.path]))
        controller.start(store: store, arguments: [])
        await waitFor { controller.home.inbox.count == 1 && !controller.home.isLoading }
        let pr = try XCTUnwrap(controller.home.inbox.item(at: 0))
        XCTAssertNotNil(controller.accountPopover)
        await cli.switchAccount()
        controller.openPR(pr.pr.url)
        await waitFor { controller.reviewDestination.phase == .failed }
        controller.showHome()
        XCTAssertNil(controller.accountPopover)
        XCTAssertEqual(controller.home.inbox.count, 0)
        XCTAssertEqual(controller.home.table.numberOfRows, 0)
        XCTAssertNil(window.attachedSheet)
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    func testSignedInAvatarOffersProfileBeforeStartingAnotherSignIn() async throws {
        _ = NSApplication.shared
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = profileSession()
        defer { session.invalidateAndCancel() }
        let local = GitHubLocalAuth(choice: { .automatic }, remember: { _ in XCTFail("Unexpected change") },
                                    credential: { ("test", .githubCLI) })
        let client = GitHubClient(clientID: "test", session: session, credentials: EmptyHomeCredentials(),
                                  localAuth: local)
        let controller = ReviewWindowController(github: client)
        let window = try XCTUnwrap(controller.window)
        defer { window.delegate = nil; controller.close() }
        controller.start(store: try ReviewStore(directory: directory), arguments: [])
        let item = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "account" })
        await waitFor { item.label.contains("@reviewer") && !controller.home.isLoading }
        XCTAssertEqual(item.toolTip, "GitHub account (@reviewer)")
        let popover = try XCTUnwrap(controller.accountPopover)
        XCTAssertFalse(popover.isShown)
        let profile = try XCTUnwrap(popover.contentViewController as? GitHubProfileController)
        let labels = descendants(profile.view).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertEqual(labels, ["@reviewer", "Signed in with GitHub CLI"])
        let change = try XCTUnwrap(descendants(profile.view).compactMap { $0 as? NSButton }.first)
        XCTAssertEqual(change.title, "Sign in with another account…")
        XCTAssertTrue(change.isEnabled)
        XCTAssertNotNil(change.action)
        XCTAssertNil(window.attachedSheet)
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    func testProfileKeepsLongLoginAndAccountButtonCenteredWhenPhotoLoads() throws {
        _ = NSApplication.shared
        let name = String(repeating: "w", count: 39)
        let user = try JSONDecoder().decode(GitHubUser.self, from: Data(#"{"login":"\#(name)"}"#.utf8))
        var switches = 0
        let profile = GitHubProfileController(user: user) { switches += 1 }
        let view = try XCTUnwrap(profile.view)
        view.setFrameSize(profile.preferredContentSize)
        let fields = descendants(view).compactMap { $0 as? NSTextField }
        let login = try XCTUnwrap(fields.first { $0.stringValue == "@\(name)" })
        let method = try XCTUnwrap(fields.first { $0.stringValue == "Signed in with a device code" })
        let change = try XCTUnwrap(descendants(view).compactMap { $0 as? NSButton }.first)
        XCTAssertEqual(login.toolTip, login.stringValue)
        XCTAssertEqual(change.borderShape, .capsule)
        XCTAssertNotNil(change.image)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            view.appearance = NSAppearance(named: appearance)
            for image in [Icons.image(.account), NSImage(size: NSSize(width: 256, height: 256))] {
                profile.avatar.image = image
                view.layoutSubtreeIfNeeded()
                let frames = [profile.avatar, login, method, change].map { $0.convert($0.bounds, to: view) }
                for frame in frames {
                    XCTAssertTrue(view.bounds.contains(frame))
                    XCTAssertEqual(frame.midX, view.bounds.midX, accuracy: 1)
                }
                for (above, below) in zip(frames, frames.dropFirst()) {
                    XCTAssertGreaterThan(above.minY, below.maxY)
                }
                XCTAssertGreaterThanOrEqual(change.frame.width, change.intrinsicContentSize.width)
                XCTAssertGreaterThanOrEqual(change.frame.height, 40)
                XCTAssertGreaterThanOrEqual(method.frame.width, method.intrinsicContentSize.width)
            }
        }
        XCTAssertEqual(profile.avatar.frame.size, NSSize(width: 64, height: 64))
        XCTAssertEqual(switches, 0)
        change.performClick(nil)
        XCTAssertEqual(switches, 1)
    }

    @MainActor
    func testGitHubCLIButtonAllowsRetryAndKeepsDeviceSignInAvailable() async throws {
        _ = NSApplication.shared
        let controller = GitHubSignInController(client: testGitHubClient(), onSignedIn: { _ in
            XCTFail("No local account was supplied")
        })
        let window = try XCTUnwrap(controller.window)
        defer { controller.close() }
        let content = try XCTUnwrap(window.contentView)
        let controls = descendants(content).compactMap { $0 as? NSButton }
        let cli = try XCTUnwrap(controls.first { $0.title == "Use GitHub CLI" })
        let retry = try XCTUnwrap(controls.first { $0.title == "Copy code & continue" })
        cli.performClick(nil)
        await waitFor { retry.title == "Get a new code" && retry.isEnabled }
        XCTAssertTrue(cli.isEnabled)
        XCTAssertTrue(descendants(content).compactMap { $0 as? NSTextField }
            .contains { $0.stringValue.contains("gh auth login") })
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            content.layoutSubtreeIfNeeded()
            XCTAssertTrue(content.bounds.contains(cli.convert(cli.bounds, to: content)))
            XCTAssertGreaterThanOrEqual(cli.frame.width, cli.intrinsicContentSize.width)
            XCTAssertFalse(window.isVisible)
        }
    }

    @MainActor
    func testFreshStartIgnoresRecentAndOffersSignedOutHomeAndLocalComparison() async throws {
        _ = NSApplication.shared
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ReviewStore(directory: directory)
        try store.savePreferences(ReviewPreferences(recentComparisons: [
            ComparisonRequest(repository: "/nonexistent", base: "main")
        ]))
        let controller = ReviewWindowController(github: GitHubClient(clientID: "test", credentials: EmptyHomeCredentials()))
        controller.start(store: store, arguments: [])
        let window = try XCTUnwrap(controller.window)
        window.isReleasedWhenClosed = false
        defer { window.delegate = nil; controller.close() }
        await waitFor { window.toolbar?.items.contains { $0.label == "Sign in to GitHub" } == true }
        let account = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "account" })
        XCTAssertNotNil(account.action)
        XCTAssertNil(controller.accountPopover)
        XCTAssertEqual(controller.screen, .home)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(controller.home.inbox.count, 0)
        XCTAssertTrue(window.toolbar!.items.contains { $0 === controller.home.searchItem })
        XCTAssertFalse(window.toolbar!.items.contains { $0.itemIdentifier.rawValue == "navigation" })
        XCTAssertTrue(window.toolbar!.items.compactMap { $0 as? NSToolbarItemGroup }
            .flatMap(\.subitems).contains { $0.label == "Open comparison" && $0.isEnabled })
        let hiddenAction = NSMenuItem(title: "", action: NSSelectorFromString("markAndNext"), keyEquivalent: "")
        XCTAssertFalse(controller.validateMenuItem(hiddenAction))
        controller.perform(NSSelectorFromString("markAndNext"))
        XCTAssertEqual(controller.screen, .home)
    }

    @MainActor
    func testHomeResumeRetainsViewportScroll() async throws {
        _ = NSApplication.shared
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await Task.detached {
            _ = try ProcessRunner.run("/usr/bin/git", ["init", "-b", "main"], directory: directory.path)
            _ = try ProcessRunner.run("/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com",
                "commit", "--allow-empty", "-m", "Initial"], directory: directory.path)
        }.value
        try (1...400).map { "let value\($0) = \($0)" }.joined(separator: "\n")
            .write(to: directory.appendingPathComponent("code.swift"), atomically: true, encoding: .utf8)
        let store = try ReviewStore(directory: directory.appendingPathComponent(".review"))
        let controller = ReviewWindowController(github: GitHubClient(clientID: "test", credentials: EmptyHomeCredentials()))
        controller.start(store: store, arguments: ["--repo", directory.path])
        await waitFor { controller.isReviewReady }
        let window = try XCTUnwrap(controller.window)
        window.isReleasedWhenClosed = false
        defer { window.delegate = nil; controller.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let viewport = try XCTUnwrap(descendants(window.contentView!).compactMap { $0 as? DiffViewport }.first)
        viewport.scroll.contentView.scroll(to: NSPoint(x: 0, y: 750))
        viewport.scroll.reflectScrolledClipView(viewport.scroll.contentView)
        let before = viewport.scroll.contentView.bounds.origin
        let rows = viewport.table.numberOfRows
        controller.showHome()
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.screen, .home)
        XCTAssertFalse(controller.home.view.isHidden)
        controller.resumeReview()
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.screen, .review)
        XCTAssertEqual(viewport.scroll.contentView.bounds.origin, before)
        XCTAssertEqual(viewport.table.numberOfRows, rows)
        XCTAssertTrue(controller.home.view.isHidden)
        XCTAssertNotNil(controller.home.resumeTitle)
    }

    @MainActor
    func testAccountResetDiscardsInflightHomeResults() async throws {
        _ = NSApplication.shared
        let loader = DeferredHomeLoader()
        let home = PRHomeController { _, _ in try await loader.load() }
        home.refresh()
        for _ in 0..<100 {
            if await loader.waiting { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        home.setUnavailable("Sign in to GitHub", clearResults: true)
        await loader.finish([PRSummary(pr: try GitHubPR.parse("https://github.com/org/repo/pull/1"),
            title: "Private PR", createdAt: Date(), isDraft: true)])
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(home.isLoading)
        XCTAssertEqual(home.inbox.count, 0)
        XCTAssertEqual(home.table.numberOfRows, 0)
    }

    @MainActor
    func testWindowPRPasteUsesTheCanonicalURLParserWithoutTouchingTheRealClipboard() throws {
        let pasteboard = try XCTUnwrap(NSPasteboard.withUniqueName())
        defer { pasteboard.releaseGlobally() }
        let drop = PRDropView(frame: .zero, pasteboard: pasteboard)
        var opened: [String] = []
        drop.onPaste = { opened.append($0) }
        let menuItem = NSMenuItem(title: "Paste", action: #selector(PRDropView.paste(_:)), keyEquivalent: "v")

        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("https://github.com/owner/repo/pull/42", forType: .string))
        XCTAssertTrue(drop.validateMenuItem(menuItem))
        drop.paste(nil)
        XCTAssertEqual(opened, ["https://github.com/owner/repo/pull/42"])

        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("https://example.com/not-a-pull-request", forType: .string))
        XCTAssertFalse(drop.validateMenuItem(menuItem))
        drop.paste(nil)
        XCTAssertEqual(opened, ["https://github.com/owner/repo/pull/42"])
    }
}

private actor TestCLISession {
    var token = "test"
    func switchAccount() { token = "different" }
}

private final class ProfileTransport: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let body: String
        switch request.url?.path {
        case "/user": body = #"{"login":"reviewer"}"#
        case "/search/issues":
            body = """
            {"total_count":1,"incomplete_results":false,"items":[
                {"html_url":"https://github.com/org/repo/pull/42","title":"Private PR",
                 "created_at":"2026-09-20T10:00:00Z","draft":false}
            ]}
            """
        default:
            XCTFail("Opening the profile should not request a device code")
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200,
            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private struct EmptyHomeCredentials: GitHubCredentialStore {
    func load() throws -> Data? { nil }
    func save(_ data: Data?) throws {}
}

private actor DeferredHomeLoader {
    private var continuation: CheckedContinuation<PRPage, Error>?
    var waiting: Bool { continuation != nil }
    func load() async throws -> PRPage {
        try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func finish(_ rows: [PRSummary]) {
        continuation?.resume(returning: PRPage(items: rows, totalCount: rows.count))
        continuation = nil
    }
}
