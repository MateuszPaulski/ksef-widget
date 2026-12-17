/// Where the viewer stands among the invoices a notification announced; it never wraps around.
struct InvoiceStepper: Equatable {
    let count: Int
    var index: Int

    var label: String { "\(index + 1) z \(count)" }
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index < count - 1 }
    var isShown: Bool { count > 1 }
}
