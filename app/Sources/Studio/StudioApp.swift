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
    @StateObject private var updater = Updater()

    init() { Bundled.sync() }

    var body: some Scene {
        WindowGroup("Dubwright") {
            Root()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(setup)
                .environmentObject(updater)
                .frame(minWidth: 820, minHeight: 600)
                .onAppear { delegate.onQuit = { [store] in store.engines.stopAll() } }
        }
        .defaultSize(width: 980, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await updater.check(manual: true) } }
            }
            CommandGroup(after: .appSettings) {
                Button("Models…") { setup.showSheet = true; setup.check() }
            }
        }
    }
}

/// Until the models are in place the window shows only the download screen.
struct Root: View {
    @EnvironmentObject var setup: Setup
    @EnvironmentObject var updater: Updater
    var body: some View {
        VStack(spacing: 0) {
            UpdateBar()
            Group {
                if setup.ready { MainView() } else { SetupGate() }
            }
        }
        .sheet(isPresented: $setup.showSheet) { SetupSheet() }
        .task { setup.start(); updater.start() }
    }
}

/// a thin bar on top while an update is found, installed or ready
struct UpdateBar: View {
    @EnvironmentObject var updater: Updater
    @EnvironmentObject var store: Store
    var body: some View {
        if let (text, icon) = info {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(.secondary)
                Text(text).lineLimit(2)
                Spacer()
                switch updater.state {
                case .installing: ProgressView().controlSize(.small)
                case .ready:
                    Button("Restart") { updater.restart() }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.busy)
                        .help(store.busy ? "Wait for the take to finish" : "")
                case .failed:
                    Button("Open download page") { updater.openReleasePage() }
                    Button("Hide") { updater.state = .idle }
                default:
                    Button("OK") { updater.state = .idle }
                }
            }
            .font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
    private var info: (String, String)? {
        switch updater.state {
        case .idle: return nil
        case .checking: return ("Checking for updates…", "arrow.triangle.2.circlepath")
        case .installing(let v): return ("Installing Dubwright \(v)…", "arrow.down.circle")
        case .ready(let v): return ("Dubwright \(v) is installed. Restart to use it, your characters and takes stay.", "checkmark.circle")
        case .failed(let s): return (s, "exclamationmark.triangle")
        case .upToDate: return ("Dubwright \(Updater.current) is the latest version.", "checkmark.circle")
        }
    }
}
