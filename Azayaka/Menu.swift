//
//  Menu.swift
//  Azayaka
//
//  Created by Martin Persson on 2022-12-26.
//
import SwiftUI
import ScreenCaptureKit
import ServiceManagement
import KeyboardShortcuts

@MainActor
extension AppDelegate: NSMenuDelegate {
    func createMenu() {
        menu.removeAllItems()
        menu.delegate = self

        updateTimer?.invalidate()
        updateTimer = nil

        let service = RecordingService.shared
        switch service.state {
        case .countdown:
            menu.addItem(NSMenuItemWithIcon(icon: "chevron.forward.2", title: "Skip countdown".local, action: #selector(skipCountdown)))
            menu.addItem(NSMenuItemWithIcon(icon: "xmark", title: "Cancel".local, action: #selector(stopRecording)))
        case .preparing:
            menu.addItem(header("Starting recording…".local))
            menu.addItem(NSMenuItem(title: "Stop Recording".local, action: #selector(stopRecording), keyEquivalent: ""))
        case .stopping:
            menu.addItem(header("Saving recording…".local))
        case .recording:
            if let target = service.targetName {
                menu.addItem(header(String(format: "Recording %@".local, target), size: 12))
            }
            menu.addItem(NSMenuItem(title: "Stop Recording".local, action: #selector(stopRecording), keyEquivalent: ""))
            menu.addItem(NSMenuItem.separator())
            menu.addItem(info)

            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateMenu() }
            }
            updateTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            updateMenu()
        case .idle:
            guard let availableContent else {
                let infoItem = NSMenuItem(title: "Azayaka requires screen recording permissions.".local, action: #selector(openScreenCapturePermissions), keyEquivalent: "")
                infoItem.target = self
                menu.addItem(infoItem)
                addMenuFooter(toMenu: menu)
                statusItem?.menu = menu
                return
            }
            menu.addItem(header("Audio-only".local))

            let audio = NSMenuItem(title: "System Audio".local, action: #selector(prepRecord), keyEquivalent: "")
            audio.identifier = NSUserInterfaceItemIdentifier(rawValue: "audio")
            menu.addItem(audio)
            menu.addItem(NSMenuItem.separator())
            menu.addItem(header("Displays".local))

            for (i, display) in availableContent.displays.enumerated() {

                let screenName = NSScreen.screens.first(where: { $0.displayID == display.displayID })?.localizedName ?? String(format: "Display %lld".local, Int64(i + 1))
                let displayItem = NSMenuItem(title: "Unknown Display".local, action: #selector(prepRecord), keyEquivalent: "")
                let displayName = screenName + (display.displayID == CGMainDisplayID() ? " (Main)".local : "") + " "
                let displayNameStr = NSMutableAttributedString(string: displayName)
                if let currentDisplayID = getScreenWithMouse()?.displayID {
                    if display.displayID == currentDisplayID {
                        let imageAttachment = NSTextAttachment()
                        imageAttachment.image = NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: "current screen".local)
                        let imageString = NSAttributedString(attachment: imageAttachment)
                        displayNameStr.append(imageString)
                    }
                }
                displayItem.attributedTitle = displayNameStr
                displayItem.setAccessibilityLabel(displayName)
                displayItem.title = display.displayID.description
                displayItem.identifier = NSUserInterfaceItemIdentifier(rawValue: "display")
                menu.addItem(displayItem)
            }
            menu.addItem(NSMenuItem.separator())
            menu.addItem(header("Windows".local))

            menu.addItem(noneAvailable)
            refreshWindows(frontOnly: ud.bool(forKey: Preferences.kFrontApp))
        }

        addMenuFooter(toMenu: menu)
        statusItem?.menu = menu
    }

    func updateMenu() {
        if case .recording = RecordingService.shared.state {
            updateIcon()
            info.attributedTitle = NSAttributedString(string: String(format: "Duration: %@\nFile size: %@".local, arguments: [RecordingService.shared.getRecordingLength(), RecordingService.shared.getRecordingSize()]))
        }
    }

    func refreshWindows(frontOnly: Bool) {
        let windows = getValidWindows(frontOnly: frontOnly)
        noneAvailable.isHidden = !windows.isEmpty
        for window in windows { newWindow(window: window) }
    }

    func getAppIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage? {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            return icon
        }
        return NSImage(systemSymbolName: "questionmark.app.dashed", accessibilityDescription: "application icon".local)
    }
    
    func getScreenWithMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let screenWithMouse = (screens.first { NSMouseInRect(mouseLocation, $0.frame, false) })
        return screenWithMouse
    }

    func newWindow(window: SCWindow) {
        let appName = window.owningApplication?.applicationName ?? "Unknown App".local
        let appBundleIdentifier = window.owningApplication?.bundleIdentifier ?? "Unknown App".local
        let subMenuItem = NSMenuItem(title: "Unknown".local, action: #selector(prepRecord), keyEquivalent: "")
        subMenuItem.attributedTitle = getFancyWindowString(window: window)
        subMenuItem.title = String(window.windowID)
        subMenuItem.identifier = NSUserInterfaceItemIdentifier("window")
        subMenuItem.setAccessibilityLabel(String(format: "Window title: %@".local, (window.title ?? "No title".local))) // VoiceOver will otherwise read the window ID (the item's non-attributed title)

        if let item = menu.items.first(where: { ($0.title == appBundleIdentifier) && $0.identifier?.rawValue ?? "" == "application" }) {
            item.submenu?.addItem(subMenuItem)
        } else {
            if !ud.bool(forKey: Preferences.kFrontApp) {
                let app = NSMenuItem(title: "Unknown".local, action: nil, keyEquivalent: "")
                app.attributedTitle = getAppNameAttachment(window: window)
                app.title = appBundleIdentifier // if the title isn't placed after the attributed, getting the title will return the attributedTitle
                app.identifier = NSUserInterfaceItemIdentifier("application")
                app.setAccessibilityLabel(String(format: "App name: %@".local, appName)) // VoiceOver will otherwise read the app bundle identifier (the item's non-attributed title)
                let subMenu = NSMenu()
                subMenu.addItem(subMenuItem)
                app.submenu = subMenu
                menu.insertItem(app, at: menu.index(of: noneAvailable))
            } else {
                menu.insertItem(subMenuItem, at: menu.index(of: noneAvailable))
            }
        }
    }

    func getAppNameAttachment(window: SCWindow) -> NSAttributedString {
        let appID = window.owningApplication?.bundleIdentifier ?? "Unknown App".local
        let imageAttachment = NSTextAttachment()
        imageAttachment.image = getAppIcon(forBundleIdentifier: appID)
        imageAttachment.bounds = CGRectMake(0, -3, 16, 16)
        let output = NSMutableAttributedString()
        output.append(NSAttributedString(attachment: imageAttachment))
        output.append(NSMutableAttributedString(string: " " + (window.owningApplication?.applicationName ?? "Unknown App".local)))
        return output
    }

    func getFancyWindowString(window: SCWindow) -> NSAttributedString {
        let imageAttachment = NSTextAttachment()
        imageAttachment.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "window icon".local)
        let imageString = NSAttributedString(attachment: imageAttachment)

        let str = NSAttributedString(string: " " + (window.title ?? "No title".local))

        let output = NSMutableAttributedString()
        output.append(imageString)
        output.append(str)
        return output
    }

    func header(_ title: String, size: CGFloat = 10) -> NSMenuItem {
        let headerItem: NSMenuItem
        if #available(macOS 14.0, *) {
            headerItem = NSMenuItem.sectionHeader(title: title.uppercased())
        } else {
            headerItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            headerItem.attributedTitle = NSAttributedString(string: title.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: size, weight: .heavy)])
        }
        return headerItem
    }

    func addMenuFooter(toMenu menu: NSMenu) {
        menu.addItem(NSMenuItem.separator())
        if let updateNotice = UpdateHandler.createUpdateNotice() {
            menu.addItem(updateNotice)
        }
        menu.addItem(NSMenuItem(title: "Preferences…".local, action: #selector(openPreferences), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Quit Azayaka".local, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func menuWillOpen(_ menu: NSMenu) {
        allowShortcuts(false) // as per documentation - https://github.com/sindresorhus/KeyboardShortcuts/blob/main/Sources/KeyboardShortcuts/NSMenuItem%2B%2B.swift#L47
        if !RecordingService.shared.isBusy {
            Task { await updateAvailableContent(buildMenu: true) }
        }
    }
    
    func menuDidClose(_ menu: NSMenu) {
        allowShortcuts(true)
    }

    func updateIcon() {
        if let button = statusItem?.button {
            let service = RecordingService.shared
            let isRecording: Bool
            if case .recording = service.state { isRecording = true } else { isRecording = false }
            let iconView = NSHostingView(rootView: MenuBar(recordingStatus: isRecording, recordingLength: service.getRecordingLength()))
            iconView.frame = NSRect(x: 0, y: 1, width: isRecording ? 72 : 33, height: 20)
            button.subviews = [iconView]
            button.frame = iconView.frame
            button.setAccessibilityLabel("Azayaka")
        }
    }

    @objc func openUpdatePage() {
        if let urlStr = UpdateHandler.updateURL, let url = URL(string: urlStr) {
            NSWorkspace.shared.open(url)
        }
    }
}

class NSMenuItemWithIcon: NSMenuItem {
    init(icon: String, title: String, action: Selector?, keyEquivalent: String = "") {
        super.init(title: title, action: action, keyEquivalent: keyEquivalent)
        let attr = NSMutableAttributedString()
        let imageAttachment = NSTextAttachment()
        imageAttachment.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) // todo: consider a11y?
        attr.append(NSAttributedString(attachment: imageAttachment))
        attr.append(NSAttributedString(string: " \(title)"))
        self.attributedTitle = attr
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not a thing")
    }
}
