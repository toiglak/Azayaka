//
//  AppDelegate.swift
//  Azayaka
//

import AVFoundation
import AVFAudio
import Cocoa
import KeyboardShortcuts
import ScreenCaptureKit
import UserNotifications
import SwiftUI

@main
struct Azayaka: App {
    @StateObject private var appState = AppState()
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

    var currentScreen: SCDisplay?
    var currentWindow: SCWindow?
    var currentStreamType: StreamType?

    let excludedWindows = ["com.apple.dock", "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.systemuiserver", "com.apple.WindowManager", "dev.mnpn.Azayaka", "com.gaosun.eul", "com.pointum.hazeover", "net.matthewpalmer.Vanilla", "com.dwarvesv.minimalbar", "com.bjango.istatmenus.status"]

    var statusItem: NSStatusItem?
    var menu = NSMenu()
    let info = NSMenuItem(title: "One moment, waiting on update".local, action: nil, keyEquivalent: "")
    let noneAvailable = NSMenuItem(title: "None available".local, action: nil, keyEquivalent: "")
    let preferences = NSWindow()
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
        ) { [self] _ -> Void in
            if availableContent == nil {
                Task { await updateAvailableContent(buildMenu: true) }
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

    func updateAvailableContent(buildMenu: Bool) async -> Bool {
        if !CGPreflightScreenCaptureAccess() {
            availableContent = nil
            DispatchQueue.main.async {
                if buildMenu {
                    self.createMenu()
                }
            }
            return false
        }
        do {
            availableContent = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            availableContent = nil
            print("Failed to fetch available content: ".local, error.localizedDescription)
            DispatchQueue.main.async {
                if buildMenu {
                    self.createMenu()
                }
            }
            return false
        }
        DispatchQueue.main.async {
            if buildMenu {
                self.createMenu()
            }
            self.refreshWindows(frontOnly: self.ud.bool(forKey: Preferences.kFrontApp))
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

    func applicationWillTerminate(_ aNotification: Notification) {
        if RecordingService.shared.isRecording {
            Task { @MainActor in
                await RecordingService.shared.stopRecording()
            }
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }
}

extension String {
    var local: String { return NSLocalizedString(self, comment: "") }
}
