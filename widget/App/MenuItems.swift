import AppKit
import KsefCore

struct MenuContent {
    let status: MenuStatus
    let menu: MenuModel
    let iconWarns: Bool
    let version: String
    let canOpenSummary: Bool
}

/// The row's own link rides on the item: its `representedObject` is the number, which is all the viewer trusts.
private final class RowItem: NSMenuItem {
    var knownViewUrl: URL?
}

/// Builds the menu's items and is their target. It holds no app state, so a test can build the items for fixture content.
@MainActor
final class MenuItemBuilder: NSObject {
    private let fetchNow: () -> Void
    private let openSummary: () -> Void
    private let openSettings: () -> Void
    private let openInvoiceFolder: () -> Void
    private let openLink: (URL) -> Void
    private let openInvoice: (InvoiceRef) -> Void
    private let copyKsefNumber: (String) -> Void

    init(
        fetchNow: @escaping () -> Void, openSummary: @escaping () -> Void, openSettings: @escaping () -> Void,
        openInvoiceFolder: @escaping () -> Void, openLink: @escaping (URL) -> Void, openInvoice: @escaping (InvoiceRef) -> Void,
        copyKsefNumber: @escaping (String) -> Void
    ) {
        self.fetchNow = fetchNow
        self.openSummary = openSummary
        self.openSettings = openSettings
        self.openInvoiceFolder = openInvoiceFolder
        self.openLink = openLink
        self.openInvoice = openInvoice
        self.copyKsefNumber = copyKsefNumber
    }

    func items(for content: MenuContent) -> [NSMenuItem] {
        var items = [disabled(content.status.line)]
        for line in content.menu.issues {
            if line.opensSettings {
                let settings = item(line.text, #selector(openSettingsClicked))
                settings.image = Self.warningImage
                items.append(settings)
            } else {
                items.append(disabled(line.text, warning: true))
            }
        }
        if let summary = content.menu.summary { items.append(disabled(summary.text, warning: summary.warning)) }
        if !content.menu.rows.isEmpty || content.menu.emptyText != nil {
            items.append(.separator())
            for row in content.menu.rows {
                let invoice = RowItem(title: row.title, action: #selector(openInvoiceClicked(_:)), keyEquivalent: "")
                invoice.target = self
                invoice.representedObject = row.ksefNumber as NSString
                invoice.knownViewUrl = row.url
                items.append(invoice)
                if let url = row.url {
                    let browser = item("\(row.title) — w KSeF", #selector(openRowClicked(_:)))
                    browser.representedObject = url
                    browser.isAlternate = true
                    browser.keyEquivalentModifierMask = [.option]
                    items.append(browser)
                }
                if let number = copyableKsefNumber(row.ksefNumber) {
                    let copy = item("Kopiuj numer KSeF \(number)", #selector(copyKsefNumberClicked(_:)))
                    copy.representedObject = number as NSString
                    copy.isAlternate = true
                    copy.keyEquivalentModifierMask = [.control]
                    items.append(copy)
                }
            }
            if let emptyText = content.menu.emptyText { items.append(disabled(emptyText)) }
        }
        items.append(.separator())
        let fetch = item("Pobierz teraz", #selector(fetchNowClicked))
        fetch.isEnabled = content.status.canFetch
        items.append(fetch)
        let summary = item("Podsumowanie…", #selector(openSummaryClicked))
        summary.isEnabled = content.canOpenSummary
        items.append(summary)
        items.append(item("Ustawienia…", #selector(openSettingsClicked), key: ","))
        let folder = item("Otwórz folder faktur", #selector(openFolderClicked))
        folder.isEnabled = content.status.configured
        items.append(folder)
        items.append(.separator())
        items.append(disabled(content.version))
        items.append(NSMenuItem(title: "Zakończ", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return items
    }

    private static let warningImage = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Ostrzeżenie")

    private func disabled(_ title: String, warning: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        if warning { item.image = Self.warningImage }
        return item
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func fetchNowClicked() { fetchNow() }
    @objc private func openSummaryClicked() { openSummary() }
    @objc private func openSettingsClicked() { openSettings() }
    @objc private func openFolderClicked() { openInvoiceFolder() }

    @objc private func openInvoiceClicked(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? String else { return }
        openInvoice(InvoiceRef(side: .purchase, ksefNumber: number, knownViewUrl: (sender as? RowItem)?.knownViewUrl))
    }

    /// The snapshot is writable by any process of the same user: the number is checked again here.
    @objc private func copyKsefNumberClicked(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let number = copyableKsefNumber(raw) else { return }
        copyKsefNumber(number)
    }

    @objc private func openRowClicked(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { openLink(url) }
    }
}
