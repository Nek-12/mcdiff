import AppKit
import McDiffCore

@MainActor
final class GitHubProfileController: NSViewController {
    let avatar = NSImageView(image: Icons.image(.account))
    private let onSwitch: () -> Void

    init(user: GitHubUser, onSwitch: @escaping () -> Void) {
        self.onSwitch = onSwitch
        super.init(nibName: nil, bundle: nil)
        let method: String
        switch user.signInMethod {
        case .githubCLI: method = "Signed in with GitHub CLI"
        case .environment: method = "Signed in with an environment token"
        case .deviceCode: method = "Signed in with a device code"
        }
        let login = Style.label("@\(user.login)", size: 15, weight: .semibold)
        login.lineBreakMode = .byTruncatingTail
        login.toolTip = login.stringValue
        let detail = Style.label(method, size: 12, color: .secondaryLabelColor)
        let identity = Style.stack([login, detail], orientation: .vertical, spacing: 3)
        avatar.imageScaling = .scaleProportionallyUpOrDown
        avatar.wantsLayer = true
        avatar.layer?.cornerRadius = 20
        avatar.layer?.masksToBounds = true
        let header = Style.stack([avatar, identity], spacing: 12)
        let change = Style.button("Sign in with another account…", target: self, action: #selector(switchAccount))
        let content = Style.stack([header, change], orientation: .vertical, spacing: 16)
        view = NSView()
        Style.pin(content, in: view, inset: 16)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 40),
            avatar.heightAnchor.constraint(equalToConstant: 40),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 252),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            header.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor),
            change.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        preferredContentSize = view.fittingSize
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func switchAccount() { onSwitch() }
}
