import AppKit
import KsefCore
import SwiftUI
import XCTest

// ImageRenderer draws a Form blank, so the view is hosted in a never-shown window and its layer is cached.
@MainActor
final class SettingsRenderTests: XCTestCase {
    private let noActions = SettingsActions(
        chooseCertificate: {}, chooseKey: {}, chooseFolder: {}, save: {}, check: {}, testNotification: {}, openLoginItems: {},
        setStartAtLogin: { _ in }
    )

    private func form(
        nip: String = "", dataDir: String = "~/Documents/KSeF", stored: Bool = false, startAtLogin: Bool = false,
        needsApproval: Bool = false, notifications: Bool? = nil, credentialLine: CredentialLine? = nil, message: SettingsMessage? = nil,
        vatPeriod: VatPeriod = .monthly, ryczaltRate: String = "", visibleInvoices: Int = defaultVisibleInvoices
    ) -> SettingsForm {
        SettingsForm(
            nip: nip, environment: .prod, startDate: startDate(fromText: "2026-02-01")!, dataDir: dataDir,
            vatPeriod: vatPeriod, ryczaltRate: ryczaltRate, visibleInvoices: visibleInvoices,
            certificateName: nil, keyName: nil, password: "", hasStoredCredentials: stored, startAtLogin: startAtLogin,
            loginNeedsApproval: needsApproval, notificationsAllowed: notifications, credentialLine: credentialLine, message: message
        )
    }

    func testRenderFirstLaunch() throws {
        try render(form(), name: "settings-first-launch")
    }

    func testRenderFirstLaunchDark() throws {
        try render(form(), name: "settings-first-launch-dark", appearance: .darkAqua)
    }

    func testRenderError() throws {
        let reason = "Uwierzytelnienie w KSeF nieudane (kod 460: Uwierzytelnianie zakończone niepowodzeniem z powodu błędu certyfikatu — Certyfikat odwołany)"
        try render(
            form(
                nip: "5265877635", dataDir: "/Volumes/Archiwum/Faktury/KSeF", stored: true, startAtLogin: true, notifications: true,
                message: SettingsMessage(text: "Błąd: " + reason, isError: true)
            ),
            name: "settings-error"
        )
    }

    func testRenderNeedsApproval() throws {
        try render(
            form(
                nip: "5265877635", stored: true, needsApproval: true, notifications: true,
                message: SettingsMessage(text: "Połączenie działa. Faktury w pierwszym oknie: 3, jeszcze niezapisane: 1.", isError: false)
            ),
            name: "settings-needs-approval"
        )
    }

    func testRenderEstimateSettings() throws {
        try render(
            form(nip: "5265877635", stored: true, startAtLogin: true, notifications: true, vatPeriod: .quarterly, ryczaltRate: "8,5"),
            name: "settings-estimates"
        )
    }

    func testRenderInvoiceCount() throws {
        try render(
            form(nip: "5265877635", stored: true, startAtLogin: true, notifications: true, visibleInvoices: 12),
            name: "settings-invoice-count"
        )
    }

    func testRenderCredentialWarning() throws {
        try render(credentialForm(Self.expiringLine), name: "settings-credential-warning")
    }

    func testRenderCredentialWarningDark() throws {
        try render(credentialForm(Self.expiringLine), name: "settings-credential-warning-dark", appearance: .darkAqua)
    }

    func testRenderCredentialExpired() throws {
        let line = CredentialLine(
            text: "Wygasł 26.12.2026 19:29 — pobieranie nie działa. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.",
            tone: .expired
        )
        try render(credentialForm(line), name: "settings-credential-expired")
    }

    private static let expiringLine = CredentialLine(
        text: "Ważny do 26.12.2026 19:29 — wygasa za 12 dni. Wygeneruj nowy certyfikat w Aplikacji Podatnika KSeF i wybierz go tutaj.",
        tone: .warning
    )

    private func credentialForm(_ line: CredentialLine) -> SettingsForm {
        form(nip: "5265877635", stored: true, startAtLogin: true, notifications: true, credentialLine: line)
    }

    private func render(_ form: SettingsForm, name: String, appearance: NSAppearance.Name = .aqua) throws {
        guard let directory = ProcessInfo.processInfo.environment["SETTINGS_RENDER_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_SETTINGS_RENDER_DIR to render PNGs")
        }
        let view = NSHostingView(rootView: SettingsView(form: .constant(form), busy: false, actions: noActions))
        let size = view.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = view
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        XCTAssertGreaterThan(bitmap.pixelsWide, 300)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
}
