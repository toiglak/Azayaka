//
//  Notifications.swift
//  Azayaka
//

import AppKit
import UserNotifications

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        guard let recordingFilePath = (userInfo["recordingFilePath"] as? String) else { completionHandler(); return }
        let action = response.actionIdentifier
        let url = URL(fileURLWithPath: recordingFilePath)
        Task { @MainActor in
            defer { completionHandler() }
            switch action {
            case "moveRecordingToTrash":
                do {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                } catch {
                    print("Attempt at moving recording to trash failed: \(error.localizedDescription)")
                }
            case "copyRecordingToClipboard":
                copyToClipboard([url as NSURL])
            default:
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
    }
}

extension AppDelegate {
    func sendRecordingFinishedNotification(fileURL: URL, copied: Bool) {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = copied ? "Recording Completed and Copied".local : "Recording Completed".local
        content.body = String(format: "File saved to: %@".local, fileURL.path)
        content.userInfo = ["recordingFilePath": fileURL.path]
        content.sound = .default
        content.categoryIdentifier = "recordingFinished"

        let trash = UNNotificationAction(identifier: "moveRecordingToTrash", title: "Move to Trash".local, options: .destructive)
        let copy = UNNotificationAction(identifier: "copyRecordingToClipboard", title: "Copy to Clipboard".local)
        center.setNotificationCategories([UNNotificationCategory(
            identifier: "recordingFinished", actions: copied ? [trash] : [trash, copy], intentIdentifiers: []
        )])
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request) { error in
            if let error { print("Notification failed to send: \(error.localizedDescription)") }
        }
    }
}
