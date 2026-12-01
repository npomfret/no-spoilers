import BackgroundTasks
import SwiftUI
import WidgetKit
import NoSpoilersCore

@main
struct NoSpoilersApp: App {
    @Environment(\.timeZone) private var timeZone
    @Environment(\.scenePhase) private var scenePhase
    private let decorationConfiguration = DecemberDecoration.Configuration()
    /// Constructed in `init` rather than as a `@StateObject` because background refresh needs it
    /// too, and runs with no view installed to own one. The app value is created once per
    /// process, so this is the process's one store; views observe it through the environment.
    private let store: ScheduleStore
    private let finishChecks: BackgroundFinishCheck
    /// Owned here rather than by `ContentView` so it survives the view being rebuilt, and so
    /// nothing about notifications is reachable from the widget extension, which cannot schedule
    /// them and must not try. Constructed in `init`, not as a `@StateObject`: it is the
    /// notification centre's delegate, and iOS delivers the tap that cold-launches the app only
    /// to a delegate set before launch finishes — a `@StateObject` is built when the scene first
    /// evaluates its body, which can be later.
    private let alerts: SessionAlertScheduler
    /// Owned here for the same reason, and used from the same three foreground moments. A Live
    /// Activity can only be started while the app is in the foreground, so there is nowhere else
    /// it could live.
    @StateObject private var activities = SessionActivityController()

    init() {
        // First, before anything that could fail. Reads how the last launch ended — a launch that
        // never reached the screen leaves its mark here — and records that this one has started.
        // See `LaunchDiagnostics`.
        LaunchDiagnostics.shared.beginLaunch()
        AppLog.launched(process: "ios")
        let store = ScheduleStore(appGroupID: NoSpoilersConfig.appGroupID)
        self.store = store
        alerts = SessionAlertScheduler()
        finishChecks = BackgroundFinishCheck(store: store, scheduler: .shared)
        // WidgetKit keeps showing the previous build's archived timeline after an update until
        // something asks for a reload, and `ScheduleStore` only asks when the schedule changes.
        // So the first launch on a new build asks once, here, before any view exists. Placement
        // does not matter: `reloadAllTimelines` on a device with no widget is a no-op. See
        // `InstalledBuild`.
        if InstalledBuild.changed(to: AppVersion.build) {
            WidgetCenter.shared.reloadAllTimelines()
            AppLog.widget.notice("reload requested for new build", ["build": AppVersion.build])
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(clock: { Date() }, timeZone: timeZone, decorationConfiguration: decorationConfiguration)
                .environmentObject(store)
                .environmentObject(alerts)
                .environmentObject(activities)
        }
        // Leaving the foreground is the last moment the app can ask to be woken, and the moment
        // its own confirmation stops running.
        .onChange(of: scenePhase) { _, phase in
            AppLog.lifecycle.notice("scene phase", ["phase": phase.logName])
            if phase == .background { finishChecks.schedule() }
        }
        .backgroundTask(.appRefresh(BackgroundFinishCheck.identifier)) {
            await finishChecks.run()
        }
    }
}

private extension ScenePhase {
    /// SwiftUI's own case names, for the `lifecycle` channel.
    var logName: String {
        switch self {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }
}
