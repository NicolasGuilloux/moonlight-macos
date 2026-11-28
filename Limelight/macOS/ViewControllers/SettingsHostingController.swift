//
//  SettingsHostingController.swift
//  Moonlight for macOS
//
//  Created by Michael Kenny on 15/1/2024.
//  Copyright © 2024 Moonlight Game Streaming Project. All rights reserved.
//

import Cocoa
import SwiftUI
import Combine

class SettingsHostingController<RootView: View>: NSWindowController {
    convenience init(rootView: RootView) {
        let hostingController = NSHostingController(rootView: rootView)
        
        let window = NSWindow(contentViewController: hostingController)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.collectionBehavior = [.fullScreenNone]
        window.tabbingMode = .disallowed
        window.title = "Settings"
        
        self.init(window: window)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        // Otherwise AppKit focuses the first text field of the pane, which shows a blinking cursor in it.
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(nil)
        }
    }
}

@objc class SettingsWindowObjCBridge: NSView {
    @objc class func makeSettingsWindow() -> NSWindowController {
        SettingsHostingController(rootView: SettingsView())
    }
}
