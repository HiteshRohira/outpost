import UIKit
import UniformTypeIdentifiers

/// Receives a chess.com link (or PGN text) and drops it in the App Group inbox.
/// The main app imports it the next time it comes to the foreground.
final class ShareViewController: UIViewController {
    private static let inboxKey = "shareInbox"

    private let card = UIView()
    private let icon = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let accent = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.37, green: 0.62, blue: 0.84, alpha: 1) : UIColor(red: 0.14, green: 0.31, blue: 0.46, alpha: 1) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.25)
        buildUI()
        Task { await handle() }
    }

    // MARK: UI

    private func buildUI() {
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        icon.tintColor = accent
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 40, weight: .regular)
        icon.isHidden = true

        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.text = "Sending…"

        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 0
        subtitleLabel.adjustsFontForContentSizeCategory = true

        spinner.startAnimating()

        let stack = UIStackView(arrangedSubviews: [spinner, icon, titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 270),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 26),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(done))
        view.addGestureRecognizer(tap)
    }

    private func show(symbol: String, title: String, subtitle: String?, color: UIColor) {
        spinner.stopAnimating()
        spinner.isHidden = true
        icon.image = UIImage(systemName: symbol)
        icon.tintColor = color
        icon.isHidden = false
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle == nil
        UIView.animate(withDuration: 0.25) { self.card.layoutIfNeeded() }
    }

    @objc private func done() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    // MARK: Work

    private func handle() async {
        let text = await sharedText()
        guard let text, !text.isEmpty else {
            show(symbol: "questionmark.circle", title: "Nothing to send",
                 subtitle: "Share a chess.com game or profile link.", color: .secondaryLabel)
            await finish(after: 1.6)
            return
        }
        let profile = ChessComProfile.username(inLinksOf: text)
        // Only when the group container is really provisioned (see AppGroup.defaults).
        guard let defaults = AppGroup.defaults else {
            UIPasteboard.general.string = text
            show(symbol: "doc.on.clipboard", title: "Copied",
                 subtitle: profile != nil ? "Paste it in Outpost › You › chess.com." : "Paste it in Outpost › Games › +.",
                 color: accent)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            await finish(after: 2.4)
            return
        }
        var inbox = defaults.stringArray(forKey: Self.inboxKey) ?? []
        inbox.append(text)
        defaults.set(Array(inbox.suffix(10)), forKey: Self.inboxKey)
        if let profile {
            show(symbol: "person.crop.circle.badge.checkmark", title: "Hi, \(profile)!",
                 subtitle: "Open Outpost to load your games.", color: accent)
        } else {
            show(symbol: "checkmark.circle.fill", title: "Sent to Outpost ✓",
                 subtitle: "Open the app to review it.", color: accent)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        await finish(after: 1.2)
    }

    private func finish(after seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
        done()
    }

    /// First URL in the shared items, else the shared text.
    private func sharedText() async -> String? {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        var text: String?
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let item = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier),
               let url = (item as? URL) ?? (item as? String).flatMap(URL.init(string:)) {
                return url.absoluteString
            }
        }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let item = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
                if let s = item as? String { text = s; break }
                if let d = item as? Data, let s = String(data: d, encoding: .utf8) { text = s; break }
            }
        }
        // Text shares sometimes come as the item's content text.
        if text == nil {
            text = (extensionContext?.inputItems as? [NSExtensionItem])?.first?.attributedContentText?.string
        }
        return text?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
