import AppKit
import KsefCore
import XCTest

// The menu is built into a menu that is never shown: no status item, no pop-up.
@MainActor
final class MenuItemsTests: XCTestCase {
    private let numberA = "1234567890-20261210-ABCDEF012345-01"
    private let numberB = "1234567890-20261210-ABCDEF012345-02"
    private var opened: [InvoiceRef] = []
    private var links: [URL] = []
    private var copied: [String] = []
    private lazy var builder = MenuItemBuilder(
        fetchNow: {}, openSummary: {}, openSettings: {}, openInvoiceFolder: {},
        openLink: { [unowned self] in links.append($0) }, openInvoice: { [unowned self] in opened.append($0) },
        copyKsefNumber: { [unowned self] in copied.append($0) }
    )

    private func settings(verified: Bool = true) -> Settings {
        Settings(nip: "5265877635", environment: .prod, startDate: "2026-01-01", dataDir: "/tmp/ksef-menu-test", verified: verified)
    }

    private func content(
        state: SettingsState? = nil, issues: [MenuModel.Line] = [], summary: MenuModel.Line? = nil, rows: [MenuModel.Row] = [],
        emptyText: String? = nil
    ) -> MenuContent {
        let state = state ?? .ready(settings())
        return MenuContent(
            status: menuStatus(state: state, gateRunning: false, snapshot: nil),
            menu: MenuModel(issues: issues, summary: summary, rows: rows, emptyText: emptyText),
            iconWarns: false, version: "Wersja 1.0 (abc)", canOpenSummary: canOpenSummary(state: state)
        )
    }

    private func build(_ content: MenuContent) -> [NSMenuItem] {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in builder.items(for: content) { menu.addItem(item) }
        return menu.items
    }

    private func labels(_ items: [NSMenuItem]) -> [String] { items.map { $0.isSeparatorItem ? "-" : $0.title } }

    private func item(_ title: String, in items: [NSMenuItem]) throws -> NSMenuItem {
        try XCTUnwrap(items.first { $0.title == title }, title)
    }

    func testTheItemsFollowTheSpecifiedOrder() throws {
        let url = URL(string: "https://qr.ksef.mf.gov.pl/invoice/1")!
        let items = build(content(
            issues: [
                MenuModel.Line(text: "Certyfikat wygasa za 12 dni", warning: true, opensSettings: true),
                MenuModel.Line(text: "Pobrano częściowo", warning: true),
            ],
            summary: MenuModel.Line(text: "2026 netto · wydatki 1,00 PLN", warning: false),
            rows: [
                MenuModel.Row(title: "\u{2068}Dostawca Alfa\u{2069} — 1,00 PLN — 15.12", url: url, ksefNumber: numberA),
                MenuModel.Row(title: "\u{2068}Brak odnośnika\u{2069} — 2,00 PLN — 14.12", url: nil, ksefNumber: numberB),
            ]
        ))

        XCTAssertEqual(labels(items), [
            "Jeszcze nie pobierano", "Certyfikat wygasa za 12 dni", "Pobrano częściowo", "2026 netto · wydatki 1,00 PLN", "-",
            "\u{2068}Dostawca Alfa\u{2069} — 1,00 PLN — 15.12", "\u{2068}Dostawca Alfa\u{2069} — 1,00 PLN — 15.12 — w KSeF",
            "Kopiuj numer KSeF 1234567890-20261210-ABCDEF012345-01",
            "\u{2068}Brak odnośnika\u{2069} — 2,00 PLN — 14.12", "Kopiuj numer KSeF 1234567890-20261210-ABCDEF012345-02", "-",
            "Pobierz teraz", "Podsumowanie…", "Ustawienia…", "Otwórz folder faktur", "-", "Wersja 1.0 (abc)", "Zakończ",
        ])
    }

    func testEnabledFlags() throws {
        let url = URL(string: "https://qr.ksef.mf.gov.pl/invoice/1")!
        let items = build(content(
            issues: [MenuModel.Line(text: "Certyfikat", warning: true, opensSettings: true), MenuModel.Line(text: "Inne", warning: true)],
            summary: MenuModel.Line(text: "Podsumowanie roku", warning: false),
            rows: [
                MenuModel.Row(title: "Z odnośnikiem", url: url, ksefNumber: numberA),
                MenuModel.Row(title: "Bez odnośnika", url: nil, ksefNumber: numberB),
            ]
        ))

        XCTAssertFalse(items[0].isEnabled, "the status line")
        XCTAssertTrue(try item("Certyfikat", in: items).isEnabled, "the credential line opens the settings")
        XCTAssertFalse(try item("Inne", in: items).isEnabled)
        XCTAssertFalse(try item("Podsumowanie roku", in: items).isEnabled)
        XCTAssertTrue(try item("Z odnośnikiem", in: items).isEnabled)
        XCTAssertTrue(try item("Bez odnośnika", in: items).isEnabled, "it opens the viewer, which handles every failure")
        XCTAssertFalse(try item("Wersja 1.0 (abc)", in: items).isEnabled)
        XCTAssertTrue(try item("Ustawienia…", in: items).isEnabled)
        XCTAssertTrue(try item("Zakończ", in: items).isEnabled)
    }

    func testTheSummaryItemFollowsReadySettings() throws {
        let ready = build(content(state: .ready(settings(verified: false))))
        XCTAssertTrue(try item("Podsumowanie…", in: ready).isEnabled)
        XCTAssertFalse(try item("Pobierz teraz", in: ready).isEnabled, "unverified settings cannot fetch")

        for state in [SettingsState.missing, .broken] {
            let items = build(content(state: state))
            XCTAssertFalse(try item("Podsumowanie…", in: items).isEnabled)
        }
        let verified = build(content())
        XCTAssertTrue(try item("Pobierz teraz", in: verified).isEnabled)
        XCTAssertTrue(try item("Otwórz folder faktur", in: verified).isEnabled)
        XCTAssertFalse(try item("Otwórz folder faktur", in: build(content(state: .missing))).isEnabled)
    }

    func testTheSummaryItemSitsRightAfterFetchNow() throws {
        let items = build(content())
        let fetch = try XCTUnwrap(items.firstIndex { $0.title == "Pobierz teraz" })
        XCTAssertEqual(items[fetch + 1].title, "Podsumowanie…")
    }

    func testAMenuWithoutRowsOrEmptyTextOmitsTheInvoiceSection() {
        let items = build(content(summary: MenuModel.Line(text: "Podsumowanie roku", warning: false)))
        XCTAssertEqual(labels(items), [
            "Jeszcze nie pobierano", "Podsumowanie roku", "-", "Pobierz teraz", "Podsumowanie…", "Ustawienia…", "Otwórz folder faktur", "-",
            "Wersja 1.0 (abc)", "Zakończ",
        ])
        let empty = build(content(emptyText: "Brak zapisanych faktur."))
        XCTAssertEqual(labels(empty).prefix(4), ["Jeszcze nie pobierano", "-", "Brak zapisanych faktur.", "-"])
        XCTAssertFalse(empty[2].isEnabled)
    }

    func testTitlesArePlainStringsAndRowsCarryTheirLink() throws {
        let hostile = "\u{2068}**x** [y](https://e.example)\u{2069} — 1,00 PLN — 15.12"
        let url = URL(string: "https://qr.ksef.mf.gov.pl/invoice/1")!
        let items = build(content(rows: [MenuModel.Row(title: hostile, url: url, ksefNumber: numberA)]))

        for item in items { XCTAssertNil(item.attributedTitle, item.title) }
        let row = try item(hostile, in: items)
        XCTAssertEqual(row.title, hostile)
        XCTAssertEqual(row.representedObject as? String, numberA)
        let alternate = try item(hostile + " — w KSeF", in: items)
        XCTAssertEqual(alternate.representedObject as? URL, url)
    }

    func testAlternatesNeedOptionAndFollowTheirRow() throws {
        let url = URL(string: "https://qr.ksef.mf.gov.pl/invoice/1")!
        let items = build(content(rows: [
            MenuModel.Row(title: "Z odnośnikiem", url: url, ksefNumber: numberA),
            MenuModel.Row(title: "Bez odnośnika", url: nil, ksefNumber: numberB),
        ]))

        let browserAlternates = items.filter { $0.isAlternate && $0.keyEquivalentModifierMask == [.option] }
        XCTAssertEqual(browserAlternates.count, 1, "only a row with a link has the option alternate")
        let primary = try XCTUnwrap(items.firstIndex { $0.title == "Z odnośnikiem" })
        XCTAssertFalse(items[primary].isAlternate)
        let alternate = items[primary + 1]
        XCTAssertEqual(alternate.title, "Z odnośnikiem — w KSeF")
        XCTAssertEqual(items[primary + 2].title, "Kopiuj numer KSeF \(numberA)")
        XCTAssertEqual(items[primary + 2].keyEquivalentModifierMask, [.control])
        XCTAssertTrue(alternate.isAlternate)
        XCTAssertEqual(alternate.keyEquivalentModifierMask, [.option])
        XCTAssertEqual(alternate.keyEquivalent, items[primary].keyEquivalent)
        XCTAssertEqual(alternate.keyEquivalent, "")
        let bare = try XCTUnwrap(items.firstIndex { $0.title == "Bez odnośnika" })
        XCTAssertFalse(items[bare].isAlternate)
        XCTAssertEqual(items[bare + 1].title, "Kopiuj numer KSeF \(numberB)", "the ⌃ alternate, not an option one")
        XCTAssertEqual(items[bare + 1].keyEquivalentModifierMask, [.control])
    }

    func testCopyAlternatesNeedControlAndAValidNumber() throws {
        let url = URL(string: "https://qr.ksef.mf.gov.pl/invoice/1")!
        let items = build(content(rows: [
            MenuModel.Row(title: "Z odnośnikiem", url: url, ksefNumber: numberA),
            MenuModel.Row(title: "Bez odnośnika", url: nil, ksefNumber: numberB),
            MenuModel.Row(title: "Zły numer", url: nil, ksefNumber: "K1"),
        ]))

        let copies = items.filter { $0.title.hasPrefix("Kopiuj numer KSeF ") }
        XCTAssertEqual(copies.map(\.title), ["Kopiuj numer KSeF \(numberA)", "Kopiuj numer KSeF \(numberB)"])
        for copy in copies {
            XCTAssertTrue(copy.isAlternate)
            XCTAssertEqual(copy.keyEquivalentModifierMask, [.control])
            XCTAssertEqual(copy.keyEquivalent, "")
        }
        XCTAssertEqual(copies.map { $0.representedObject as? String }, [numberA, numberB])
        let withLink = try XCTUnwrap(items.firstIndex { $0.title == "Z odnośnikiem" })
        XCTAssertEqual(items[withLink + 2], copies[0], "it follows the option alternate")
        let withoutLink = try XCTUnwrap(items.firstIndex { $0.title == "Bez odnośnika" })
        XCTAssertEqual(items[withoutLink + 1], copies[1], "it follows its row when there is no option alternate")
        let bad = try XCTUnwrap(items.firstIndex { $0.title == "Zły numer" })
        XCTAssertFalse(items[bad + 1].isAlternate, "no copy item for an invalid number")
    }

    func testTheCopyAlternateCopiesOnlyTheNumber() throws {
        let url = URL(string: "https://qr.ksef.mf.gov.pl/invoice/1")!
        let items = build(content(rows: [MenuModel.Row(title: "Z odnośnikiem", url: url, ksefNumber: numberA)]))

        let copy = try item("Kopiuj numer KSeF \(numberA)", in: items)
        _ = (try XCTUnwrap(copy.target as? NSObject)).perform(try XCTUnwrap(copy.action), with: copy)
        XCTAssertEqual(copied, [numberA])
        XCTAssertEqual(opened, [])
        XCTAssertEqual(links, [])

        copy.representedObject = "../x" as NSString
        _ = (try XCTUnwrap(copy.target as? NSObject)).perform(try XCTUnwrap(copy.action), with: copy)
        XCTAssertEqual(copied, [numberA])
    }

    func testARowClickOpensTheViewerWithTheRef() throws {
        let url = URL(string: "https://qr.ksef.mf.gov.pl/invoice/1")!
        let items = build(content(rows: [
            MenuModel.Row(title: "Z odnośnikiem", url: url, ksefNumber: numberA),
            MenuModel.Row(title: "Bez odnośnika", url: nil, ksefNumber: numberB),
        ]))

        let primary = try item("Z odnośnikiem", in: items)
        _ = (try XCTUnwrap(primary.target as? NSObject)).perform(try XCTUnwrap(primary.action), with: primary)
        XCTAssertEqual(opened, [InvoiceRef(side: .purchase, ksefNumber: numberA, knownViewUrl: url)])
        XCTAssertEqual(links, [])

        let bare = try item("Bez odnośnika", in: items)
        _ = (try XCTUnwrap(bare.target as? NSObject)).perform(try XCTUnwrap(bare.action), with: bare)
        XCTAssertEqual(opened.last, InvoiceRef(side: .purchase, ksefNumber: numberB, knownViewUrl: nil))

        let alternate = try item("Z odnośnikiem — w KSeF", in: items)
        _ = (try XCTUnwrap(alternate.target as? NSObject)).perform(try XCTUnwrap(alternate.action), with: alternate)
        XCTAssertEqual(links, [url])
        XCTAssertEqual(opened.count, 2, "the alternate opens the browser, not the viewer")
    }

    func testEveryEnabledItemHasAnActionAndTheBuilderAsItsTarget() throws {
        let url = URL(string: "https://qr.ksef.mf.gov.pl/invoice/1")!
        let items = build(content(
            issues: [MenuModel.Line(text: "Certyfikat", warning: true, opensSettings: true), MenuModel.Line(text: "Inne", warning: true)],
            summary: MenuModel.Line(text: "Podsumowanie roku", warning: false),
            rows: [
                MenuModel.Row(title: "Z odnośnikiem", url: url, ksefNumber: numberA),
                MenuModel.Row(title: "Bez odnośnika", url: nil, ksefNumber: numberB),
            ]
        ))

        let enabled = items.filter { $0.isEnabled && !$0.isSeparatorItem }
        XCTAssertEqual(
            enabled.map(\.title),
            [
                "Certyfikat", "Z odnośnikiem", "Z odnośnikiem — w KSeF", "Kopiuj numer KSeF \(numberA)", "Bez odnośnika",
                "Kopiuj numer KSeF \(numberB)", "Pobierz teraz", "Podsumowanie…", "Ustawienia…",
                "Otwórz folder faktur", "Zakończ",
            ]
        )
        for item in enabled {
            let action = try XCTUnwrap(item.action, item.title)
            if item.title == "Zakończ" {
                XCTAssertEqual(action, #selector(NSApplication.terminate(_:)))
                XCTAssertNil(item.target, "the application terminates itself")
            } else {
                XCTAssertTrue(item.target === builder, item.title)
                XCTAssertTrue(builder.responds(to: action), "\(item.title): the builder does not implement \(action)")
            }
        }
        for item in items where !item.isEnabled && !item.isSeparatorItem {
            guard let action = item.action else { continue }
            XCTAssertTrue(item.target === builder && builder.responds(to: action), item.title)
        }
    }

    func testTheMainMenuItemsAllHaveActions() throws {
        for submenu in makeMainMenu().items.compactMap(\.submenu) {
            for item in submenu.items { XCTAssertNotNil(item.action, item.title) }
        }
    }

    func testTheMainMenuHasEditAndWindowMenusWithCmdW() throws {
        let menu = makeMainMenu()

        XCTAssertEqual(menu.items.compactMap { $0.submenu?.title }, ["Edycja", "Okno"])
        let close = try XCTUnwrap(menu.items[1].submenu?.items.first)
        XCTAssertEqual(close.title, "Zamknij okno")
        XCTAssertEqual(close.keyEquivalent, "w")
        XCTAssertEqual(close.action, #selector(NSWindow.performClose(_:)))
        XCTAssertNil(close.target, "the first responder chain finds the key window")
    }

    func testTheEditMenuCopiesAndSelectsAllThroughTheResponderChain() throws {
        let menu = makeMainMenu()
        let edit = try XCTUnwrap(menu.items.first?.submenu)

        let copy = try XCTUnwrap(edit.items.first { $0.title == "Kopiuj" })
        XCTAssertEqual(copy.keyEquivalent, "c")
        XCTAssertEqual(copy.keyEquivalentModifierMask, [.command])
        XCTAssertEqual(copy.action, #selector(NSText.copy(_:)))
        XCTAssertNil(copy.target)
        let selectAll = try XCTUnwrap(edit.items.first { $0.title == "Zaznacz wszystko" })
        XCTAssertEqual(selectAll.keyEquivalent, "a")
        XCTAssertEqual(selectAll.action, #selector(NSText.selectAll(_:)))
        XCTAssertNil(selectAll.target)

        for submenu in menu.items.compactMap(\.submenu) {
            for item in submenu.items {
                XCTAssertFalse(item.keyEquivalent == "c" && item.keyEquivalentModifierMask.contains(.shift), item.title)
            }
        }
    }
}
