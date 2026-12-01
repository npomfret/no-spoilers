import BackgroundTasks
import Foundation
import NoSpoilersCore

/// Confirms session finishes while the app is not open, through iOS background app refresh.
///
/// Without it, a finish was confirmed only while the app was in the foreground. A phone that was
/// not opened between a session ending and its weekend being archived never confirmed it, and
/// the widget — which reads confirmed finishes and cannot look them up itself — never left
/// "Finish not confirmed". Qatar 2026's race on 2026-11-30 is the case that showed it.
///
/// iOS decides when, and whether, a request runs: `earliestBeginDate` is a floor, not a time.
/// So this narrows the gap rather than closing it; every foreground refresh still confirms.
@MainActor
final class BackgroundFinishCheck {
    /// Also listed under `BGTaskSchedulerPermittedIdentifiers` in the app's `Info.plist`.
    nonisolated static let identifier = "pomocorp.NoSpoilers.finish-check"

    private let store: ScheduleStore
    private let scheduler: BGTaskScheduler

    init(store: ScheduleStore, scheduler: BGTaskScheduler) {
        self.store = store
        self.scheduler = scheduler
    }

    /// One background run: refresh the schedule, wait for the confirmation pass it starts, and
    /// ask for the next run. iOS cancels the task when its time runs out, which ends the pass.
    func run() async {
        AppLog.background.notice("finish check woken", ["confirmedEnds": store.confirmedEndDates.count])
        await store.refreshAndConfirmFinishes()
        AppLog.background.notice("finish check complete", [
            "confirmedEnds": store.confirmedEndDates.count,
            "cancelled": Task.isCancelled,
        ])
        schedule()
    }

    /// Asks for the next run, or withdraws the request when nothing is left to confirm.
    /// Submitting replaces any earlier request with the same identifier.
    func schedule() {
        guard let earliest = store.nextBackgroundFinishCheck(at: Date()) else {
            scheduler.cancel(taskRequestWithIdentifier: Self.identifier)
            AppLog.background.notice("finish check not needed")
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
        request.earliestBeginDate = earliest
        do {
            try scheduler.submit(request)
            AppLog.background.notice("finish check requested", ["earliest": earliest])
        } catch {
            // The simulator refuses every request, and so does a device with Background App
            // Refresh turned off for the app. Either way finishes are confirmed only in the
            // foreground, which is what this line records.
            AppLog.background.error("finish check request refused", ["error": LogValue.error(error)])
        }
    }
}
