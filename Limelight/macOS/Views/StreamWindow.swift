//
//  StreamWindow.swift
//  Moonlight for macOS
//
//  Native full screen keeps windows below the camera housing on screens with a notch.
//  When the stream covers the whole panel, full screen instead uses a borderless window
//  covering the entire screen, with the menu bar and Dock hidden.
//

import AppKit

@objc(MoonlightStreamWindow)
class StreamWindow: NSWindow {
    /// Toggling full screen covers the whole screen, notch area included, instead of using native full screen.
    @objc var coversNotchInFullScreen = false

    @objc private(set) var isCoveringScreen = false

    /// Called after the window enters or leaves the full screen mode that covers the notch.
    @objc var coveringScreenDidChange: (() -> Void)?

    private var savedFrame = NSRect.zero
    private var savedStyleMask: NSWindow.StyleMask = []
    private var savedContentAspectRatio = NSSize.zero

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        isCoveringScreen ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func toggleFullScreen(_ sender: Any?) {
        if isCoveringScreen {
            stopCoveringScreen()
        } else if coversNotchInFullScreen && !styleMask.contains(.fullScreen) {
            startCoveringScreen()
        } else {
            super.toggleFullScreen(sender)
        }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleFullScreen(_:)) && isCoveringScreen {
            menuItem.title = "Exit Full Screen"
            return true
        }
        return super.validateMenuItem(menuItem)
    }

    override func becomeKey() {
        super.becomeKey()
        if isCoveringScreen {
            NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        }
    }

    override func resignKey() {
        super.resignKey()
        if isCoveringScreen {
            NSApp.presentationOptions = []
        }
    }

    override func close() {
        if isCoveringScreen {
            // Restore the windowed frame first so the frame autosave keeps it.
            stopCoveringScreen(notify: false)
        }
        super.close()
    }

    private func startCoveringScreen() {
        guard let screen = screen ?? NSScreen.main else {
            return
        }

        savedFrame = frame
        savedStyleMask = styleMask
        savedContentAspectRatio = contentAspectRatio
        isCoveringScreen = true

        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        styleMask = [.borderless]
        resizeIncrements = NSSize(width: 1, height: 1)
        setFrame(screen.frame, display: true)
        makeKeyAndOrderFront(nil)

        coveringScreenDidChange?()
    }

    private func stopCoveringScreen(notify: Bool = true) {
        isCoveringScreen = false

        NSApp.presentationOptions = []
        styleMask = savedStyleMask
        if savedContentAspectRatio != .zero {
            contentAspectRatio = savedContentAspectRatio
        }
        setFrame(savedFrame, display: true)

        if notify {
            coveringScreenDidChange?()
        }
    }
}
