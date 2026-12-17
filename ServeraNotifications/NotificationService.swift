import UserNotifications

/// Opens what an installation sealed for this phone (ADR 0077) and shows it; a notification that
/// does not open keeps the relay's placeholder, "New notification".
final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        _ = PushBox.reveal(into: content, from: request.content.userInfo)
        contentHandler(content)
    }
}
