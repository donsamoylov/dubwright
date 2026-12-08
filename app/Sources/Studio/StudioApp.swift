import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onQuit: (() -> Void)?
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationWillTerminate(_ n: Notification) { onQuit?() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

@main
struct StudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = Store()
    @StateObject private var player = Player()
    @StateObject private var setup = Setup()

    init() { Bundled.sync() }

    var body: some Scene {
        WindowGroup("Dubwright") {
            Root()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(setup)
                .frame(minWidth: 820, minHeight: 600)
                .onAppear { delegate.onQuit = { [store] in store.engines.stopAll() } }
        }
        .defaultSize(width: 980, height: 820)
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Models…") { setup.showSheet = true; setup.check() }
            }
        }
    }
}

/// Until the models are in place the window shows only the download screen.
struct Root: View {
    @EnvironmentObject var setup: Setup
    var body: some View {
        Group {
            if setup.ready { MainView() } else { SetupGate() }
        }
        .sheet(isPresented: $setup.showSheet) { SetupSheet() }
        .task { setup.start() }
    }
}
