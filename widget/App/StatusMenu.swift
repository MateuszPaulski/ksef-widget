import AppKit
import KsefCore

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let content: () -> MenuContent
    private let builder: MenuItemBuilder
    private let refreshFacts: () -> Void

    init(content: @escaping () -> MenuContent, builder: MenuItemBuilder, refreshFacts: @escaping () -> Void) {
        self.content = content
        self.builder = builder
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
        for item in builder.items(for: content) { menu.addItem(item) }
        showIcon(warning: content.iconWarns)
    }
}
