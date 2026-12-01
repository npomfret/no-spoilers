import Combine
import Foundation
import UserNotifications

/// Where the alert preferences live, and the only place their keys and defaults are spelled.
///
/// Two readers — the settings screen through `@AppStorage`, and the scheduler through
/// `current()` — so a key written in two places would be a preference the user can set and the
/// scheduler cannot see. They are named once here and both sides take them from here.
///
/// **In Core since 2026-08-23, when the Mac app got alerts too.** It was in the iOS target while
/// iOS was the only caller; a second copy beside it would have been two spellings of every key,
/// and the first one to drift would be a preference one platform writes and the other cannot see.
/// `UserDefaults.standard` still means each app's own — the two do not share a domain, and
/// nothing here pretends they do.
public enum SessionAlertDefaults {
    public static let remindBeforeStartKey   = "alerts.remindBeforeStart"
    public static let startLeadMinutesKey    = "alerts.startLeadMinutes"
    public static let announceSafeToWatchKey = "alerts.announceSafeToWatch"
    public static let groupsKey              = "alerts.groups"
    /// Not a preference: the confirmed finishes already announced or absorbed, by `Session.id`.
    static let announcedEndDatesKey          = "alerts.announcedSessionEndDates"

    public static let remindBeforeStart   = true
    public static let startLeadMinutes    = 30
    public static let announceSafeToWatch = true

    /// Practice is out of the box, everything else is in.
    ///
    /// Three hours of practice a weekend, and someone who only watches the race would be woken
    /// six times for sessions they will never open. The people who do want practice are the ones
    /// most likely to go and find the setting.
    ///
    /// **This expands to exactly the four kinds the per-kind default used to name**, which is
    /// pinned by `SessionAlertGroupTests` — the grouping changed how the preference is expressed
    /// and was not meant to change what anybody is told about.
    public static let groups: Set<SessionAlertGroup> = [.qualifying, .races]

    /// The offered warning times, in minutes.
    public static let leadChoices = [5, 15, 30, 60, 120]

    public static func encode(_ groups: Set<SessionAlertGroup>) -> String {
        groups.map(\.rawValue).sorted().joined(separator: ",")
    }

    public static func decode(_ raw: String) -> Set<SessionAlertGroup> {
        let parts = raw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        let groups = parts.compactMap(SessionAlertGroup.init(rawValue:))
        // Dropped rather than trapped: an unreadable entry here can only come from a rawValue
        // this app used to write and no longer knows, which is a rename in our own code and not
        // something to crash a user's launch over. Logged, because silently narrowing what
        // someone asked to be told about is the kind of thing nobody reports.
        //
        // The old `alerts.kinds` key reads as exactly that and is not migrated. The alerts
        // shipped to four internal testers the day before this changed, so there is no
        // preference out there worth carrying — and a migration path nobody exercises is a
        // liability that outlives the thing it was written for.
        if groups.count != parts.count {
            AppLog.alerts.error("dropped unknown alert groups from preferences",
                                ["stored": parts.count, "understood": groups.count])
        }
        return Set(groups)
    }

    /// What the user has currently asked for.
    ///
    /// The `??`s are reading an unset preference on a first launch, which is an expected state
    /// with a real answer, not the absent data the fail-fast rule is about.
    public static func current(_ defaults: UserDefaults = .standard) -> SessionAlertPreferences {
        let wantsStart = defaults.object(forKey: remindBeforeStartKey) as? Bool ?? remindBeforeStart
        let minutes = defaults.object(forKey: startLeadMinutesKey) as? Int ?? startLeadMinutes
        let stored = defaults.string(forKey: groupsKey)

        // Expanded here and nowhere else. `SessionAlertPlanner` decides per session and knows
        // nothing about groups, which keeps the mapping at the one boundary where a preference
        // becomes a plan.
        return SessionAlertPreferences(
            startLead: wantsStart ? TimeInterval(minutes * 60) : nil,
            announceSafeToWatch: defaults.object(forKey: announceSafeToWatchKey) as? Bool
                ?? announceSafeToWatch,
            kinds: SessionAlertGroup.kinds(in: stored.map(decode) ?? groups)
        )
    }
}

/// Puts the planned alerts in front of the OS, and reports what the OS will allow.
///
/// **Deliberately thin.** Every decision worth arguing about — which alerts, when they fire, how
/// many survive the cap — is in `SessionAlertPlanner`, where it is a pure function of the
/// schedule and is covered by tests. What is left here is the part that cannot be tested without
/// a device: asking permission, and handing an array to `UNUserNotificationCenter`. Keeping that
/// boundary is what stops the untestable half growing logic of its own.
///
/// Local notifications need no entitlement — `NoSpoilersApp.entitlements` carries only the App
/// Group and does not change for this. Only remote push would.
@MainActor
public final class SessionAlertScheduler: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    /// What iOS currently permits. `.notDetermined` until asked.
    @Published public private(set) var authorization: UNAuthorizationStatus = .notDetermined

    /// **iOS keeps 64 pending local notifications per app and silently drops the rest.** A full
    /// season is far more than that, so the planner is given the cap and returns the soonest 64
    /// rather than letting the OS decide which to lose.
    public static let pendingLimit = 64

    private let center = UNUserNotificationCenter.current()
    private var announcedEndDates: [String: Date]
    private var rescheduleTask: Task<Void, Never>?

    public override init() {
        announcedEndDates = UserDefaults.standard.sessionDates(forKey: SessionAlertDefaults.announcedEndDatesKey)
        super.init()
        center.delegate = self
    }

    /// Show the alert even when the app is open.
    ///
    /// Without this iOS drops a foreground notification silently, which is the wrong answer for
    /// both of ours. A start warning is the one moment someone might be looking at this app —
    /// checking the time of the very session it is about to warn them about — and a safe-to-watch
    /// alert that arrives while the app is open is exactly when the user is deciding what to put
    /// on. Neither is worth swallowing; both were, until a simulator push arrived and rendered
    /// nothing at all.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        AppLog.alerts.notice("presented in foreground", ["id": notification.request.identifier,
                                                         "at": notification.date])
        return [.banner, .sound]
    }

    /// Implemented only to record it: a person opening the app from an alert is otherwise
    /// indistinguishable from opening it from the Home Screen. The system's default handling is
    /// unchanged.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        AppLog.alerts.notice("alert opened", ["id": response.notification.request.identifier,
                                              "action": response.actionIdentifier])
    }

    public func refreshAuthorization() async {
        authorization = await center.notificationSettings().authorizationStatus
    }

    /// Asks, once, and only ever from a user turning something on.
    ///
    /// The prompt is one-shot for the lifetime of the install: iOS will not show it twice, and a
    /// no is final until someone goes to Settings. Firing it on launch — before anyone knows what
    /// the app is for — is the reliable way to lose the permission permanently, so nothing here
    /// is called from app startup.
    @discardableResult
    public func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            AppLog.alerts.notice("authorization requested", ["granted": granted])
            await refreshAuthorization()
            return granted
        } catch {
            AppLog.alerts.error("authorization request failed", ["error": LogValue.error(error)])
            await refreshAuthorization()
            return false
        }
    }

    /// Replaces the pending set with what the schedule says it should be now.
    ///
    /// Replaces start reminders and clears any estimated all-clears left by an older build.
    /// Confirmed finishes are delivered immediately and recorded only after the OS accepts them.
    /// Serialised because launch, activation and confirmed-end callbacks can overlap at awaits.
    public func reschedule(weekends: [RaceWeekend], confirmedEndDates: [String: Date]) async {
        let previous = rescheduleTask
        let task = Task {
            await previous?.value
            await performReschedule(weekends: weekends, confirmedEndDates: confirmedEndDates)
        }
        rescheduleTask = task
        await task.value
        if rescheduleTask == task { rescheduleTask = nil }
    }

    private func performReschedule(weekends: [RaceWeekend], confirmedEndDates: [String: Date]) async {
        await logDelivered()
        await refreshAuthorization()
        let now = Date()
        let finishes = SessionAlertPlanner.unannouncedFinishes(
            at: now, weekends: weekends,
            confirmedEndDates: confirmedEndDates, announcedEndDates: announcedEndDates
        )
        guard authorization == .authorized || authorization == .provisional else {
            // Nothing to clear: if we were never allowed to schedule, there is nothing pending.
            // Finishes nobody could be told about are absorbed, so a later grant does not
            // deliver the last 24 hours of them at once.
            recordAnnounced(finishes.map(\.id), confirmedEndDates: confirmedEndDates)
            AppLog.alerts.notice("not scheduling", ["authorization": authorization.rawValue,
                                                    "absorbedFinishes": finishes.count])
            return
        }

        let alerts = SessionAlertPlanner.plan(
            at: now,
            weekends: weekends,
            confirmedEndDates: confirmedEndDates,
            announcedEndDates: announcedEndDates,
            preferences: SessionAlertDefaults.current(),
            limit: Self.pendingLimit
        )

        // Finishes the preferences left out are absorbed for the same reason as above: turning
        // the safe-to-watch alert on later must not replay them.
        let planned = Set(alerts.filter { $0.kind == .safeToWatch }.map(\.session.id))
        let skipped = finishes.map(\.id).filter { !planned.contains($0) }
        recordAnnounced(skipped, confirmedEndDates: confirmedEndDates)
        if !skipped.isEmpty {
            AppLog.alerts.notice("confirmed finishes absorbed", ["sessions": skipped.count])
        }

        center.removeAllPendingNotificationRequests()
        for alert in alerts {
            guard let request = Self.request(for: alert, at: Date()) else { continue }
            do {
                try await center.add(request)
                if alert.kind == .safeToWatch {
                    recordAnnounced([alert.session.id], confirmedEndDates: confirmedEndDates)
                    AppLog.alerts.notice("confirmed finish announced",
                                         ["session": alert.session,
                                          "endedAt": announcedEndDates[alert.session.id]])
                }
            } catch {
                AppLog.alerts.error("could not schedule alert",
                                    ["id": alert.id, "error": LogValue.error(error)])
            }
        }

        AppLog.alerts.notice("rescheduled", [
            "planned": alerts.count,
            "pending": await center.pendingNotificationRequests().count,
        ])
    }

    /// Marks these sessions' current confirmed finishes as dealt with, so no later plan repeats them.
    private func recordAnnounced(_ sessionIDs: [String], confirmedEndDates: [String: Date]) {
        guard !sessionIDs.isEmpty else { return }
        for id in sessionIDs {
            guard let end = confirmedEndDates[id] else {
                preconditionFailure("A finish to record requires a confirmed end")
            }
            announcedEndDates[id] = end
        }
        UserDefaults.standard.setSessionDates(announcedEndDates, forKey: SessionAlertDefaults.announcedEndDatesKey)
    }

    /// Writes down when the alerts that have already arrived actually arrived.
    ///
    /// **The one question this feature could not answer about itself.** Both alerts were observed
    /// on a real device on 2026-08-23, and for the safe-to-watch alert *which path delivered it*
    /// was never established — the Dutch race was over at 16:00 by OpenF1's confirmed end and at
    /// 17:30 by the grace-window estimate, and only the arrival time tells the two apart. Nobody
    /// wrote it down, and there was no way to go back and look.
    ///
    /// The distinction decides whether the confirmer is worth having: an all-clear arriving 90
    /// minutes after the flag is the wrong end of the trade for an audience whose whole reason for
    /// being here is waiting to press play.
    ///
    /// `deliveredNotifications` is the only route to it. Nothing wakes the app when a notification
    /// fires — `willPresent` needs the app already open and `didReceive` needs a tap — but the OS
    /// keeps what it delivered, with the instant it did, until the user clears the Notification
    /// Centre. So this is read on the way past, on every reschedule. Best effort by construction:
    /// an alert someone swiped away is gone, and that is not worth working around.
    private func logDelivered() async {
        let delivered = await center.deliveredNotifications()
        guard !delivered.isEmpty else { return }
        for notification in delivered {
            AppLog.alerts.notice("delivered", [
                "id": notification.request.identifier,
                "at": notification.date,
            ])
        }
    }

    nonisolated static func request(for alert: SessionAlert, at now: Date) -> UNNotificationRequest? {
        let delay = alert.fireAt.timeIntervalSince(now)
        // Planned in the past between planning and here. Not an error worth a line: the plan was
        // made microseconds ago and this can only be a session on the very edge of `now`.
        guard alert.kind == .safeToWatch || delay > 0 else { return nil }

        let content = UNMutableNotificationContent()
        let name = alert.session.kind.displayName
        switch alert.kind {
        case .startingSoon(let lead):
            content.title = Strings.Alerts.startingSoonTitle(alert.session.grandPrixName)
            content.body = Strings.Alerts.startingSoonBody(
                session: name,
                minutes: Int((lead / 60).rounded())
            )
        case .safeToWatch:
            content.title = Strings.Alerts.safeToWatchTitle(alert.session.grandPrixName)
            content.body = Strings.Alerts.safeToWatchBody(session: name)
        }
        content.sound = .default

        // A time interval rather than calendar components, deliberately. These are absolute
        // instants — a session starts when it starts, wherever the phone is — and a calendar
        // trigger built from today's time zone would slide by an hour the moment someone flew
        // somewhere, which for this audience is a race weekend.
        return UNNotificationRequest(
            identifier: alert.id,
            content: content,
            trigger: alert.kind == .safeToWatch ? nil
                : UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        )
    }
}
