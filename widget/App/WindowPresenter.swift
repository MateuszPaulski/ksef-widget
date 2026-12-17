import AppKit
import KsefCore
import SwiftUI

/// The summary window and everything its checkboxes and links do.
@MainActor
final class SummaryWindowController {
    private let app: AppModel
    private let openLink: (URL) -> Void
    private var window: NSWindow?

    init(app: AppModel, openLink: @escaping (URL) -> Void) {
        self.app = app
        self.openLink = openLink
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
        let root = SummaryView(state: app.state, toggleExclusion: { [weak self] in self?.toggle($0, excluded: $1) }, open: openLink)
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
        do {
            try setExclusion(of: row, excluded: excluded, url: app.paths.estimateExclusions)
        } catch {
            logger.notice("could not store the exclusion: \(errorMessage(error), privacy: .public)")
        }
        app.state.exclusionChanged()
        reload()
    }
}

/// One window per kind, built on first use and reused.
@MainActor
final class WindowPresenter {
    private let settingsWindow: SettingsWindowController
    private let summaryWindow: SummaryWindowController

    init(settingsWindow: SettingsWindowController, summaryWindow: SummaryWindowController) {
        self.settingsWindow = settingsWindow
        self.summaryWindow = summaryWindow
    }

    func showSettings() { settingsWindow.show() }
    func showSummary() { summaryWindow.show() }
    func refreshSummaryIfVisible() { summaryWindow.refreshIfVisible() }
}
