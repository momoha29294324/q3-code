import SwiftUI
import AppKit
import Darwin

extension Notification.Name {
  static let toggleSidebar = Notification.Name("q3code.toggleSidebar")
  static let toggleInfo = Notification.Name("q3code.toggleInfo")
  static let toggleBrowser = Notification.Name("q3code.toggleBrowser")
  static let browserFocusTarget = Notification.Name("q3code.browserFocusTarget")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  weak var store: Store?
  func applicationDidFinishLaunching(_ n: Notification) {
    URLCache.shared.memoryCapacity = 0
    URLCache.shared.diskCapacity = 0
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    if let w = NSApp.windows.first {
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      w.styleMask.insert(.fullSizeContentView)
      w.backgroundColor = NSColor(red: 0.04, green: 0.04, blue: 0.04, alpha: 1)
      w.isMovableByWindowBackground = false
    }
  }
  func applicationDidResignActive(_ n: Notification) {
    DispatchQueue.global(qos: .utility).async { malloc_zone_pressure_relief(nil, 0) }
  }
  func applicationWillTerminate(_ n: Notification) {
    MainActor.assumeIsolated {
      store?.handleAppWillTerminate()
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

@main struct Q3CodeApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @State private var store = Store()

  var body: some Scene {
    WindowGroup("Q3 Code") {
      MainView()
        .environment(store)
        .environment(store.monitor)
        .frame(minWidth: 960, minHeight: 620)
        .onAppear { delegate.store = store }
    }
    .windowStyle(.hiddenTitleBar)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("New thread…") { store.openNewThreadModal() }.keyboardShortcut("n", modifiers: .command)
        Button("New thread (No project)") { store.startThreadInProject("") }.keyboardShortcut("n", modifiers: [.command, .option])
        Button("New project folder…") { store.openCreateProjectModal(returnToNewThread: false) }.keyboardShortcut("n", modifiers: [.command, .shift])
        Button("Command Palette…") { store.openCommandPalette() }.keyboardShortcut("k", modifiers: .command)
        Button("Search threads") { store.focusSearchTick += 1 }.keyboardShortcut("f", modifiers: .command)
        Divider()
        Button("Toggle Sidebar") { NotificationCenter.default.post(name: .toggleSidebar, object: nil) }.keyboardShortcut("b", modifiers: .command)
        Button("Toggle Info Card") { NotificationCenter.default.post(name: .toggleInfo, object: nil) }.keyboardShortcut("i", modifiers: .command)
        Button("Toggle Remote Browser") { NotificationCenter.default.post(name: .toggleBrowser, object: nil) }.keyboardShortcut("b", modifiers: [.command, .shift])
        Divider()
        Button("Qwen4") { store.setMode("classic") }.keyboardShortcut("1", modifiers: [.command, .shift])
        Button("Qwen4 abliterated") { store.setMode("abli") }.keyboardShortcut("2", modifiers: [.command, .shift])
      }
    }
  }
}
