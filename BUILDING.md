# Building Azayaka

This document provides instructions for compiling Azayaka locally and handling macOS Screen Recording (TCC) permissions correctly.

## Requirements

- **macOS**: 13.0 or higher
- **Xcode**: 14.0 or higher (with Swift 5.7+)

---

## Building from Command Line

### 1. Build Debug Configuration
```bash
xcodebuild -scheme Azayaka -configuration Debug CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build
```

### 2. Build Release Configuration
```bash
xcodebuild -scheme Azayaka -configuration Release CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build
```

---

## Code Signing & macOS Screen Recording Permissions (TCC)

macOS TCC (Transparency, Consent, and Control) requires Screen Recording permissions to be bound to a stable **Bundle Identifier** (`dev.mnpn.Azayaka`) and code signature. 

If built locally without explicit code signing, the linker assigns a default executable signature without binding `Info.plist`, which prevents macOS Privacy & Security settings from matching the running binary.

### Ad-Hoc Signing Built Bundle

After copying or building the `.app` bundle to `/Applications/Azayaka.app`, sign it with an ad-hoc signature:

```bash
codesign --force --deep --sign - --identifier dev.mnpn.Azayaka /Applications/Azayaka.app
```

---

## Troubleshooting Permissions

If macOS Screen Recording permissions are toggled on in **System Settings** $\rightarrow$ **Privacy & Security** $\rightarrow$ **Screen & System Audio Recording** but Azayaka still prompts for permissions:

1. Quit Azayaka:
   ```bash
   pkill Azayaka
   ```
2. Reset the Screen Capture TCC state for the bundle identifier:
   ```bash
   tccutil reset ScreenCapture dev.mnpn.Azayaka
   ```
3. Re-sign the app bundle:
   ```bash
   codesign --force --deep --sign - --identifier dev.mnpn.Azayaka /Applications/Azayaka.app
   ```
4. Relaunch `/Applications/Azayaka.app` and grant Screen Recording access when prompted in System Settings.
