import AppKit
import McDiffCore

@MainActor
final class GitHubSignInController: NSWindowController, NSWindowDelegate {
    private let client: GitHubClient
    private let onSignedIn: (GitHubUser) -> Void
    private let onCancelled: () -> Void
    private var completed = false
    private let pasteboard: NSPasteboard
    private let openBrowser: (URL) -> Bool
    private var task: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var authorization: GitHubDeviceAuthorization?
    private let code = Style.label("")
    private let detail = Style.label("", size: 15, weight: .medium)
    private let message = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private static let continueTitle = "Copy code & continue"
    private lazy var primary = Style.accountButton(Self.continueTitle, icon: .copy, target: self, action: #selector(continueSignIn))
    private lazy var local = Style.accountButton("Use GitHub CLI", icon: .terminal, target: self, action: #selector(useLocalAccount))

    init(client: GitHubClient, onSignedIn: @escaping (GitHubUser) -> Void,
         onCancelled: @escaping () -> Void = {},
         pasteboard: NSPasteboard = .general,
         openBrowser: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.client = client
        self.onSignedIn = onSignedIn
        self.onCancelled = onCancelled
        self.pasteboard = pasteboard
        self.openBrowser = openBrowser
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Sign in to GitHub"
        window.delegate = self
        configureSheet(window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configureSheet(_ window: NSWindow) {
        let root = NSView()
        window.contentView = root
        let cancel = Style.button("", target: self, action: #selector(cancelSignIn))
        cancel.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        cancel.imagePosition = .imageOnly
        cancel.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        cancel.borderShape = .circle
        cancel.tintProminence = .none
        cancel.toolTip = "Cancel GitHub sign-in"
        cancel.setAccessibilityLabel("Cancel GitHub sign-in")
        cancel.keyEquivalent = "\u{1b}"
        cancel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(cancel)

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let title = Style.label(window.title, size: 21, weight: .semibold)
        let hint = Style.label("Use a one-time code or your local account.", color: .secondaryLabelColor)
        let heading = Style.stack([icon, title, hint], orientation: .vertical, spacing: 6)
        heading.alignment = .centerX

        let panel = SignInCodePanel()
        code.isSelectable = true
        code.alignment = .center
        code.setAccessibilityLabel("GitHub sign-in code")
        message.font = .systemFont(ofSize: 13)
        message.alignment = .center
        message.isSelectable = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let feedback = Style.stack([spinner, code, detail, message], orientation: .vertical, spacing: 6)
        feedback.alignment = .centerX
        feedback.detachesHiddenViews = true
        feedback.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(feedback)

        primary.keyEquivalent = "\r"
        primary.tintProminence = .primary
        local.toolTip = "Use the local GitHub token or the active gh account for github.com"
        let actions = Style.stack([primary, local], orientation: .vertical, spacing: 10)
        let content = Style.stack([heading, panel, actions], orientation: .vertical, spacing: 20)
        content.alignment = .centerX
        Style.pin(content, in: root, inset: 24)
        NSLayoutConstraint.activate([
            cancel.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            cancel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            cancel.widthAnchor.constraint(equalTo: cancel.heightAnchor),
            cancel.heightAnchor.constraint(equalToConstant: 26),
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            content.widthAnchor.constraint(equalToConstant: 324),
            panel.widthAnchor.constraint(equalTo: content.widthAnchor),
            panel.heightAnchor.constraint(equalToConstant: 92),
            feedback.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            feedback.centerYAnchor.constraint(equalTo: panel.centerYAnchor),
            message.widthAnchor.constraint(equalToConstant: 296),
            code.widthAnchor.constraint(lessThanOrEqualToConstant: 296),
            primary.widthAnchor.constraint(equalTo: content.widthAnchor),
            local.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        setLoading("Getting a sign-in code…")
        window.setContentSize(root.fittingSize)
    }

    func present(on parent: NSWindow) {
        guard let window, window.sheetParent == nil, !window.isVisible else { return }
        parent.beginSheet(window) { [weak self] _ in self?.stop() }
        requestCode()
    }

    @objc func requestCode() {
        guard task == nil else { return }
        setLoading("Getting a sign-in code…")
        task = Task { [weak self, client] in
            do {
                let authorization = try await client.beginSignIn()
                try Task.checkCancellation()
                self?.showCode(authorization)
            } catch {
                guard !Task.isCancelled else { return }
                self?.showError(error.localizedDescription)
            }
        }
    }

    private func showCode(_ authorization: GitHubDeviceAuthorization) {
        task = nil
        self.authorization = authorization
        code.attributedStringValue = NSAttributedString(string: authorization.userCode, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 28, weight: .semibold), .kern: 2, .foregroundColor: NSColor.labelColor
        ])
        detail.stringValue = "Code expires at \(authorization.expiresAt.formatted(date: .omitted, time: .shortened))"
        code.isHidden = false
        detail.isHidden = false
        message.isHidden = true
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        primary.isEnabled = true
        Style.animateStateChange(window?.contentView)
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, authorization.expiresAt.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.showError("This code has expired. Request a new code to continue.")
        }
    }

    @objc private func continueSignIn() {
        guard task == nil, let authorization else { return }
        guard authorization.expiresAt > Date() else {
            showError(GitHubError.expiredAuthorization.localizedDescription)
            return
        }
        pasteboard.clearContents()
        guard pasteboard.setString(authorization.userCode, forType: .string) else {
            showError("The sign-in code couldn’t be copied. Retry to request a new code.")
            return
        }
        guard openBrowser(authorization.verificationURL) else {
            showError("GitHub couldn’t open in your browser. Check your default browser, then retry.")
            return
        }
        expiryTask?.cancel()
        detail.stringValue = "Code copied. Waiting for GitHub…"
        primary.isEnabled = false
        finishSignIn { [client] in try await client.completeSignIn(authorization) }
    }

    @objc private func useLocalAccount() {
        stop()
        setLoading("Checking your local GitHub account…")
        finishSignIn { [client] in try await client.signInWithGitHubCLI() }
    }

    private func finishSignIn(_ operation: @escaping () async throws -> GitHubUser) {
        local.isEnabled = false
        task = Task { [weak self] in
            do {
                let user = try await operation()
                try Task.checkCancellation()
                guard let self else { return }
                self.completed = true
                self.close()
                self.onSignedIn(user)
            } catch {
                guard !Task.isCancelled else { return }
                self?.showError(error.localizedDescription)
            }
        }
    }

    private func setLoading(_ text: String) {
        code.isHidden = true
        detail.isHidden = true
        message.isHidden = false
        message.stringValue = text
        message.textColor = .secondaryLabelColor
        spinner.isHidden = false
        spinner.startAnimation(nil)
        primary.title = Self.continueTitle
        primary.image = Icons.image(.copy)
        primary.toolTip = "Copy the sign-in code and open GitHub in your browser"
        primary.action = #selector(continueSignIn)
        primary.isEnabled = false
    }

    private func showError(_ text: String) {
        stop()
        code.isHidden = true
        detail.isHidden = true
        message.isHidden = false
        message.stringValue = text
        message.textColor = .systemRed
        local.isEnabled = true
        primary.title = "Get a new code"
        primary.image = Icons.image(.refresh)
        primary.toolTip = "Request a fresh GitHub sign-in code"
        primary.action = #selector(requestCode)
        primary.isEnabled = true
        Style.animateStateChange(window?.contentView)
    }

    private func stop() {
        task?.cancel()
        task = nil
        expiryTask?.cancel()
        expiryTask = nil
        authorization = nil
        code.stringValue = ""
        spinner.stopAnimation(nil)
        spinner.isHidden = true
    }

    @objc private func cancelSignIn() { close() }

    override func close() {
        stop()
        if let window, let parent = window.sheetParent { parent.endSheet(window) }
        super.close()
        if !completed {
            completed = true
            onCancelled()
        }
    }

    func windowWillClose(_ notification: Notification) { stop() }
}

private final class SignInCodePanel: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        NSColor.labelColor.withAlphaComponent(0.055).setFill()
        path.fill()
    }
}
