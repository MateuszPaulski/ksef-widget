import KsefCore
import UserNotifications

private struct NotificationsDisabled: LocalizedError {
    var errorDescription: String? { "Powiadomienia są wyłączone" }
}

/// The notification center is touched only through here, so an unconfigured launch never reaches it.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = Notifier()

    @MainActor private static var onOpenInvoices: (([InvoiceRef]) -> Void)?

    /// Set at every launch, configured or not: it touches no notification-centre API, and a click after a first setup needs it.
    @MainActor static func setOpenInvoicesHandler(_ handler: @escaping ([InvoiceRef]) -> Void) {
        onOpenInvoices = handler
    }

    /// Called once at launch, before the app finishes launching, so a click that starts the app is delivered.
    @MainActor static func installDelegate() {
        UNUserNotificationCenter.current().delegate = shared
    }

    private static func center() -> UNUserNotificationCenter {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        return center
    }

    static func settings() async -> (allowed: Bool, alertStyleNone: Bool) {
        let settings = await center().notificationSettings()
        let status = settings.authorizationStatus
        return (status == .authorized || status == .provisional, settings.alertStyle == .none)
    }

    /// Prompts only while the owner has not been asked yet.
    static func requestAuthorizationIfNeeded() async throws {
        let center = center()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try await center.requestAuthorization(options: [.alert])
        }
    }

    static func post(_ title: String, _ body: String, ksefNumbers: [String] = []) async throws {
        guard await settings().allowed else { throw NotificationsDisabled() }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if !ksefNumbers.isEmpty { content.userInfo = ["ksefNumbers": ksefNumbers] }
        try await center().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // Without this a notification posted while the app is active (its menu open) is not shown.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    // The numbers are checked again here: a notification's userInfo is not trusted.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let refs = invoiceRefs(fromUserInfo: response.notification.request.content.userInfo)
        guard !refs.isEmpty else { return }
        await MainActor.run { Notifier.onOpenInvoices?(refs) }
    }
}
