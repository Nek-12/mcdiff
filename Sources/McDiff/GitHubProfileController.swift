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
        let login = Style.label("@\(user.login)", size: 19, weight: .semibold)
        login.alignment = .center
        login.toolTip = login.stringValue
        let detail = Style.label(method, color: .secondaryLabelColor)
        let identity = Style.stack([login, detail], orientation: .vertical, spacing: 4)
        identity.alignment = .centerX
        let avatarSize: CGFloat = 64
        avatar.imageScaling = .scaleProportionallyUpOrDown
        avatar.wantsLayer = true
        avatar.layer?.cornerRadius = avatarSize / 2
        avatar.layer?.masksToBounds = true
        let change = Style.accountButton("Sign in with another account…", icon: .addAccount,
                                         target: self, action: #selector(switchAccount))
        let content = Style.stack([avatar, identity, change], orientation: .vertical, spacing: 12)
        content.alignment = .centerX
        content.setCustomSpacing(20, after: identity)
        view = NSView()
        Style.pin(content, in: view, inset: 20)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: avatarSize),
            avatar.heightAnchor.constraint(equalToConstant: avatarSize),
            content.widthAnchor.constraint(equalToConstant: 284),
            login.widthAnchor.constraint(equalTo: content.widthAnchor),
            change.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        preferredContentSize = view.fittingSize
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func switchAccount() { onSwitch() }
}
