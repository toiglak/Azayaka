//
//  Shortcuts.swift
//  Azayaka
//
//  Created by Martin Persson on 2024-08-11.
//

import AppKit
import KeyboardShortcuts
import ScreenCaptureKit

@MainActor
extension AppDelegate {
    func allowShortcuts(_ allow: Bool) {
        if allow {
            KeyboardShortcuts.enable(.recordCurrentDisplay, .recordCurrentWindow, .recordSystemAudio)
        } else {
            KeyboardShortcuts.disable(.recordCurrentDisplay, .recordCurrentWindow, .recordSystemAudio)
        }
    }

    // a ScreenCaptureKit implementation does not work correctly, is it the order of the returned windows perhaps?
    // optionOnScreenOnly mentions "Windows are returned in order from front to back", which might be the magic here.
    func getFocusedWindow() async -> SCWindow? {
        guard let frontAppPID = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        guard frontAppPID != ProcessInfo.processInfo.processIdentifier else { return nil }
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: AnyObject]] else { return nil }

        guard await updateAvailableContent(buildMenu: false) else { return nil } // to make sure we've got the latest content for getValidWindows

        let availableWindows = getValidWindows(frontOnly: false)
        for windowInfo in windowList {
            if let windowPID = windowInfo["kCGWindowOwnerPID"] as? pid_t,
               let windowID = windowInfo["kCGWindowNumber"] as? CGWindowID,
               windowPID == frontAppPID,
               let window = availableWindows.first(where: { $0.windowID == windowID }) {
                return window
            }
        }

        return nil
    }

    func getValidWindows(frontOnly: Bool) -> [SCWindow] {
        guard let availableContent = availableContent else { return [] }
        let frontAppId = frontOnly ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
        // in sonoma, there is a new new purple thing overlaying the traffic lights, I don't really want this to show up.
        // its title is simply "Window", but its bundle id is the same as the parent, so this seems like a strange bodge..
        return availableContent.windows.filter {

            guard let app = $0.owningApplication,
                let title = $0.title, !title.isEmpty else {
                return false
            }
            return !excludedWindows.contains(app.bundleIdentifier)
                && !title.contains("Item-0")
                && title != "Window"
                && (!frontOnly
                    || frontAppId == nil // include all if none is frontmost
                    || (frontAppId == app.processID))
        }
    }
}

extension AppDelegate {
    private enum RecordingShortcut {
        case display, window, audio
    }

    func registerShortcuts() {
        KeyboardShortcuts.onKeyDown(for: .recordSystemAudio) { [weak self] in
            Task { await self?.toggleRecording(.audio) }
        }
        KeyboardShortcuts.onKeyDown(for: .recordCurrentDisplay) { [weak self] in
            Task { await self?.toggleRecording(.display) }
        }
        KeyboardShortcuts.onKeyDown(for: .recordCurrentWindow) { [weak self] in
            Task { await self?.toggleRecording(.window) }
        }
    }

    private func toggleRecording(_ shortcut: RecordingShortcut) async {
        if RecordingService.shared.isBusy {
            await RecordingService.shared.stopRecording()
            return
        }

        allowShortcuts(false)
        defer { allowShortcuts(true) }
        let target: RecordingTarget
        switch shortcut {
        case .audio:
            guard let display = availableContent?.displays.first else { return }
            target = .systemAudio(display)
        case .display:
            guard let displays = availableContent?.displays, let first = displays.first else { return }
            let displayID = getScreenWithMouse()?.displayID
            target = .display(displays.first(where: { $0.displayID == displayID }) ?? first)
        case .window:
            guard let window = await getFocusedWindow() else { return }
            target = .window(window)
        }
        guard let content = availableContent else { return }
        startRecording(target, content: content)
    }
}

extension KeyboardShortcuts.Name {
    static let recordSystemAudio = Self("recordSystemAudio")
    static let recordCurrentWindow = Self("recordCurrentWindow")
    static let recordCurrentDisplay = Self("recordCurrentDisplay")
}
