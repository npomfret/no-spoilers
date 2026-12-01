import Foundation
import WidgetKit

@MainActor
public class ScheduleStore: ObservableObject {
    @Published public var weekends: [RaceWeekend] = []
    @Published public private(set) var isRefreshing = false
    /// Published separately so alerts and Live Activities observe confirmation without a feed change.
    @Published public private(set) var confirmedEndDates: [String: Date] = [:]

    private let appGroupID: String?
    private let cache = ScheduleCache()
    private let confirmer: SessionEndConfirmer
    /// The refresh currently running, if any. Callers that arrive while one is in flight join it
    /// rather than starting a second fetch — three of them overlap on launch (`init`, the view's
    /// `.task`, and `scenePhase == .active`), and without this the first one to finish would clear
    /// `isRefreshing` while the others were still running, dropping the skeleton before there was
    /// anything to show.
    private var inFlightRefresh: Task<Void, Never>?

    public init(appGroupID: String? = nil) {
        self.appGroupID = appGroupID
        self.confirmer = SessionEndConfirmer(appGroupID: appGroupID, lookup: OpenF1Client())
        self.confirmedEndDates = confirmer.confirmedEndDates
        // Eagerly load from cache so UI has data before refresh() completes.
        //
        // Logged rather than `try?`-discarded, for the same reason as the save in `refresh()`:
        // this is the first state change of every launch, and "opened with an empty screen" and
        // "the App Group cache is unreadable" look identical from outside. A missing file is the
        // ordinary first-launch case and is not a failure; anything else is.
        do {
            let cached = try cache.load(for: appGroupID)
            self.weekends = cached
            AppLog.cache.notice("cache restored at launch", ["weekends": cached.count])
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            AppLog.cache.notice("no cache at launch")
        } catch {
            AppLog.cache.error("cache load failed at launch", ["error": LogValue.error(error)])
        }
        // A confirmed end changes no weekends. Publish it separately for the app's alert/activity
        // observers and ask WidgetKit to replace its cached estimated boundary.
        confirmer.onChange = { [weak self] in
            guard let self else { return }
            self.confirmedEndDates = self.confirmer.confirmedEndDates
            WidgetCenter.shared.reloadAllTimelines()
            AppLog.store.notice("widget reload requested", ["reason": "end confirmed"])
        }
        // No `confirmer.update` here: the refresh below calls it whether it succeeds or fails
        // (only a cancelled refresh skips it), and one here only started a pass that the refresh
        // then cancelled on every launch.
        // Kick off a fetch immediately so the menu bar label is populated on
        // launch without waiting for the popover to be opened.
        Task { await refresh(.launch) }
    }

    private func sortedSessionPairs() -> [(session: Session, weekend: RaceWeekend)] {
        weekends.sorted { $0.round < $1.round }
                .flatMap { w in w.allSessions.map { (session: $0, weekend: w) } }
                .sorted { $0.session.startsAt < $1.session.startsAt }
    }

    /// The relevant scheduled or finish-unconfirmed session, otherwise the next upcoming one.
    public func liveOrNextSessionPair() -> (session: Session, weekend: RaceWeekend)? {
        guard let featured = FeaturedSessionPlanner.plan(
            at: Date(), weekends: weekends, confirmedEndDates: confirmedEndDates, lookAhead: .infinity
        ) else { return nil }
        guard let pair = sortedSessionPairs().first(where: { $0.session.id == featured.session.id }) else {
            preconditionFailure("The featured session must belong to the current schedule")
        }
        return pair
    }

    public func menuBarLabel(showSession: Bool, showCountdown: Bool) -> String {
        guard showSession || showCountdown else { return "" }
        guard let pair = liveOrNextSessionPair() else { return "" }
        let now = Date()
        let isLive = pair.session.startsAt <= now
        var label = ""
        if showSession { label = pair.session.kind.shortName }
        if showCountdown {
            if isLive {
                let status = SessionResolver.status(for: pair.session, at: now, nextSession: nil,
                                                    confirmedEndAt: confirmedEndDates[pair.session.id])
                if status == .unconfirmed {
                    label = label.isEmpty ? Strings.MenuBar.finishUnconfirmed
                        : Strings.MenuBar.sessionWithCountdown(label, Strings.MenuBar.finishUnconfirmed)
                } else {
                    label = label.isEmpty ? Strings.MenuBar.live : Strings.MenuBar.liveWithSession(label)
                }
            } else {
                // The menu bar has one line and shares it with the app icon, so this stops at
                // hours where the popover behind it goes down to seconds.
                let remaining = DurationBreakdown(until: pair.session.startsAt, from: now)
                let timeStr = remaining.days >= 1 ? Strings.MenuBar.countdownDays(remaining.days)
                            : remaining.hours > 0 ? Strings.MenuBar.countdownHoursMinutes(remaining.hours, remaining.minutes)
                                                  : Strings.MenuBar.countdownMinutes(remaining.minutes)
                label = label.isEmpty ? timeStr : Strings.MenuBar.sessionWithCountdown(label, timeStr)
            }
        }
        return label
    }

    /// Refreshes and then waits for the finish-confirmation pass the refresh started.
    ///
    /// For iOS background refresh, which is suspended as soon as its handler returns: `refresh()`
    /// alone would return with the OpenF1 lookup still in flight.
    ///
    /// Cancelling the caller cancels the refresh and the pass, which iOS does when the background
    /// task's time runs out. Waiting on a `Task`'s value does not pass cancellation on by itself.
    public func refreshAndConfirmFinishes() async {
        let refreshing = refreshTask(.background)
        await withTaskCancellationHandler { await refreshing.value } onCancel: { refreshing.cancel() }
        guard !Task.isCancelled else { return }
        await confirmer.awaitCurrentPass()
    }

    /// When background refresh should next run to confirm a finish, or `nil` when the schedule
    /// has nothing left to confirm.
    public func nextBackgroundFinishCheck(at now: Date) -> Date? {
        confirmer.nextBackgroundCheck(in: weekends, at: now)
    }

    /// Fetch → save to cache → update published state.
    /// On failure: use cache (even stale). On cache miss: blank state.
    ///
    /// Concurrent callers join the fetch already in flight instead of starting another.
    public func refresh(_ trigger: RefreshTrigger) async {
        await refreshTask(trigger).value
    }

    /// The refresh in flight, or a new one. It clears itself when done: no other refresh can
    /// start while it is in flight, so it is still the one recorded.
    private func refreshTask(_ trigger: RefreshTrigger) -> Task<Void, Never> {
        // Which of the seven moments asked, and whether it started a fetch or joined one: the
        // two things "the app did not update" needs answering first.
        AppLog.store.notice("refresh requested", ["trigger": trigger, "joined": inFlightRefresh != nil])
        if let existing = inFlightRefresh { return existing }
        let task = Task {
            await performRefresh()
            inFlightRefresh = nil
        }
        inFlightRefresh = task
        return task
    }

    private func performRefresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let weekends = try await ScheduleFetcher().fetch()
            AppLog.schedule.notice("fetched", ["weekends": weekends.count])
            // Was `try? cache.save(...)`, which discarded the error. The widget reads this
            // container and nothing else, so a failing write is the exact shape of "the app
            // looks fine and the widget is a week out of date" — and it was unobservable.
            // Behaviour is unchanged: the refresh still continues.
            do {
                try cache.save(weekends, for: appGroupID)
                AppLog.cache.notice("cache written", ["weekends": weekends.count])
            } catch {
                AppLog.cache.error("cache save failed", ["error": LogValue.error(error)])
            }
            // Compare the weekends themselves, not just their round numbers. A session moved by an
            // hour, a weekend rescheduled, or a race cancelled in place all leave the round list
            // identical, and the widget would never be told.
            let changed = weekends != self.weekends
            self.weekends = weekends
            // `changed` is the whole reason the widget ever hears about a rescheduled session,
            // so a trace has to say which way it went. "The widget did not update" and "the
            // schedule did not change" are the same picture and different bugs.
            AppLog.store.notice("refresh complete", ["weekends": weekends.count,
                                                     "changed": changed])
            if changed {
                WidgetCenter.shared.reloadAllTimelines()
                AppLog.store.notice("widget reload requested", ["reason": "schedule changed"])
            }
        } catch where error.isCancellation {
            // Background refresh ran out of time. Nothing changed, and a pass started now would
            // only be suspended with the app.
            AppLog.store.notice("refresh cancelled", ["weekends": self.weekends.count])
            return
        } catch {
            guard self.weekends.isEmpty else {
                // Keep what is already published — the cache restored at launch, or a fetch.
                AppLog.store.error("refresh failed, keeping published state",
                                   ["error": LogValue.error(error), "weekends": self.weekends.count])
                confirmer.update(weekends: self.weekends)
                return
            }
            // Was `try? cache.load(...)`, which made "no cache" and "cache unreadable" the same
            // silent empty screen.
            do {
                let cached = try cache.load(for: appGroupID)
                self.weekends = cached
                AppLog.store.error("refresh failed, serving cache",
                                   ["error": LogValue.error(error), "weekends": cached.count])
            } catch let cacheError as CocoaError where cacheError.code == .fileReadNoSuchFile {
                // A first launch offline: nothing has ever been cached. The refresh failure is
                // the error; the missing file is the ordinary state `init` also logs as such.
                AppLog.store.error("refresh failed, keeping published state",
                                   ["error": LogValue.error(error), "weekends": 0, "cache": "none"])
            } catch let cacheError {
                AppLog.store.error("refresh failed, cache unreadable",
                                   ["error": LogValue.error(error), "cacheError": LogValue.error(cacheError)])
            }
        }
        confirmer.update(weekends: self.weekends)
    }
}
