import AppKit

// A menu bar app: no Dock icon (LSUIElement in Info.plist, and .accessory here
// for runs outside a bundle).
//
// In Swift 5 language mode top-level code is not main-actor isolated, so the
// main-actor AppDelegate is created inside assumeIsolated (this is the main thread).
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()  // NSApplication holds its delegate weakly; this keeps it alive during run()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
