import AppKit

/// An accessory app has no visible menu bar, but the key equivalents still need it: Cmd+V in the settings window's
/// password field, and Cmd+W for whichever window is key.
@MainActor
func makeMainMenu() -> NSMenu {
    let edit = NSMenu(title: "Edycja")
    edit.addItem(withTitle: "Cofnij", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Wytnij", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Kopiuj", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Wklej", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Zaznacz wszystko", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    let window = NSMenu(title: "Okno")
    window.addItem(withTitle: "Zamknij okno", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

    let mainMenu = NSMenu()
    for submenu in [edit, window] {
        let item = NSMenuItem()
        item.submenu = submenu
        mainMenu.addItem(item)
    }
    return mainMenu
}
