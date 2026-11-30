import AppKit
import GlyphCapture
import SwiftUI

/// Glyph Bot: the agentic harness. Your agents on the left (a team you message), what each read
/// and saved beside its reply, and the vault and the Glyph apps as Sources, over Glyph Engine.
@main
struct StudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    init() {
        // GlyphCore's shared controls (the foot's gear, the coffee) report their frames here, so a test's
        // `press` can click them like Bot's own. Set before the first frame, or the foot's report is missed.
        if TestDriver.active {
            GlyphTestFrames.record = { id, f in
                if let f { Probe.frames[id] = f; if Probe.counts[id, default: 0] == 0 { Probe.appear(id) } } else { Probe.disappear(id) }
            }
        }
    }

    var body: some Scene {
        Window("Glyph Bot", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1100, minHeight: 700)
                // The vault's tag register, read once at launch as Glyph Jot does. GlyphTagsScreen
                // asks GlyphTags for this app's subset while it draws and is not watching it, so a
                // register that arrives later would leave an open Tags place empty.
                .task { _ = GlyphTags.shared.readVault(Vault.root); await model.refresh(); TestDriver.startIfScripted() }
        }
        .defaultSize(width: Self.windowSize.width, height: Self.windowSize.height)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }

    /// The design's window is 1396x856; STUDIO_WINDOW=WxH overrides (tests pin it).
    static var windowSize: CGSize {
        if let s = Engine.env["STUDIO_WINDOW"]?.split(separator: "x"), s.count == 2, let w = Double(s[0]), let h = Double(s[1]) { return CGSize(width: w, height: h) }
        return CGSize(width: 1396, height: 856)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Tests and screenshots pick the look: STUDIO_APPEARANCE=dark or light.
        if let a = Engine.env["STUDIO_APPEARANCE"] { NSApp.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }
        // Tests pin the window to the design's size so screenshots line up with the renders.
        if Engine.env["STUDIO_WINDOW"] != nil {
            DispatchQueue.main.async {
                guard let w = NSApp.windows.first else { return }
                let size = StudioApp.windowSize
                w.setContentSize(size)
                w.setFrameOrigin(NSPoint(x: 40, y: 40))
            }
        }
    }
}
