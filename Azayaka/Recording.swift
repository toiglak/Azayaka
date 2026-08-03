//
//  Recording.swift
//  Azayaka
//

import ScreenCaptureKit
import AppKit

@MainActor
extension AppDelegate {
    @objc func prepRecord(_ sender: NSMenuItem) {
        guard let availableContent = availableContent else {
            print("no available content?")
            allowShortcuts(true)
            return
        }

        let targetScreen = availableContent.displays.first(where: { sender.title == $0.displayID.description })
        let targetWindow = availableContent.windows.first(where: { sender.title == $0.windowID.description })

        let streamType: StreamType
        switch sender.identifier?.rawValue {
        case "window":  streamType = .window
        case "display": streamType = .screen
        case "audio":   streamType = .systemaudio
        default: return
        }

        currentScreen = targetScreen
        currentWindow = targetWindow
        currentStreamType = streamType

        statusItem?.menu = nil

        let countdown = ud.integer(forKey: Preferences.kCountdownSecs)
        if countdown > 0 {
            let cdMenu = NSMenu()
            cdMenu.addItem(NSMenuItemWithIcon(icon: "chevron.forward.2", title: "Skip countdown".local, action: #selector(skipCountdown)))
            cdMenu.addItem(NSMenuItemWithIcon(icon: "xmark", title: "Cancel".local, action: #selector(stopCountdown)))
            addMenuFooter(toMenu: cdMenu)
            statusItem?.menu = cdMenu
        }

        allowShortcuts(true)
        Task { @MainActor in
            guard await CountdownManager.shared.showCountdown(countdown) else {
                await stopRecording(withError: true)
                return
            }
            allowShortcuts(false)
            await RecordingService.shared.startRecording(
                type: streamType,
                targetDisplay: targetScreen,
                targetWindow: targetWindow,
                availableContent: availableContent
            )
            allowShortcuts(true)
            updateIcon()
            createMenu()
        }
    }

    @objc func stopCountdown() { CountdownManager.shared.finishCountdown(startRecording: false) }
    @objc func skipCountdown() { CountdownManager.shared.finishCountdown(startRecording: true) }

    @objc func stopRecording(withError: Bool = false) {
        Task { @MainActor in
            statusItem?.menu = nil
            updateTimer?.invalidate()
            await RecordingService.shared.stopRecording(withError: withError)
            currentScreen = nil
            currentWindow = nil
            currentStreamType = nil
            allowShortcuts(true)
            updateIcon()
            createMenu()
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        return deviceDescription[NSDeviceDescriptionKey(rawValue: "NSScreenNumber")] as? CGDirectDisplayID
    }
}
