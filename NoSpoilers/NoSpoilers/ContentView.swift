import Combine
import SwiftUI
import NoSpoilersCore

struct ContentView: View {
    @EnvironmentObject private var store: ScheduleStore
    @EnvironmentObject private var alerts: SessionAlertScheduler
    @EnvironmentObject private var activities: SessionActivityController
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let clock: () -> Date
    private let timeZone: TimeZone
    private let decorationConfiguration: DecemberDecoration.Configuration
    @State private var now: Date
    @State private var decorationStartedAt: Date
    @State private var timingStartedAt: Date
    @State private var selectedWeekendIndex: Int = 0
    @State private var weekendsLoaded = false
    @State private var refreshTimer: AnyCancellable?
    @State private var showAbout = false
    @State private var showHelp = false
    @State private var showSettings = false
    @State private var widgetInstall: WidgetInstallStatus = .unknown
    /// Whether the user has put the install prompt away. Local to the app, not
    /// the App Group: it is a preference of this screen and no extension has
    /// any business reading it. Keyed like the macOS menu-bar preferences.
    ///
    /// One-way on purpose. Nothing sets it back, because the only thing that
    /// could is another prompt, and a prompt that returns is the behaviour this
    /// replaced. The steps stay reachable from About.
    @AppStorage("widget.installPromptDismissed") private var installPromptDismissed = false

    init(clock: @escaping () -> Date, timeZone: TimeZone, decorationConfiguration: DecemberDecoration.Configuration) {
        self.clock = clock
        self.timeZone = timeZone
        self.decorationConfiguration = decorationConfiguration
        let initialDate = clock()
        _now = State(initialValue: initialDate)
        _decorationStartedAt = State(initialValue: initialDate)
        _timingStartedAt = State(initialValue: initialDate)
    }

    private var isDecemberNight: Bool {
        DecemberDecoration.isActive(at: now, timeZone: timeZone, configuration: decorationConfiguration)
    }
    private var animateDecoration: Bool { !reduceMotion && scenePhase == .active }

    var body: some View {
        VStack(spacing: 0) {
            // The app's chrome row: who you are looking at on the left, what you can do on the
            // right. The wordmark used to live inside the weekend's header card, which made the
            // app's own name a property of the weekend — redrawn on all 23 pages, and absent
            // entirely while the first schedule was still loading. It belongs above the pager.
            HStack(spacing: Theme.Space.xl) {
                NoSpoilersWordmark(size: .large, decemberNight: isDecemberNight)
                Spacer()
                // Swiping is otherwise the only way between 23 weekends, with page dots as the
                // only indication of where you are. If a swipe does not take — the thing this
                // screen was reported for — there is no other route back to the weekend that
                // matters. Only shown when you have actually navigated away from it.
                if let currentIndex = currentWeekendIndex, currentIndex != selectedWeekendIndex {
                    Button {
                        selectedWeekendIndex = currentIndex
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            Image(systemName: Theme.Icon.currentWeekend)
                                .font(.caption2)
                            Text(Strings.Navigation.currentWeekend)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(Theme.Palette.textSecondary(decemberNight: isDecemberNight))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Strings.Navigation.jumpToCurrentWeekend)
                }
                // Settings beside About rather than inside it, as the macOS popover has them.
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: Theme.Icon.settings)
                        .font(.title3)
                        .foregroundStyle(Theme.Palette.textSecondary(decemberNight: isDecemberNight))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Strings.Settings.openLabel)
                Button {
                    showAbout = true
                } label: {
                    Image(systemName: Theme.Icon.about)
                        .font(.title3)
                        .foregroundStyle(Theme.Palette.textSecondary(decemberNight: isDecemberNight))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NoSpoilersCore.Strings.About.acknowledgements)
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.top, Theme.Space.md)
            .padding(.bottom, Theme.Space.xs)

            // Draws nothing unless something on the launch path reported a fault, which is every
            // ordinary run. Above the pager rather than inside it because it is about the app and
            // not about a weekend, and 23 pages would otherwise each need their own copy.
            LaunchProblemBanner()
                .background {
                    if isDecemberNight {
                        RoundedRectangle(cornerRadius: Theme.Radius.medium)
                            .fill(Theme.Palette.surface)
                    }
                }
                .padding(.horizontal, Theme.Space.xxl)
                .padding(.bottom, Theme.Space.md)

            if store.isRefreshing && !weekendsLoaded {
                ScrollView {
                    skeletonView.padding(Theme.Space.xxl)
                }
                .refreshable { await refresh() }
            } else if sortedWeekends.isEmpty {
                ScrollView {
                    unavailableView.padding(Theme.Space.xxl)
                }
                .refreshable { await refresh() }
            } else {
                // No `.refreshable` on these pages, deliberately. Pull-to-refresh installs a
                // gesture on the inner ScrollView that competes with the page view's horizontal
                // pan, so any swipe with a downward component could be claimed by refresh instead
                // of paging — worst at the top of the page, which is where a swipe usually starts.
                // Refresh is automatic: `.task`, `scenePhase == .active`, and `setupRefreshTimer`.
                // The skeleton and unavailable views keep theirs; they are outside the pager.
                //
                // No `.animation(_:value:)` either. Paging runs its own interactive transition;
                // adding a second implicit animation over the whole subtree fights it.
                TabView(selection: $selectedWeekendIndex) {
                    ForEach(sortedWeekends.indices, id: \.self) { index in
                        ScrollView {
                            weekendView(
                                sortedWeekends[index],
                                animateTimings: index == selectedWeekendIndex && scenePhase == .active
                                    && !reduceMotion && !showAbout && !showSettings
                            ).padding(Theme.Space.xxl)
                        }
                        .tag(index)
                    }
                }
                // The pager's own dots are off: they float over the page and the session list
                // scrolled under them. `PageIndicator` gives the dots a row of their own.
                .tabViewStyle(.page(indexDisplayMode: .never))
                if sortedWeekends.count > 1 {
                    PageIndicator(pageCount: sortedWeekends.count, currentPage: $selectedWeekendIndex)
                }
            }
        }
        .padding(.top, isDecemberNight ? Theme.December.topInset(.iosApp) : 0)
        .padding(.bottom, isDecemberNight ? Theme.December.bottomInset(.iosApp) : 0)
        .background(backgroundGradient)
        .overlay {
            if isDecemberNight {
                NoSpoilersDecemberDecoration(canvas: .iosApp, layer: .foreground,
                                             startedAt: decorationStartedAt, animated: animateDecoration, contentMargins: EdgeInsets())
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        // The requested night scene also needs light system status-bar/page-control content.
        .preferredColorScheme(isDecemberNight ? .dark : nil)
        .sheet(isPresented: $showAbout) {
            AboutView(onDone: { showAbout = false }) {
                helpSection
            }
            // Attached inside the About sheet rather than beside it: this is the
            // presenter, and a second `.sheet` on the root would have to wait for
            // About to close before it could open.
            .sheet(isPresented: $showHelp) {
                HelpSheet(onDone: { showHelp = false })
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(onDone: { showSettings = false })
        }
        .onAppear {
            now = clock()
            decorationStartedAt = now
            timingStartedAt = now
            // The launch reached the screen. Until this is written, `LaunchDiagnostics` treats the
            // run as unfinished and the next launch will say so — which is the whole mechanism.
            LaunchDiagnostics.shared.launchShown()
            homeSelectionIfNeeded()
            setupRefreshTimer()
        }
        .task { await refresh() }
        .task { widgetInstall = await WidgetInstallStatus.current() }
        // Rescheduled from whatever the store holds now, and again whenever it changes. The
        // schedule arriving is what the pending alerts are made of, and on a cold launch it
        // arrives after this view does.
        .task { await alerts.reschedule(weekends: store.weekends, confirmedEndDates: store.confirmedEndDates) }
        // The Live Activity follows the alerts exactly: same moments, same inputs. It is a
        // separate call rather than a line inside `reschedule` because the two answer to different
        // parts of the OS and fail independently — notifications can be denied while activities
        // are enabled, and the reverse — so one returning early must not take the other with it.
        .task { await activities.refresh(weekends: store.weekends, confirmedEndDates: store.confirmedEndDates) }
        .onChange(of: store.weekends) { _, weekends in
            Task { await alerts.reschedule(weekends: weekends, confirmedEndDates: store.confirmedEndDates) }
            Task { await activities.refresh(weekends: weekends, confirmedEndDates: store.confirmedEndDates) }
        }
        .onChange(of: store.confirmedEndDates) { _, confirmed in
            Task { await alerts.reschedule(weekends: store.weekends, confirmedEndDates: confirmed) }
            Task { await activities.refresh(weekends: store.weekends, confirmedEndDates: confirmed) }
        }
        // The grant arrives while this view is on screen, underneath the Settings sheet the prompt
        // was asked from. Dismissing a sheet is not a scene change, so without this the answer
        // costs nothing until the app is next backgrounded and reopened: permission granted,
        // switches on, and not one alert pending.
        .onChange(of: alerts.authorization) { _, _ in
            Task { await alerts.reschedule(weekends: store.weekends, confirmedEndDates: store.confirmedEndDates) }
        }
        .onChange(of: store.weekends) { _, _ in
            homeSelectionIfNeeded()
            timingStartedAt = clock()
        }
        .onChange(of: selectedWeekendIndex) { _, _ in timingStartedAt = clock() }
        // `now` is read by every session row on every page, so writing it invalidates the whole
        // TabView — mid-swipe included. Nothing on this screen renders sub-minute granularity
        // (`countdown` and `finishedAgo` both stop at minutes), so poll at 1 Hz but only publish
        // when the minute rolls over: one invalidation a minute instead of sixty, and status
        // transitions still land within a second of the boundary they belong to.
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            let tick = clock()
            if minuteIndex(of: tick) != minuteIndex(of: now) { now = tick }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            now = clock()
            decorationStartedAt = now
            timingStartedAt = now
            Task { await refresh() }
            // Re-asked on every activation because the answer is a snapshot, and the single most
            // likely thing to have happened while we were backgrounded is the user following the
            // instructions on this very card. Coming back to it still telling them to do what they
            // just did would be worse than never showing it.
            Task { widgetInstall = await WidgetInstallStatus.current() }
            // Same reason the install check is re-asked here: the most likely thing to have
            // happened while we were backgrounded is the user changing their mind in Settings,
            // and a safe-to-watch alert placed on a grace-window estimate is corrected by the
            // confirmed end time arriving in the meantime.
            Task { await alerts.reschedule(weekends: store.weekends, confirmedEndDates: store.confirmedEndDates) }
            // The single most important moment for this one. An activity is dead 8 hours after it
            // starts and the app cannot renew it from the background, so coming back to the
            // foreground is the only chance there is to put the next session on the Lock Screen.
            Task { await activities.refresh(weekends: store.weekends, confirmedEndDates: store.confirmedEndDates) }
            setupRefreshTimer()
        }
        .onDisappear {
            refreshTimer?.cancel()
        }
    }

    /// Picks the page to show on first load, and keeps the selection valid afterwards.
    ///
    /// The selection used to be chosen once, latched, and never looked at again: if the schedule
    /// shrank — a shorter season, or a cache that loaded fewer weekends than the network did —
    /// `selectedWeekendIndex` could name a page no `.tag` matched, leaving the pager on nothing.
    private func homeSelectionIfNeeded() {
        guard !sortedWeekends.isEmpty else { return }
        if !weekendsLoaded {
            selectedWeekendIndex = initialWeekendIndex()
            weekendsLoaded = true
            return
        }
        selectedWeekendIndex = min(selectedWeekendIndex, sortedWeekends.count - 1)
    }

    private var backgroundGradient: some View {
        Group {
            if isDecemberNight {
                ZStack {
                    NoSpoilersBackground(decemberNight: true).ignoresSafeArea()
                    NoSpoilersDecemberDecoration(canvas: .iosApp, layer: .background,
                                                 startedAt: decorationStartedAt, animated: animateDecoration, contentMargins: EdgeInsets())
                        .ignoresSafeArea(edges: .bottom)
                }
            } else if isCurrentWeekendFinished {
                Theme.Palette.surfaceFinished
                    .ignoresSafeArea()
            } else {
                NoSpoilersBackground()
                    .ignoresSafeArea()
            }
        }
    }

    private var sortedWeekends: [RaceWeekend] {
        store.weekends.sorted { $0.round < $1.round }
    }

    /// The page the app would open on right now — live weekend, else one that finished in the last
    /// day, else the next one up. Nil when there is nothing to show.
    private var currentWeekendIndex: Int? {
        sortedWeekends.isEmpty ? nil : initialWeekendIndex()
    }

    /// Wall-clock minute a date falls in. Used to decide whether republishing `now` could change
    /// anything on screen.
    private func minuteIndex(of date: Date) -> Int {
        Int(date.timeIntervalSinceReferenceDate / 60)
    }

    private var isCurrentWeekendFinished: Bool {
        guard !sortedWeekends.isEmpty && selectedWeekendIndex < sortedWeekends.count else {
            return false
        }
        let weekend = sortedWeekends[selectedWeekendIndex]
        return RaceWeekendResolver.firstNonFinishedSession(in: weekend, at: now, confirmedEndDates: store.confirmedEndDates) == nil
    }

    private func weekendView(_ weekend: RaceWeekend, animateTimings: Bool) -> some View {
        let sessions = weekend.allSessions
        let nextWeekend = RaceWeekendResolver.nextWeekend(after: weekend, in: store.weekends)
        // Resolved once and handed down. The header used to resolve it again for itself, and did
        // so without the confirmed end dates, so during an overrun the header could call the
        // weekend complete while the body below it still showed a live session.
        let nextSession = RaceWeekendResolver.firstNonFinishedSession(
            in: weekend,
            at: now,
            confirmedEndDates: store.confirmedEndDates
        )

        return VStack(spacing: Theme.Space.xxl) {
            // First, because a user without the widget has not finished setting the app up and
            // that is the most useful thing on the screen for them. It scrolls away like any other
            // card, and it is gone for good the moment they act — or the moment they say no.
            if widgetInstall.shouldPromptToInstall && !installPromptDismissed {
                WidgetInstallCard(onDismiss: { installPromptDismissed = true })
            }
            headerCard(weekend: weekend, sessions: sessions, nextSession: nextSession)
            sessionCard(sessions: sessions, animateTimings: animateTimings)
            if nextSession != nil, let nextWeekend {
                nextWeekendCard(nextWeekend)
            }
        }
    }

    /// Everything the app can do, handed to `AboutView`'s slot.
    ///
    /// A row that opens the help rather than the help itself: About is a
    /// fixed-height sheet with three sections already in it, and inlining six
    /// capabilities would push the Done button off an iPhone SE.
    ///
    /// **Was "How to add the widget" until 2026-08-26.** The widget was the only
    /// thing the app explained, and by then it was one of six.
    private var helpSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoSpoilersSectionLabel(Strings.Help.sectionLabel)
            Button {
                showHelp = true
            } label: {
                NoSpoilersDetailRow(Strings.Help.rowTitle) {
                    Image(systemName: Theme.Icon.disclosure)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.Palette.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func headerCard(weekend: RaceWeekend, sessions: [Session], nextSession: Session?) -> some View {
        let statusLine = nextSession.map { nextSessionStatus(for: $0, in: sessions) } ?? Strings.Sessions.weekendCompleteStatus()
        let isFinished = nextSession == nil

        return NoSpoilersCard(canvas: .iosApp, decemberNight: isDecemberNight) {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                // Centred rather than pushed to one edge: the wordmark that used to balance it
                // on the left is now in the chrome row, and the weekend's name below is centred.
                FlagImage(countryCode: weekend.countryCode, height: Theme.Header.flagHeight(.iosApp))
                    .frame(maxWidth: .infinity)

                Text(weekend.grandPrixName)
                    .font(Theme.Typography.weekendTitle(.iosApp))
                    .foregroundStyle(Theme.Palette.textPrimary(decemberNight: isDecemberNight))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                NoSpoilersWeekendMeta(
                    canvas: .iosApp,
                    round: weekend.round,
                    isFinished: isFinished,
                    location: weekend.location,
                    dateRange: weekendDateRange(of: sessions),
                    decemberNight: isDecemberNight
                )

                Text(statusLine)
                    .font(.subheadline)
                    .foregroundStyle(Theme.Palette.textSecondary(decemberNight: isDecemberNight))
            }
        }
    }

    /// The span a weekend covers, or nil when it has no sessions to span.
    private func weekendDateRange(of sessions: [Session]) -> String? {
        guard let first = sessions.first, let last = sessions.last else { return nil }
        return NoSpoilersCore.Strings.Schedule.dateRange(from: first.startsAt, to: last.startsAt)
    }

    private func sessionCard(sessions: [Session], animateTimings: Bool) -> some View {
        NoSpoilersCard(canvas: .iosApp, decemberNight: isDecemberNight) {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                Text(Strings.Sessions.header)
                    .font(.headline)
                    .foregroundStyle(Theme.Palette.textPrimary(decemberNight: isDecemberNight))

                // Keep half-second animation ticks inside this list, away from
                // the pager's minute-gated state and interactive swipe updates.
                TimelineView(.animation(minimumInterval: Theme.Motion.departureBoardCycle.rowInterval, paused: !animateTimings)) { _ in
                    let timingNow = clock()
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                            let nextSession = index + 1 < sessions.count ? sessions[index + 1] : nil
                            let status = SessionResolver.status(
                                for: session,
                                at: timingNow,
                                nextSession: nextSession,
                                confirmedEndAt: store.confirmedEndDates[session.id]
                            )

                            NoSpoilersSessionRow(
                                canvas: .iosApp,
                                status: status,
                                name: Text(session.kind.displayName),
                                compactName: Text(session.kind.shortName),
                                detail: Group {
                                    if status == .upcoming {
                                        NoSpoilersDepartureBoardText(
                                            primary: Text(verbatim: countdown(to: session.startsAt)),
                                            alternate: Text(verbatim: NoSpoilersCore.Strings.Schedule.sessionDateTime(
                                                session.startsAt, timeZone: timeZone, style: .full
                                            )),
                                            face: Theme.Motion.departureBoardCycle.face(
                                                after: timingNow.timeIntervalSince(timingStartedAt), rowIndex: index, rowCount: sessions.count
                                            )
                                        )
                                    } else {
                                        Text(verbatim: NoSpoilersCore.Strings.Schedule.sessionDateTime(session.startsAt, timeZone: timeZone))
                                    }
                                },
                                decemberNight: isDecemberNight
                            ) {
                                statusBadge(for: session, nextSession: nextSession, status: status)
                            }
                        }
                    }
                }
            }
        }
    }

    private func nextWeekendCard(_ weekend: RaceWeekend) -> some View {
        // **The countdown used to fall back to the location** when a weekend had
        // no sessions to count down to, putting a place name where a time
        // belongs. The footer takes the absence directly and draws no second
        // line at all.
        let countdownText = weekend.allSessions.first.map { Text(countdown(to: $0.startsAt)) }

        return NoSpoilersCard(canvas: .iosApp, decemberNight: isDecemberNight) {
            NoSpoilersNextUpFooter(
                canvas: .iosApp,
                countryCode: weekend.countryCode,
                name: Text(weekend.grandPrixName),
                detail: countdownText,
                decemberNight: isDecemberNight
            ) {
                NoSpoilersRoundPill(NoSpoilersCore.Strings.Schedule.roundLabel(weekend.round), decemberNight: isDecemberNight)
            }
        }
    }

    /// What the screen looks like before the first schedule arrives.
    ///
    /// **It draws the real components, not lookalikes of them.** This used to
    /// hand-build a session row — its own 3pt accent rule, its own label stack,
    /// its own 10pt-radius white-65% panel — which made it the *fifth*
    /// implementation of the row `NoSpoilersSessionRow` replaced, and the last
    /// one still carrying the 10pt corner that convergence retired. A skeleton
    /// that drifts from the thing it stands in for is a skeleton of a screen
    /// this app no longer has.
    ///
    /// **The strings are `verbatim` on purpose.** They are shapes rather than
    /// copy — `.redacted(.placeholder)` paints every one of them as a grey bar,
    /// and none is ever read. Putting them through `Strings.swift` would hand a
    /// translator "Sat 00:00" to localise.
    private var skeletonView: some View {
        VStack(spacing: Theme.Space.xxl) {
            NoSpoilersCard(canvas: .iosApp, decemberNight: isDecemberNight) {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    HStack {
                        Spacer(minLength: 0)
                        Text(verbatim: "Loading Grand Prix")
                            .font(Theme.Typography.weekendTitle(.iosApp))
                        Spacer(minLength: 0)
                    }
                    NoSpoilersWeekendMeta(
                        canvas: .iosApp,
                        round: 0,
                        location: "Location",
                        dateRange: "1 Jan – 3 Jan",
                        decemberNight: isDecemberNight
                    )
                    Text(verbatim: "Next session in —")
                        .font(.subheadline)
                }
            }
            NoSpoilersCard(canvas: .iosApp, decemberNight: isDecemberNight) {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    Text(verbatim: "Sessions")
                        .font(.headline)
                    ForEach(0..<5, id: \.self) { _ in
                        NoSpoilersSessionRow(
                            canvas: .iosApp,
                            status: .upcoming,
                            name: Text(verbatim: "Free Practice 1"),
                            detail: Text(verbatim: "Sat 00:00"),
                            decemberNight: isDecemberNight
                        )
                    }
                }
            }
        }
        .redacted(reason: .placeholder)
    }

    private var unavailableView: some View {
        NoSpoilersMessageCard(
            title: Text(NoSpoilersCore.Strings.Schedule.unavailableTitle),
            bodyText: Text(Strings.Error.unavailableBody),
            canvas: .iosApp,
            decemberNight: isDecemberNight
        )
    }

    private var recentlyFinishedWeekend: RaceWeekend? {
        let sorted = store.weekends.sorted { $0.round < $1.round }
        guard let finished = sorted.last(where: {
            !$0.allSessions.isEmpty &&
            RaceWeekendResolver.firstNonFinishedSession(in: $0, at: now, confirmedEndDates: store.confirmedEndDates) == nil
        }) else {
            return nil
        }
        // Only return it if it finished within the last 24 hours
        let endedAt = RaceWeekendResolver.effectiveEndDate(of: finished, confirmedEndDates: store.confirmedEndDates)
        guard now.timeIntervalSince(endedAt) < 24 * 3600 else {
            return nil
        }
        return finished
    }

    @ViewBuilder
    private func statusBadge(for session: Session, nextSession: Session?, status: SessionStatus) -> some View {
        switch status {
        case .finished:
            NoSpoilersStatusBadge(
                text: Strings.Sessions.finishedAgo(finishedAgo(since: effectiveEnd(of: session, nextSession: nextSession))),
                style: .finished,
                canvas: .iosApp
            )
        case .inProgress:
            NoSpoilersStatusBadge(
                textKey: NoSpoilersCore.Strings.Schedule.inProgress,
                style: .live,
                canvas: .iosApp
            )
        case .unconfirmed:
            NoSpoilersStatusBadge(
                textKey: NoSpoilersCore.Strings.Schedule.finishUnconfirmed,
                style: .upcoming,
                canvas: .iosApp
            )
        case .upcoming:
            EmptyView()
        }
    }

    private func nextSessionStatus(for session: Session, in sessions: [Session]) -> String {
        let nextSession = nextChronologicalSession(after: session, in: sessions)
        switch SessionResolver.status(for: session, at: now, nextSession: nextSession, confirmedEndAt: store.confirmedEndDates[session.id]) {
        case .finished:
            return Strings.Sessions.sessionFinished(name: session.kind.displayName, ago: finishedAgo(since: effectiveEnd(of: session, nextSession: nextSession)))
        case .inProgress:
            return Strings.Sessions.sessionInProgress(session.kind.displayName)
        case .unconfirmed:
            return Strings.Sessions.sessionUnconfirmed(session.kind.displayName)
        case .upcoming:
            return Strings.Sessions.sessionUpcoming(name: session.kind.displayName, countdown: countdown(to: session.startsAt))
        }
    }

    private func nextChronologicalSession(after session: Session, in sessions: [Session]) -> Session? {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else {
            return nil
        }
        return index + 1 < sessions.count ? sessions[index + 1] : nil
    }

    /// Called only for a confirmed finished session; estimates cannot produce a finish label.
    private func effectiveEnd(of session: Session, nextSession: Session?) -> Date {
        SessionResolver.effectiveEndDate(
            for: session,
            nextSession: nextSession,
            confirmedEndAt: store.confirmedEndDates[session.id]
        )
    }

    /// Tiers stop at minutes: this screen is glanced at, and a ticking seconds field would mean
    /// invalidating every page once a second. The macOS popover, which is open in front of you,
    /// deliberately goes finer — same formatter, different numbers.
    private static let countdownUnits = CountdownFormatter(units: 2, floor: .minutes)

    private func countdown(to date: Date) -> String {
        let remaining = DurationBreakdown(until: date, from: now)
        guard !remaining.isElapsed else { return Strings.Sessions.countdownNow }
        return Strings.Sessions.countdownIn(Self.countdownUnits.string(for: remaining))
    }

    /// One unit, because the badge sits at the end of a session row and has never shown more.
    ///
    /// **It is the same ladder as `countdownUnits`, and it used to be a second copy of it.** That
    /// copy read `totalHours` rather than hours-within-a-day and had no days tier at all, so it
    /// counted upwards forever: the pager walks every round of the season, and swiping back to
    /// round 1 in November rendered every session as `Finished 5800h`. Seen as `Finished 4166h` on
    /// 2026-08-26, on a simulator holding an old fixture, which is the same reading a user gets by
    /// swiping. Anything under a day is unchanged — `3h` and `42m` render exactly as before — so
    /// the only values that move are the ones that were wrong.
    private static let finishedUnits = CountdownFormatter(units: 1, floor: .minutes)

    private func finishedAgo(since date: Date) -> String {
        Self.finishedUnits.string(for: DurationBreakdown(since: date, to: now))
    }

    private func refresh() async {
        await store.refresh()
    }

    private func setupRefreshTimer() {
        refreshTimer?.cancel()
        let interval = refreshInterval()
        refreshTimer = Timer.publish(every: interval, on: .main, in: .common)
            .autoconnect()
            .sink { _ in
                Task { await refresh() }
                // Reschedule: the interval this timer was built from may no longer be the right
                // one now that time has passed.
                setupRefreshTimer()
            }
    }

    private static let activeRefreshInterval: TimeInterval = 5 * 60
    private static let idleRefreshInterval: TimeInterval = 3600
    /// How far ahead of a session start the fast cadence kicks in.
    private static let imminentWindow: TimeInterval = 3600

    /// How long until the next refresh should happen.
    ///
    /// Five minutes while a session is live or about to start, hourly otherwise — but the idle
    /// case also wakes early enough to catch the moment the *next* session enters the imminent
    /// window. Returning a flat hour instead would mean a session starting 59 minutes after a
    /// check is not noticed until the following hourly tick, by which point it has already begun.
    private func refreshInterval() -> TimeInterval {
        var nextWake = Self.idleRefreshInterval

        for weekend in sortedWeekends {
            let sessions = weekend.allSessions
            for (i, session) in sessions.enumerated() {
                let next = i + 1 < sessions.count ? sessions[i + 1] : nil
                let status = SessionResolver.status(for: session, at: now, nextSession: next,
                                                     confirmedEndAt: store.confirmedEndDates[session.id])
                if status == .inProgress || (status == .unconfirmed
                    && now < RaceWeekendResolver.archiveDate(of: weekend, confirmedEndDates: store.confirmedEndDates)) {
                    return Self.activeRefreshInterval
                }
                let untilStart = session.startsAt.timeIntervalSince(now)
                guard untilStart > 0 else { continue }
                if untilStart < Self.imminentWindow {
                    return Self.activeRefreshInterval
                }
                nextWake = min(nextWake, untilStart - Self.imminentWindow)
            }
        }
        // Never busy-loop, however close the boundary is.
        return max(60, nextWake)
    }

    private func initialWeekendIndex() -> Int {
        let weekends = sortedWeekends
        guard !weekends.isEmpty else { return 0 }

        // 1. Weekend with a current/in-progress session takes priority
        for (index, weekend) in weekends.enumerated() {
            let sessions = weekend.allSessions
            for (i, session) in sessions.enumerated() {
                let next = i + 1 < sessions.count ? sessions[i + 1] : nil
                let status = SessionResolver.status(for: session, at: now, nextSession: next,
                                                     confirmedEndAt: store.confirmedEndDates[session.id])
                if status == .inProgress || (status == .unconfirmed
                    && now < RaceWeekendResolver.archiveDate(of: weekend, confirmedEndDates: store.confirmedEndDates)) {
                    return index
                }
            }
        }
        // 2. Most recently finished weekend (if finished less than 24h ago)
        if let recent = recentlyFinishedWeekend,
           let i = weekends.firstIndex(where: { $0.round == recent.round }) {
            return i
        }
        // 3. First weekend with any upcoming sessions
        for (index, weekend) in weekends.enumerated() {
            for session in weekend.allSessions {
                if session.startsAt > now {
                    return index
                }
            }
        }
        // 4. Fallback to last weekend
        return weekends.count - 1
    }
}

#Preview {
    ContentView(clock: { Date() }, timeZone: .current, decorationConfiguration: DecemberDecoration.Configuration())
        .environmentObject(ScheduleStore())
}

#Preview("Adaptive session timing") {
    VStack(alignment: .leading, spacing: Theme.Space.xl) {
        ForEach([CGFloat(640), CGFloat(160)], id: \.self) { width in
            NoSpoilersSessionRow(
                canvas: .iosApp,
                status: .upcoming,
                name: Text(SessionKind.sprintQualifying.displayName),
                compactName: Text(SessionKind.sprintQualifying.shortName),
                detail: NoSpoilersDepartureBoardText(
                    primary: Text(verbatim: Strings.Sessions.countdownIn(
                        CountdownFormatter(units: 3, floor: .seconds).string(for: DurationBreakdown(
                            until: Date(timeIntervalSince1970: 1_789_300_800),
                            from: Date(timeIntervalSince1970: 1_789_120_800)
                        ))
                    )),
                    alternate: Text(verbatim: NoSpoilersCore.Strings.Schedule.sessionDateTime(
                        Date(timeIntervalSince1970: 1_789_300_800), style: .full
                    )),
                    face: .primary
                )
            )
            .frame(width: width, alignment: .leading)
        }
    }
    .padding()
}
