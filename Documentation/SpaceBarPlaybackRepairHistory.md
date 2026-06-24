# Space Bar Playback Toggle History

Date: 2026-06-24

This file records the implementation of space bar play/pause toggling when the
Hermes main window has focus.

## Problem

`HermesApp.swift` already declared a Play/Pause command with
`.keyboardShortcut(.space, modifiers: [])` in the Pandora `CommandMenu`, but
the shortcut was silently ignored. macOS does not support bare keys (no
modifier) as menu keyboard shortcuts — the binding is accepted at the API level
but never fires.

## Solution

Installed an `NSEvent` local monitor in `MinimalAppDelegate` that intercepts
`keyDown` events for the space bar before they reach the responder chain. A
local monitor only fires for events delivered to this app's own windows, so
the shortcut is naturally scoped to when Hermes has focus.

## File Changed

`Sources/Swift/MinimalAppDelegate.swift`

### Changes

**Added property:**
```swift
private var spaceKeyMonitor: Any?
```

**Added call at end of `applicationDidFinishLaunching`:**
```swift
installSpaceKeyMonitor()
```

**Added method:**
```swift
private func installSpaceKeyMonitor() {
    spaceKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
        guard event.keyCode == 49,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty
        else { return event }

        MainActor.assumeIsolated {
            let appState = AppState.shared
            guard appState.currentView == .player else { return }
            if let firstResponder = NSApp.keyWindow?.firstResponder,
               firstResponder is NSText { return }
            appState.playerViewModel.playPause()
        }
        return nil
    }
}
```

**Updated `applicationWillTerminate` to remove the monitor:**
```swift
func applicationWillTerminate(_ notification: Notification) {
    if let monitor = spaceKeyMonitor {
        NSEvent.removeMonitor(monitor)
    }
    saveState()
}
```

## Guards

| Guard | Reason |
|---|---|
| `keyCode == 49` | Space bar only |
| `modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty` | Pass through Cmd+Space (Spotlight), Shift+Space, etc. |
| `appState.currentView == .player` | No-op during login or loading screens |
| `firstResponder is NSText` | Preserve space-bar typing in search fields |
| `MainActor.assumeIsolated` | `AppState` and `PlayerViewModel` are `@MainActor`; the monitor callback runs on the main thread synchronously but outside Swift concurrency's actor inference |
| `return nil` | Consume the event so it does not also insert a space elsewhere |
