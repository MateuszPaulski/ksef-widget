import AppKit
import KsefCore
import Observation
import SwiftUI

@MainActor @Observable
final class InvoiceViewState {
    enum Phase: Equatable {
        case loading
        case document(InvoiceDocument)
        case failure(InvoiceFailure)
    }

    private(set) var phase: Phase
    @ObservationIgnored private var request = 0

    init(phase: Phase = .loading) { self.phase = phase }

    func load(_ ref: InvoiceRef, settings: KsefCore.Settings) {
        request += 1
        let current = request
        phase = .loading
        Task { [weak self] in
            let result = await Task.detached { openInvoice(ref, settings: settings, now: Date()) }.value
            self?.finish(result, request: current)
        }
    }

    func fail(_ failure: InvoiceFailure) {
        request += 1
        finish(.failure(failure), request: request)
    }

    // A newer request replaced this one: its result is for a view that is no longer asked for.
    private func finish(_ result: InvoiceOpenResult, request: Int) {
        guard request == self.request else { return }
        switch result {
        case .document(let document):
            phase = .document(document)
        case .failure(let failure):
            logger.notice("viewer: \(failure.kind.rawValue, privacy: .public)")
            phase = .failure(failure)
        }
    }
}

/// The invoice window: one window, reused, whose content a new request replaces.
@MainActor
final class InvoiceWindowController {
    private let state = InvoiceViewState()
    private let actions: InvoiceActions
    private let settings: () -> KsefCore.Settings?
    private var window: NSWindow?

    init(openLink: @escaping (URL) -> Void, openFolder: @escaping (URL) -> Void, settings: @escaping () -> KsefCore.Settings?) {
        actions = InvoiceActions(
            openLink: openLink, showInFinder: { NSWorkspace.shared.activateFileViewerSelecting([$0]) }, openFolder: openFolder
        )
        self.settings = settings
    }

    func show(_ refs: [InvoiceRef], at index: Int) {
        guard refs.indices.contains(index) else { return }
        if window == nil { build() }
        if let settings = settings() {
            state.load(refs[index], settings: settings)
        } else {
            state.fail(InvoiceFailure(
                kind: .folder, text: menuStatusLine(.notConfigured), tone: .error, viewUrl: refs[index].knownViewUrl.flatMap { KsefLink.allowedURL($0.absoluteString) },
                fileURL: nil, folderURL: AppPaths.current.defaultDataDir
            ))
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let hosting = NSHostingController(rootView: InvoiceView(state: state, actions: actions))
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "Podgląd faktury"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 640, height: 480)
        window.setContentSize(NSSize(width: 820, height: 700))
        window.center()
        self.window = window
    }
}
