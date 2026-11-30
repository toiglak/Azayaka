//
//  AppDelegate.swift
//  Azayaka
//

import Cocoa
import ScreenCaptureKit
import UserNotifications
import SwiftUI

@main
struct Azayaka: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        Settings {
            Preferences()
                .fixedSize()
        }
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    var availableContent: SCShareableContent?
    var updateTimer: Timer?

    private(set) var terminationPending = false

    let excludedWindows = ["com.apple.dock", "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.systemuiserver", "com.apple.WindowManager", "dev.mnpn.Azayaka", "com.gaosun.eul", "com.pointum.hazeover", "net.matthewpalmer.Vanilla", "com.dwarvesv.minimalbar", "com.bjango.istatmenus.status"]

    var statusItem: NSStatusItem?
    var menu = NSMenu()
    let info = NSMenuItem(title: "One moment, waiting on update".local, action: nil, keyEquivalent: "")
    let noneAvailable = NSMenuItem(title: "None available".local, action: nil, keyEquivalent: "")
    let ud = UserDefaults.standard
    let UpdateHandler = Updates()

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        lazy var userDesktop = (NSSearchPathForDirectoriesInDomains(.desktopDirectory, .userDomainMask, true) as [String]).first!

        let saveDirectory = (UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") ?? userDesktop) as NSString

        ud.register(
            defaults: [
                Preferences.kFrameRate: 60,
                Preferences.kHighResolution: true,
                Preferences.kVideoQuality: 1.0,
                Preferences.kVideoFormat: VideoFormat.mp4.rawValue,
                Preferences.kEncoder: Encoder.h264.rawValue,
                Preferences.kEnableHDR: utsname.isAppleSilicon,
                Preferences.kHideSelf: false,
                Preferences.kFrontApp: false,
                Preferences.kShowMouse: true,

                Preferences.kAudioFormat: AudioFormat.aac.rawValue,
                Preferences.kAudioQuality: AudioQuality.high.rawValue,
                Preferences.kRecordMic: false,

                Preferences.kFileName: "Recording at %t".local,
                Preferences.kSaveDirectory: saveDirectory,
                Preferences.kAutoClipboard: false,

                Preferences.kUpdateCheck: true,
                Preferences.kCountdownSecs: 0,
                Preferences.kSystemRecorder: false
            ]
        )

        registerShortcuts()
        RecordingService.shared.onStateChange = { [weak self] in
            self?.updateIcon()
            self?.createMenu()
        }
        RecordingService.shared.onRecordingSaved = { [weak self] url, copied in
            if copied { self?.copyToClipboard([url as NSURL]) }
            self?.sendRecordingFinishedNotification(fileURL: url, copied: copied)
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateIcon()
        statusItem?.menu = menu
        menu.minimumWidth = 250
        Task { await updateAvailableContent(buildMenu: true) }
        
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error = error { print("Notification authorisation denied: \(error.localizedDescription)") }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: NSApplication.shared,
            queue: OperationQueue.main
        ) { [self] notification -> Void in
            Task { await updateAvailableContent(buildMenu: true) }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: OperationQueue.main
        ) { [weak self] _ in
            Task { @MainActor in
                if let self, self.availableContent == nil {
                    await self.updateAvailableContent(buildMenu: true)
                }
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: OperationQueue.main
        ) { _ in
            Task { @MainActor in
                await RecordingService.shared.stopRecording()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: OperationQueue.main
        ) { _ in
            Task { @MainActor in
                await RecordingService.shared.stopRecording()
            }
        }

        #if !DEBUG
        if ud.bool(forKey: Preferences.kUpdateCheck) {
            UpdateHandler.checkForUpdates()
        }
        #endif
    }

    @discardableResult
    func updateAvailableContent(buildMenu: Bool) async -> Bool {
        defer { if buildMenu { createMenu() } }
        if !CGPreflightScreenCaptureAccess() {
            availableContent = nil
            return false
        }
        do {
            availableContent = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            availableContent = nil
            print("Failed to fetch available content: ".local, error.localizedDescription)
            return false
        }
        return true
    }

    @objc func openScreenCapturePermissions() {
        if !CGRequestScreenCaptureAccess() {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        } else {
            Task { await updateAvailableContent(buildMenu: true) }
        }
    }

    func copyToClipboard(_ content: [any NSPasteboardWriting]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(content)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationPending { return .terminateCancel }
        guard RecordingService.shared.isBusy else { return .terminateNow }
        terminationPending = true
        Task { @MainActor in
            await RecordingService.shared.stopRecording()
            terminationPending = false
            sender.terminate(self)
        }
        // AppKit's deferred termination runs a modal loop that can block main-actor work.
        // Finish on the normal run loop before asking AppKit to quit again.
        return .terminateCancel
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }
}
