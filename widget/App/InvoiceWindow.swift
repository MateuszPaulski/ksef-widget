import AppKit
import KsefCore
import Observation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Which copy button just worked: it reads `Skopiowano` for a moment.
enum InvoiceCopy: Equatable { case ksefNumber, invoice }

@MainActor @Observable
final class InvoiceViewState {
    enum Phase: Equatable {
        case loading
        case document(InvoiceDocument)
        case failure(InvoiceFailure)
    }

    private(set) var phase: Phase
    var preparingPdf: Bool
    var stepper: InvoiceStepper
    var copied: InvoiceCopy?
    @ObservationIgnored private var request = 0

    init(
        phase: Phase = .loading, preparingPdf: Bool = false, stepper: InvoiceStepper = InvoiceStepper(count: 1, index: 0),
        copied: InvoiceCopy? = nil
    ) {
        self.phase = phase
        self.preparingPdf = preparingPdf
        self.stepper = stepper
        self.copied = copied
    }

    func load(_ ref: InvoiceRef, settings: KsefCore.Settings) {
        request += 1
        let current = request
        copied = nil
        phase = .loading
        Task { [weak self] in
            let result = await Task.detached { openInvoice(ref, settings: settings) }.value
            self?.finish(result, request: current)
        }
    }

    func fail(_ failure: InvoiceFailure) {
        copied = nil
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
    private let openLink: (URL) -> Void
    private let openFolder: (URL) -> Void
    private let settings: () -> KsefCore.Settings?
    private let pasteboard: PlainTextPasteboard
    private var resetCopied: Task<Void, Never>?
    private var window: NSWindow?
    private var refs: [InvoiceRef] = []
    private lazy var actions = InvoiceActions(
        openLink: openLink, showInFinder: { NSWorkspace.shared.activateFileViewerSelecting([$0]) }, openFolder: openFolder,
        savePdf: { [weak self] in self?.savePdf($0) }, printPdf: { [weak self] in self?.printPdf($0) },
        step: { [weak self] in self?.step($0) },
        copyKsefNumber: { [weak self] in self?.copyKsefNumber($0) }, copyInvoice: { [weak self] in self?.copyInvoice($0) }
    )

    init(
        openLink: @escaping (URL) -> Void, openFolder: @escaping (URL) -> Void, settings: @escaping () -> KsefCore.Settings?,
        pasteboard: PlainTextPasteboard = .general
    ) {
        self.openLink = openLink
        self.openFolder = openFolder
        self.settings = settings
        self.pasteboard = pasteboard
    }

    /// A new request replaces the refs the window holds.
    func show(_ refs: [InvoiceRef], at index: Int) {
        guard refs.indices.contains(index) else { return }
        if window == nil { build() }
        self.refs = refs
        state.stepper = InvoiceStepper(count: refs.count, index: index)
        open(refs[index])
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func step(_ delta: Int) {
        let target = state.stepper.index + delta
        guard refs.indices.contains(target) else { return }
        state.stepper.index = target
        open(refs[target])
    }

    private func open(_ ref: InvoiceRef) {
        if let settings = settings() {
            state.load(ref, settings: settings)
        } else {
            state.fail(.notConfigured(viewUrl: ref.allowedKnownViewUrl))
        }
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

    // MARK: copy

    private func copyKsefNumber(_ document: InvoiceDocument) {
        if pasteboard.writeKsefNumber(document.ksefNumber) { flash(.ksefNumber) }
    }

    private func copyInvoice(_ document: InvoiceDocument) {
        pasteboard.write(invoicePlainText(document))
        flash(.invoice)
    }

    private func flash(_ copy: InvoiceCopy) {
        state.copied = copy
        resetCopied?.cancel()
        resetCopied = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self, state.copied == copy else { return }
            state.copied = nil
        }
    }

    // MARK: PDF

    private func savePdf(_ document: InvoiceDocument) {
        preparePdf(document) { [weak self] data in self?.askWhereToSave(data, document) }
    }

    private func printPdf(_ document: InvoiceDocument) {
        preparePdf(document) { [weak self] data in self?.print(data, document) }
    }

    /// Does nothing while another PDF is being made or when the window no longer shows this invoice.
    private func preparePdf(_ document: InvoiceDocument, then use: @escaping (Data) -> Void) {
        guard !state.preparingPdf, state.phase == .document(document) else { return }
        state.preparingPdf = true
        Task { [weak self] in
            // A pause, not a yield: the window must draw the phase before `make` holds the main thread.
            try? await Task.sleep(for: .milliseconds(50))
            guard let self else { return }
            defer { state.preparingPdf = false }
            guard state.phase == .document(document) else { return }
            do {
                use(try InvoicePDF.make(document))
            } catch {
                showAlert(error)
            }
        }
    }

    private func askWhereToSave(_ data: Data, _ document: InvoiceDocument) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = pdfFileName(issueDate: document.issueDate, invoiceNumber: document.invoiceNumber, ksefNumber: document.ksefNumber)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                self?.showAlert(error)
            }
        }
    }

    private func print(_ data: Data, _ document: InvoiceDocument) {
        guard let window else { return }
        let info = NSPrintInfo()
        info.paperSize = InvoicePDF.pageSize
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        guard let pdf = PDFDocument(data: data),
            let operation = pdf.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: false)
        else { return showAlert(title: "Nie można wydrukować PDF", detail: nil) }
        operation.jobTitle = InvoicePDF.printJobTitle(ksefNumber: document.ksefNumber)
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    private func showAlert(_ error: any Error) {
        let text = InvoicePDF.alertText(for: error)
        showAlert(title: text.title, detail: text.detail)
    }

    private func showAlert(title: String, detail: String?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail ?? ""
        alert.beginSheetModal(for: window)
    }
}
