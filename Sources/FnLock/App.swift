import AppKit
import AppUpdater
import Foundation
import Observation
import ServiceManagement
import SwiftUI

@MainActor
@Observable
final class UpdateController {
    private let updater = AppUpdater(owner: "vecmezoni", repo: "fnlock")
    private(set) var availableUpdate: Update?
    private(set) var isBusy = false
    @ObservationIgnored private var periodicTask: Task<Void, Never>?

    var menuTitle: String {
        if let update = availableUpdate { return "Update to v\(update.version) & Relaunch…" }
        return isBusy ? "Checking for Updates…" : "Check for Updates…"
    }

    private var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func startBackgroundChecks() {
        guard periodicTask == nil, isBundledApp else { return }
        periodicTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            while let self, !Task.isCancelled {
                _ = try? await self.checkLatest()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    func performMenuAction(beforeRelaunch: @escaping @MainActor () -> Void) {
        guard !isBusy else { return }
        if let update = availableUpdate {
            Task { await install(update, beforeRelaunch: beforeRelaunch) }
        } else {
            Task { await manualCheck(beforeRelaunch: beforeRelaunch) }
        }
    }

    private func checkLatest() async throws -> Update? {
        guard !isBusy else { return availableUpdate }
        isBusy = true
        defer { isBusy = false }
        let latest = try await updater.check()
        if availableUpdate?.version != latest?.version {
            await availableUpdate?.discard()
            availableUpdate = latest
        } else if let latest {
            await latest.discard()
        }
        return availableUpdate
    }

    private func manualCheck(beforeRelaunch: @escaping @MainActor () -> Void) async {
        guard isBundledApp else {
            presentAlert(title: "Updates Unavailable", message: "Automatic updates require the packaged FnLock app.")
            return
        }
        do {
            guard let update = try await checkLatest() else {
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.1"
                presentAlert(title: "You’re Up to Date", message: "FnLock \(version) is the latest version available.")
                return
            }
            if confirmAlert(
                title: "FnLock \(update.version) Is Available",
                message: "Download, install, and relaunch FnLock now?",
                confirmTitle: "Update & Relaunch"
            ) {
                await install(update, beforeRelaunch: beforeRelaunch)
            }
        } catch {
            presentAlert(title: "Update Check Failed", message: error.localizedDescription)
        }
    }

    private func install(_ update: Update, beforeRelaunch: @escaping @MainActor () -> Void) async {
        isBusy = true
        availableUpdate = nil
        do {
            let prepared = try await update.prepareInstallation()
            periodicTask?.cancel()
            beforeRelaunch()
            do {
                try await prepared.installAndRelaunch()
            } catch {
                await prepared.discard()
                presentAlert(title: "Couldn’t Install Update", message: error.localizedDescription)
                NSApp.terminate(nil)
            }
        } catch {
            isBusy = false
            presentAlert(title: "Couldn’t Prepare Update", message: error.localizedDescription)
        }
    }
}

@MainActor
private func presentAlert(title: String, message: String) {
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.addButton(withTitle: "OK")
    alert.runModal()
}

@MainActor
private func confirmAlert(title: String, message: String, confirmTitle: String) -> Bool {
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.addButton(withTitle: confirmTitle)
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = FnLockController()
    let updater = UpdateController()
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        NSApp.setActivationPolicy(.accessory)

        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1
        {
            presentAlert(title: "Another copy of FnLock is already running.", message: "This copy will now quit.")
            NSApp.terminate(nil)
            return
        }

        controller.start()
        updater.startBackgroundChecks()
        installObservers()
        installSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.shutdown()
    }

    func openInputMonitoringSettings() {
        _ = controller.requestInputMonitoring()
        if !controller.hasInputMonitoring,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        {
            NSWorkspace.shared.open(url)
        }
    }

    func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            presentAlert(title: "Couldn’t Change Login Item", message: error.localizedDescription)
        }
    }

    func showAboutPanel() {
        Task { @MainActor in
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.1"
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let credits = NSAttributedString(
                string: "Turns Caps Lock into an Fn Lock toggle.\nMIT License · Copyright © 2026 vecmezoni",
                attributes: [
                    .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph,
                ]
            )
            NSApp.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.orderFrontStandardAboutPanel(options: [
                .applicationName: "FnLock",
                .applicationVersion: version,
                .version: "",
                .credits: credits,
            ])
            for window in NSApp.windows where window.isVisible && window.canBecomeKey {
                window.orderFrontRegardless()
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func installObservers() {
        let onSync: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.controller.syncFromSystem() }
        }
        let onWake: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.controller.handleSystemWake() }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: FnLockController.fnStateDidChangeNotification, object: nil, queue: .main, using: onSync
        )
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: onWake)
        }
    }

    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.controller.shutdown()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }
}

@main
struct FnLockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        let controller = appDelegate.controller
        let updater = appDelegate.updater

        MenuBarExtra {
            Text(controller.isFnLocked ? "Fn Lock: On (F1–F12 Keys)" : "Fn Lock: Off (Media Keys)")

            if !controller.hasInputMonitoring {
                Divider()
                Text("Input Monitoring permission is required to use Caps Lock.")
                Button("Grant Input Monitoring…") { appDelegate.openInputMonitoringSettings() }
            }

            Divider()

            Toggle(
                "Use F1–F12 as Standard Function Keys",
                isOn: Binding(get: { controller.isFnLocked }, set: { controller.setFnLocked($0) })
            )

            Toggle(
                "Open at Login",
                isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { _ in appDelegate.toggleLaunchAtLogin() }
                )
            )

            Divider()

            Button(updater.menuTitle) {
                updater.performMenuAction { controller.shutdown() }
            }
            .disabled(updater.isBusy)

            Button("About FnLock") { appDelegate.showAboutPanel() }
            Button("Quit FnLock") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(nsImage: MenuBarIcon.image(isOn: controller.isFnLocked))
        }
    }
}
