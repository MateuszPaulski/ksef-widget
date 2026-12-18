import AppKit
import KsefCore

struct MenuContent {
    let status: MenuStatus
    let menu: MenuModel
    let iconWarns: Bool
    let version: String
}

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let content: () -> MenuContent
    private let fetchNow: () -> Void
    private let openSettings: () -> Void
    private let openInvoiceFolder: () -> Void
    private let openLink: (URL) -> Void
    private let refreshFacts: () -> Void

    init(
        content: @escaping () -> MenuContent, fetchNow: @escaping () -> Void, openSettings: @escaping () -> Void,
        openInvoiceFolder: @escaping () -> Void, openLink: @escaping (URL) -> Void, refreshFacts: @escaping () -> Void
    ) {
        self.content = content
        self.fetchNow = fetchNow
        self.openSettings = openSettings
        self.openInvoiceFolder = openInvoiceFolder
        self.openLink = openLink
        self.refreshFacts = refreshFacts
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        refreshIcon()
    }

    func refreshIcon() { showIcon(warning: content().iconWarns) }

    private func showIcon(warning: Bool) {
        let symbol = warning ? "exclamationmark.triangle" : "doc.text"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "KSeF")
    }

    // The notification facts arrive after the menu is up; the next open and the icon timer show them.
    func menuWillOpen(_ menu: NSMenu) { refreshFacts() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let content = content()
        menu.removeAllItems()
        menu.addItem(disabled(content.status.line))
        for line in content.menu.issues {
            if line.opensSettings {
                let settings = item(line.text, #selector(openSettingsClicked))
                settings.image = Self.warningImage
                menu.addItem(settings)
            } else {
                menu.addItem(disabled(line.text, warning: true))
            }
        }
        if let summary = content.menu.summary { menu.addItem(disabled(summary.text, warning: summary.warning)) }
        if !content.menu.rows.isEmpty || content.menu.emptyText != nil {
            menu.addItem(.separator())
            for row in content.menu.rows {
                let invoice = item(row.title, #selector(openRowClicked(_:)))
                invoice.representedObject = row.url
                invoice.isEnabled = row.url != nil
                menu.addItem(invoice)
            }
            if let emptyText = content.menu.emptyText { menu.addItem(disabled(emptyText)) }
        }
        menu.addItem(.separator())
        let fetch = item("Pobierz teraz", #selector(fetchNowClicked))
        fetch.isEnabled = content.status.canFetch
        menu.addItem(fetch)
        menu.addItem(item("Ustawienia…", #selector(openSettingsClicked), key: ","))
        let folder = item("Otwórz folder faktur", #selector(openFolderClicked))
        folder.isEnabled = content.status.configured
        menu.addItem(folder)
        menu.addItem(.separator())
        menu.addItem(disabled(content.version))
        menu.addItem(NSMenuItem(title: "Zakończ", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        showIcon(warning: content.iconWarns)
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
    @objc private func openSettingsClicked() { openSettings() }
    @objc private func openFolderClicked() { openInvoiceFolder() }

    @objc private func openRowClicked(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { openLink(url) }
    }
}
