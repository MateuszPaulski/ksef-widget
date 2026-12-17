import AppKit
import KsefCore
import SwiftUI

/// The summary window and everything its checkboxes and links do.
@MainActor
final class SummaryWindowController {
    private let app: AppModel
    private let openLink: (URL) -> Void
    private let openInvoice: (InvoiceRef) -> Void
    private var window: NSWindow?

    init(app: AppModel, openLink: @escaping (URL) -> Void, openInvoice: @escaping (InvoiceRef) -> Void) {
        self.app = app
        self.openLink = openLink
        self.openInvoice = openInvoice
    }

    func show() {
        if window == nil { build() }
        reload()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// For events that can change the content while the window is up: a run finished, settings were saved.
    func refreshIfVisible() {
        if window?.isVisible == true { reload() }
    }

    private func reload() {
        guard let settings = app.settingsState.settings else { return }
        app.state.loadSummaryIfNeeded(settings: settings, paths: app.paths)
    }

    private func build() {
        let root = SummaryView(
            state: app.state, toggleExclusion: { [weak self] in self?.toggle($0, excluded: $1) }, open: openLink, openInvoice: openInvoice
        )
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "Podsumowanie KSeF"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 720, height: 420)
        window.setContentSize(NSSize(width: 760, height: 640))
        window.center()
        self.window = window
    }

    private func toggle(_ row: InvoiceRow, excluded: Bool) {
        let failure = storeExclusion(of: row, excluded: excluded, url: app.paths.estimateExclusions)
        if let failure { logger.notice("could not store the exclusion: \(failure.text, privacy: .public)") }
        app.state.exclusionChanged(failure: failure)
        reload()
    }
}

@MainActor
final class WindowPresenter {
    private let settingsWindow: SettingsWindowController
    private let summaryWindow: SummaryWindowController
    private let invoiceWindow: InvoiceWindowController

    init(settingsWindow: SettingsWindowController, summaryWindow: SummaryWindowController, invoiceWindow: InvoiceWindowController) {
        self.settingsWindow = settingsWindow
        self.summaryWindow = summaryWindow
        self.invoiceWindow = invoiceWindow
    }

    func showSettings() { settingsWindow.show() }
    func showSummary() { summaryWindow.show() }
    func showInvoice(_ refs: [InvoiceRef], at index: Int) { invoiceWindow.show(refs, at: index) }
    func refreshSummaryIfVisible() { summaryWindow.refreshIfVisible() }
}
