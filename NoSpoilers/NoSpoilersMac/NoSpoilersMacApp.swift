import SwiftUI
import Combine
import AppKit
import NoSpoilersCore

// MARK: - Menu bar label view
//
// Rendered inside a real NSHostingView attached to NSStatusItem.button — full SwiftUI pipeline,
// same rendering context as the popover. FlagImage loads and renders correctly here.

private struct MenuBarLabelView: View {
    @ObservedObject var store: ScheduleStore
    var onSizeChange: ((CGSize) -> Void)?

    @AppStorage("menuBar.showFlag")      private var showFlag:      Bool = false
    @AppStorage("menuBar.showSession")   private var showSession:   Bool = false
    @AppStorage("menuBar.showCountdown") private var showCountdown: Bool = true
    @State private var tick = Date()
    private let tickTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = tick
        let pair = store.liveOrNextSessionPair()
        let flagCode = pair?.weekend.countryCode ?? nil
        let showFlagItem = showFlag && flagCode != nil
        let label = store.menuBarLabel(showSession: showSession, showCountdown: showCountdown)
        HStack(spacing: Theme.Space.xs) {
            // The status item's only always-present element: the countdown
            // label is optional and the flag is off by default, so this is what
            // stops the menu bar item collapsing to nothing.
            Image(Theme.Icon.appIcon, bundle: noSpoilersCoreBundle)
                .resizable()
                .frame(width: 16, height: 16)
            if showFlagItem {
                FlagImage(countryCode: flagCode, height: 14)
            }
            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .fixedSize()
        .background(GeometryReader { g in
            Color.clear
                .onAppear { onSizeChange?(g.size) }
                .onChange(of: g.size) { _, newSize in onSizeChange?(newSize) }
        })
        .onReceive(tickTimer) { t in tick = t }
    }

}

// MARK: - App delegate

private final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    // No app group: the macOS target has no widget to share with and no
    // application-groups entitlement, so the sandbox refused every read and
    // write of the group container (Code=257/513 in the cache log) from March
    // to 2026-10-13. Without one, the cache lives in the app's own Caches.
    private let store = ScheduleStore()
    private let alerts = SessionAlertScheduler()
    private let decorationConfiguration = DecemberDecoration.Configuration()
    private var labelHostingView: NSHostingView<MenuBarLabelView>!
    private var cancellables = Set<AnyCancellable>()
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?

    private func makePopoverContentController() -> NSHostingController<MenuBarPopoverRootView> {
        let popoverView = MenuBarPopoverRootView(
            store: store,
            alerts: alerts,
            clock: { Date() },
            timeZone: .current,
            decorationConfiguration: decorationConfiguration,
            dismissPopover: { [weak self] in
                self?.popover.performClose(nil)
            }
        )
        return NSHostingController(rootView: popoverView)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Accessory policy: pure menu bar app — no Dock icon, no "quit on last window close".
        NSApp.setActivationPolicy(.accessory)
    }


    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    /// The other end of `launched`: a trace with no `terminating` before a gap says the app was
    /// killed or crashed rather than quit.
    func applicationWillTerminate(_ notification: Notification) {
        AppLog.lifecycle.notice("terminating")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Create NSStatusItem with variable width
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Stable autosave identity prevents Control Center → Menu Bar from keying the
        // entry by responsible-parent process (e.g. Terminal when launched via `open`).
        statusItem.autosaveName = "NoSpoilersMenuBarItem"

        // Create label view — FlagImage renders live here (real NSHostingView context)
        let labelView = MenuBarLabelView(store: store) { [weak self] size in
            guard let self else { return }
            // Defer frame update to avoid layoutSubtreeIfNeeded recursion —
            // GeometryReader fires during layout; resizing the NSHostingView here
            // causes a recursive layout cycle.
            DispatchQueue.main.async {
                let padded = CGSize(width: size.width + 8, height: 22)
                self.labelHostingView.frame = NSRect(origin: .zero, size: padded)
                self.statusItem.button?.frame = NSRect(origin: .zero, size: padded)
                self.statusItem.length = padded.width
            }
        }
        labelHostingView = NSHostingView(rootView: labelView)
        let initialSize = labelHostingView.fittingSize
        let paddedInitial = CGSize(width: initialSize.width + 8, height: 22)
        labelHostingView.frame = NSRect(origin: .zero, size: paddedInitial)

        if let button = statusItem.button {
            button.addSubview(labelHostingView)
            button.frame = labelHostingView.frame
            button.target = self
            button.action = #selector(togglePopover)
        }
        statusItem.length = paddedInitial.width

        // Create popover
        popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.delegate = self

        // No initial refresh here: constructing `ScheduleStore` already started one.

        // Sleep and wake frame everything else in a trace: a Mac asleep through a race weekend
        // confirms nothing until it wakes, and the hourly refresh below fires late, once.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification)
            .sink { _ in AppLog.lifecycle.notice("system sleeping") }
            .store(in: &cancellables)
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .sink { _ in AppLog.lifecycle.notice("system woke") }
            .store(in: &cancellables)

        // Periodic refresh every hour
        Timer.publish(every: 3600, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in Task { await self?.store.refresh(.timer) } }
            .store(in: &cancellables)

        // ── Alerts ───────────────────────────────────────────────────────────
        //
        // Driven off the schedule rather than off the lifecycle, because the schedule arriving is
        // what the pending alerts are made of: the cache load in `ScheduleStore.init` publishes
        // before this runs, and every refresh after it publishes again. One subscription therefore
        // covers the cold launch, the hourly timer and the fetch a popover triggers — the three
        // moments iOS covers with `.task`, `scenePhase` and an `onChange`.
        //
        // Nothing here asks for permission. That is spent from the settings pane, once, when
        // somebody has read what the alerts say — see `SessionAlertSettingsRows.askIfWanted`.
        store.$weekends
            // Only when it actually changed. `ScheduleStore` assigns `weekends` on every
            // refresh whether or not the feed moved, and `@Published` fires on assignment
            // rather than on change — so without this the hourly refresh rebuilds all 64
            // pending notifications for nothing.
            .removeDuplicates()
            .sink { [weak self] weekends in
                guard let self else { return }
                Task { await self.alerts.reschedule(weekends: weekends,
                                                    confirmedEndDates: self.store.confirmedEndDates) }
            }
            .store(in: &cancellables)

        store.$confirmedEndDates
            .removeDuplicates()
            .sink { [weak self] confirmed in
                guard let self else { return }
                Task { await self.alerts.reschedule(weekends: self.store.weekends,
                                                   confirmedEndDates: confirmed) }
            }
            .store(in: &cancellables)

        // Granting permission is not a schedule change, so nothing above would notice it. Without
        // this the first alerts would wait for the next hourly refresh — on iOS the same gap meant
        // a granted permission bought nothing until the app was next reopened.
        alerts.$authorization
            // **`removeDuplicates` is load-bearing here, not a tidy-up.** `reschedule` starts by
            // calling `refreshAuthorization`, which assigns `authorization` — and `@Published`
            // fires on assignment even when the value is identical. Without it the sink feeds
            // itself: reschedule → assign → sink → reschedule, hundreds of times a second, which
            // is what the first signed build did until somebody read the log. The iOS side never
            // had this because SwiftUI's `onChange` is change-based.
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.alerts.reschedule(weekends: self.store.weekends,
                                                    confirmedEndDates: self.store.confirmedEndDates) }
            }
            .store(in: &cancellables)
    }

    @objc func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            popover.contentViewController = makePopoverContentController()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            AppLog.lifecycle.notice("popover shown")
            startDismissMonitoring()
            // Refresh data when popover opens
            Task {
                await store.refresh(.popover)
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        AppLog.lifecycle.notice("popover closed")
        stopDismissMonitoring()
        // The next opening already constructs a fresh root. Releasing this one also releases
        // its animation timeline while the popover is hidden.
        popover.contentViewController = nil
    }

    private func closePopover() {
        guard popover.isShown else { return }
        popover.close()
    }

    private func startDismissMonitoring() {
        stopDismissMonitoring()

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.dismissIfNeeded(for: event)
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.dismissIfNeeded(for: event)
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.closePopover()
        }
    }

    private func stopDismissMonitoring() {
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let resignActiveObserver {
            NotificationCenter.default.removeObserver(resignActiveObserver)
            self.resignActiveObserver = nil
        }
    }

    private func dismissIfNeeded(for event: NSEvent) {
        guard popover.isShown else { return }

        let screenPoint = screenPoint(for: event)
        if isInsidePopover(screenPoint) || isInsideStatusItemButton(screenPoint) {
            return
        }

        closePopover()
    }

    private func screenPoint(for event: NSEvent) -> NSPoint {
        if let window = event.window {
            return window.convertPoint(toScreen: event.locationInWindow)
        }
        return NSEvent.mouseLocation
    }

    private func isInsidePopover(_ screenPoint: NSPoint) -> Bool {
        guard let popoverWindow = popover.contentViewController?.view.window else { return false }
        return popoverWindow.frame.contains(screenPoint)
    }

    private func isInsideStatusItemButton(_ screenPoint: NSPoint) -> Bool {
        guard
            let button = statusItem.button,
            let buttonWindow = button.window
        else { return false }

        let pointInWindow = buttonWindow.convertPoint(fromScreen: screenPoint)
        let pointInButton = button.convert(pointInWindow, from: nil)
        return button.bounds.contains(pointInButton)
    }
}

// MARK: - App

@main
struct NoSpoilersMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() { AppLog.launched(process: "mac") }

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) { }
        }
    }
}
