import Cocoa

// MARK: - Link Button

/// A borderless button that opens a URL when clicked.
private class LinkButton: NSButton {
    let linkURL: URL?

    init(
        title: String,
        url: String,
        fontSize: CGFloat = NSFont.systemFontSize,
        weight: NSFont.Weight = .medium,
        image: NSImage? = nil
    ) {
        self.linkURL = URL(string: url)
        super.init(frame: .zero)
        self.title = title
        self.isBordered = false
        self.font = NSFont.systemFont(ofSize: fontSize, weight: weight)
        self.contentTintColor = .linkColor
        self.alignment = .center
        self.toolTip = url
        self.translatesAutoresizingMaskIntoConstraints = false
        self.target = self
        self.action = #selector(openURL)
        if let image {
            self.image = image
            self.imagePosition = .imageLeading
            self.imageHugsTitle = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        if linkURL != nil {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    @objc private func openURL() {
        if let url = linkURL {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Action Link Button

/// A borderless button that performs an action when clicked (no URL).
private class ActionLinkButton: NSButton {
    init(title: String, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.title = title
        self.isBordered = false
        self.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        self.contentTintColor = .linkColor
        self.alignment = .center
        self.translatesAutoresizingMaskIntoConstraints = false
        self.target = target
        self.action = action
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

// MARK: - About View Controller

class AboutViewController: NSViewController {

    private var checkUpdatesButton: ActionLinkButton!

    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }

    private func setupUI() {
        let container = view

        // ═══════════════════════════════════════════════════════════
        // Left Panel — App Info
        // ═══════════════════════════════════════════════════════════

        let leftPanel = NSView()
        leftPanel.translatesAutoresizingMaskIntoConstraints = false

        // App icon
        let iconImageView = NSImageView()
        iconImageView.image = Self.loadAppIcon()
        iconImageView.imageScaling = .scaleProportionallyUpOrDown
        iconImageView.translatesAutoresizingMaskIntoConstraints = false

        // App name & version
        let appName = L10n.appName
        let appVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?.?.?"

        let nameLabel = NSTextField(labelWithString: appName)
        nameLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        nameLabel.alignment = .center
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let versionLabel = NSTextField(labelWithString: "v\(appVersion)")
        versionLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.alignment = .center
        versionLabel.translatesAutoresizingMaskIntoConstraints = false

        // "Check for Updates" action link
        checkUpdatesButton = ActionLinkButton(
            title: L10n.checkForUpdates,
            target: self,
            action: #selector(checkForUpdatesClicked)
        )

        // ── Primary Maintainer & Fork Repo (center focus) ───────────
        let maintainedByLabel = NSTextField(labelWithString: L10n.maintainedBy)
        maintainedByLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        maintainedByLabel.textColor = .secondaryLabelColor
        maintainedByLabel.alignment = .center
        maintainedByLabel.translatesAutoresizingMaskIntoConstraints = false

        let maintainerLink = LinkButton(
            title: AppConstants.maintainerName,
            url: AppConstants.maintainerURL,
            fontSize: 15,
            weight: .semibold
        )

        let githubIcon = Self.loadTemplateIcon(named: "bx-github", size: 16)
        let repoLink = LinkButton(
            title: " \(AppConstants.githubOwner)/\(AppConstants.githubRepo)",
            url: AppConstants.githubRepoURL,
            fontSize: 12,
            weight: .medium,
            image: githubIcon
        )

        // ── Divider before secondary credits ────────────────────────
        let creditsDivider = NSBox()
        creditsDivider.boxType = .separator
        creditsDivider.translatesAutoresizingMaskIntoConstraints = false

        // ── Secondary Upstream Credits (compact, bottom) ────────────
        let basedOnLabel = NSTextField(labelWithString: L10n.basedOn)
        basedOnLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        basedOnLabel.textColor = .tertiaryLabelColor
        basedOnLabel.alignment = .center
        basedOnLabel.translatesAutoresizingMaskIntoConstraints = false

        let desevenLink = LinkButton(
            title: "deseven",
            url: AppConstants.upstreamRepoURL,
            fontSize: 11,
            weight: .regular
        )
        let dotSep = NSTextField(labelWithString: "·")
        dotSep.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        dotSep.textColor = .tertiaryLabelColor
        dotSep.translatesAutoresizingMaskIntoConstraints = false

        let fikriLink = LinkButton(
            title: "Fikri Karim",
            url: AppConstants.originalRepoURL,
            fontSize: 11,
            weight: .regular
        )

        let authorsRow = NSStackView(views: [desevenLink, dotSep, fikriLink])
        authorsRow.orientation = .horizontal
        authorsRow.spacing = 4
        authorsRow.alignment = .centerY
        authorsRow.translatesAutoresizingMaskIntoConstraints = false

        let iconsByLabel = NSTextField(labelWithString: L10n.iconsBy)
        iconsByLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        iconsByLabel.textColor = .tertiaryLabelColor
        iconsByLabel.translatesAutoresizingMaskIntoConstraints = false

        let boxiconsLink = LinkButton(
            title: "boxicons",
            url: AppConstants.boxiconsURL,
            fontSize: 10.5,
            weight: .regular
        )

        let iconsRow = NSStackView(views: [iconsByLabel, boxiconsLink])
        iconsRow.orientation = .horizontal
        iconsRow.spacing = 4
        iconsRow.alignment = .centerY
        iconsRow.translatesAutoresizingMaskIntoConstraints = false

        // Add all subviews to left panel
        let leftSubviews: [NSView] = [
            iconImageView, nameLabel, versionLabel, checkUpdatesButton,
            maintainedByLabel, maintainerLink, repoLink,
            creditsDivider, basedOnLabel, authorsRow, iconsRow
        ]
        for sv in leftSubviews {
            leftPanel.addSubview(sv)
        }

        let iconSize: CGFloat = 88

        NSLayoutConstraint.activate([
            // Icon
            iconImageView.widthAnchor.constraint(equalToConstant: iconSize),
            iconImageView.heightAnchor.constraint(equalToConstant: iconSize),
            iconImageView.topAnchor.constraint(equalTo: leftPanel.topAnchor, constant: 16),
            iconImageView.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            // App name
            nameLabel.topAnchor.constraint(equalTo: iconImageView.bottomAnchor, constant: 8),
            nameLabel.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            // Version
            versionLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            versionLabel.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            // Check for updates
            checkUpdatesButton.topAnchor.constraint(equalTo: versionLabel.bottomAnchor, constant: 4),
            checkUpdatesButton.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            // Maintainer section (prominent center)
            maintainedByLabel.topAnchor.constraint(equalTo: checkUpdatesButton.bottomAnchor, constant: 28),
            maintainedByLabel.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            maintainerLink.topAnchor.constraint(equalTo: maintainedByLabel.bottomAnchor, constant: 3),
            maintainerLink.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            repoLink.topAnchor.constraint(equalTo: maintainerLink.bottomAnchor, constant: 6),
            repoLink.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            // Secondary credits anchored cleanly near the bottom
            iconsRow.bottomAnchor.constraint(equalTo: leftPanel.bottomAnchor, constant: -10),
            iconsRow.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            authorsRow.bottomAnchor.constraint(equalTo: iconsRow.topAnchor, constant: -5),
            authorsRow.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            basedOnLabel.bottomAnchor.constraint(equalTo: authorsRow.topAnchor, constant: -2),
            basedOnLabel.centerXAnchor.constraint(equalTo: leftPanel.centerXAnchor),

            creditsDivider.bottomAnchor.constraint(equalTo: basedOnLabel.topAnchor, constant: -10),
            creditsDivider.leadingAnchor.constraint(equalTo: leftPanel.leadingAnchor, constant: 16),
            creditsDivider.trailingAnchor.constraint(equalTo: leftPanel.trailingAnchor, constant: -16),
            creditsDivider.topAnchor.constraint(greaterThanOrEqualTo: repoLink.bottomAnchor, constant: 20),
        ])

        // ═══════════════════════════════════════════════════════════
        // Separator
        // ═══════════════════════════════════════════════════════════

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        // ═══════════════════════════════════════════════════════════
        // Right Panel — License
        // ═══════════════════════════════════════════════════════════

        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .bezelBorder
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = false
            textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            textView.textColor = .textColor
            textView.backgroundColor = .textBackgroundColor
            textView.drawsBackground = true
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isContinuousSpellCheckingEnabled = false
            textView.isGrammarCheckingEnabled = false
            textView.isHorizontallyResizable = false
            textView.isVerticallyResizable = true
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
            textView.textContainerInset = NSSize(width: 8, height: 8)
            textView.string = Self.loadLicenseText()
        }

        // ═══════════════════════════════════════════════════════════
        // Main Layout
        // ═══════════════════════════════════════════════════════════

        container.addSubview(leftPanel)
        container.addSubview(separator)
        container.addSubview(scrollView)

        let outerPad: CGFloat = 20
        let leftPanelWidth: CGFloat = 220
        let columnGap: CGFloat = 16

        NSLayoutConstraint.activate([
            // Left panel
            leftPanel.topAnchor.constraint(equalTo: container.topAnchor, constant: outerPad),
            leftPanel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: outerPad),
            leftPanel.widthAnchor.constraint(equalToConstant: leftPanelWidth),
            leftPanel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -outerPad),

            // Separator
            separator.topAnchor.constraint(equalTo: container.topAnchor, constant: outerPad),
            separator.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -outerPad),
            separator.leadingAnchor.constraint(equalTo: leftPanel.trailingAnchor, constant: columnGap),

            // Right panel
            scrollView.topAnchor.constraint(equalTo: container.topAnchor, constant: outerPad),
            scrollView.leadingAnchor.constraint(equalTo: separator.trailingAnchor, constant: columnGap),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -outerPad),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -outerPad),
        ])
    }

    // MARK: - Update Check

    @objc private func checkForUpdatesClicked() {
        guard !UpdateManager.shared.isChecking else { return }

        checkUpdatesButton.title = L10n.checkingForUpdates
        checkUpdatesButton.isEnabled = false

        UpdateManager.shared.checkForUpdates(manual: true) { [weak self] result in
            guard let self else { return }
            self.checkUpdatesButton.title = L10n.checkForUpdates
            self.checkUpdatesButton.isEnabled = true

            switch result {
            case .success(let updateInfo):
                if let updateInfo = updateInfo {
                    self.showUpdateDialog(updateInfo: updateInfo)
                } else {
                    let alert = NSAlert()
                    alert.messageText = L10n.upToDateTitle
                    alert.alertStyle = .informational
                    alert.addButton(withTitle: L10n.okButton)
                    alert.beginSheetModal(for: self.view.window!)
                }
            case .failure(let error):
                let alert = NSAlert()
                alert.messageText = L10n.updateCheckFailedTitle
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.addButton(withTitle: L10n.okButton)
                alert.beginSheetModal(for: self.view.window!)
            }
        }
    }

    private func showUpdateDialog(updateInfo: UpdateInfo) {
        guard let window = view.window else { return }

        let dialogVC = UpdateDialogViewController(
            updateInfo: updateInfo,
            onUpdate: {
                Task {
                    do {
                        try await UpdateManager.shared.downloadAndInstall(updateInfo)
                    } catch {
                        let alert = NSAlert()
                        alert.messageText = L10n.updateFailedTitle
                        alert.informativeText = error.localizedDescription
                        alert.alertStyle = .warning
                        alert.addButton(withTitle: L10n.okButton)
                        alert.runModal()
                    }
                }
            },
            onSkip: {
                UpdateManager.shared.skippedVersion = updateInfo.version
            }
        )

        let sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        sheetWindow.isReleasedWhenClosed = false
        sheetWindow.contentViewController = dialogVC
        sheetWindow.title = L10n.updateAvailableTitle

        window.beginSheet(sheetWindow)
    }

    // MARK: - Helpers

    private static func loadAppIcon() -> NSImage? {
        if let image = NSImage(named: "main") {
            return image
        }
        if let url = Bundle.main.url(forResource: "main", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp.applicationIconImage
    }

    private static func loadTemplateIcon(named name: String, size: CGFloat) -> NSImage? {
        let original = NSImage(named: name)
            ?? Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
        guard let img = (original?.copy() as? NSImage) ?? original else {
            return nil
        }
        img.isTemplate = true
        img.size = NSSize(width: size, height: size)
        return img
    }

    private static func loadLicenseText() -> String {
        if let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil),
           let text = try? String(contentsOf: url, encoding: .utf8),
           !text.isEmpty {
            return text
        }
        return fallbackLicenseText
    }

    private static let fallbackLicenseText = """
    MIT License

    Copyright (c) 2026 Fikri Karim
    Copyright (c) 2026 Ivan 'deseven' Novohatski
    Copyright (c) 2026 Seanicu

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
    SOFTWARE.
    """
}
