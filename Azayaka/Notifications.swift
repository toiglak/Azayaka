//
//  Notifications.swift
//  Azayaka
//

import AppKit
import UserNotifications

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler:
                                @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        guard let recordingFilePath = (userInfo["recordingFilePath"] as? String) else { completionHandler(); return }

        switch response.actionIdentifier {
        case "moveRecordingToTrash":
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: recordingFilePath), resultingItemURL: nil)
            } catch {
                print("Attempt at moving recording to trash failed: \(error.localizedDescription)")
            }
        case "copyRecordingToClipboard":
            copyToClipboard([NSURL(fileURLWithPath: recordingFilePath)])
        default: // focus finder and select file
            NSWorkspace.shared.selectFile(URL(fileURLWithPath: recordingFilePath).path, inFileViewerRootedAtPath: "")
        }

        completionHandler()
    }
}
