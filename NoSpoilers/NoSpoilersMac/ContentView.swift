import SwiftUI
import Combine
import ServiceManagement
import NoSpoilersCore

// MARK: - MenuRowButtonStyle

private struct MenuRowButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, Theme.Space.xl)
            .padding(.vertical, Theme.Space.sm)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                    .fill(isHovered
                          ? Theme.Palette.hoverFill
                          : Color.clear)
            )
            .opacity(configuration.isPressed ? 0.7 : 1.0)
            .animation(Theme.Motion.hover, value: isHovered)
            .animation(Theme.Motion.press, value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

struct WeekendPopoverView: View {
    @ObservedObject var store: ScheduleStore
    let openSettings: () -> Void
    let openAbout: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let clock: () -> Date
    private let timeZone: TimeZone
    private let decorationConfiguration: DecemberDecoration.Configuration
    @State private var decorationStartedAt: Date
    @State private var timingStartedAt: Date
    @State private var now: Date
    @State private var decorationVisible = false
    @State private var footerRowsHeight: CGFloat = 0
    /// The weekend the user stepped to. Nil follows the current weekend. This view is built afresh
    /// each time the popover opens and on the way back from About or Settings, so each of those
    /// starts on the current weekend again.
    @State private var selectedRound: Int?

    init(store: ScheduleStore, clock: @escaping () -> Date, timeZone: TimeZone,
         decorationConfiguration: DecemberDecoration.Configuration,
         openSettings: @escaping () -> Void, openAbout: @escaping () -> Void) {
        self.store = store
        self.clock = clock
        self.timeZone = timeZone
        self.decorationConfiguration = decorationConfiguration
        self.openSettings = openSettings
        self.openAbout = openAbout
        let initialDate = clock()
        _decorationStartedAt = State(initialValue: initialDate)
        _timingStartedAt = State(initialValue: initialDate)
        _now = State(initialValue: initialDate)
    }

    private var isDecemberNight: Bool {
        DecemberDecoration.isActive(at: now, timeZone: timeZone, configuration: decorationConfiguration)
    }
    private var animateDecoration: Bool { decorationVisible && !reduceMotion }

    var body: some View {
        let now = self.now
        let homeWeekend = RaceWeekendResolver.homeWeekend(in: store.weekends, at: now, confirmedEndDates: store.confirmedEndDates)
        // A round a refresh dropped falls back to the current weekend rather than to nothing.
        let displayWeekend = selectedRound.flatMap { round in store.weekends.first { $0.round == round } } ?? homeWeekend

        VStack(spacing: 0) {
            Group {
                if let weekend = displayWeekend {
                    weekendView(weekend, home: homeWeekend, now: now)
                } else {
                    noDataView
                }
            }
            Divider()
            HStack(alignment: .top, spacing: Theme.Space.md) {
                VStack(spacing: 0) {
                    Button {
                        let website = URL(string: "https://npomfret.github.io/no-spoilers/")!
                        AppLog.ui.notice("link chosen", ["url": website.absoluteString])
                        if !NSWorkspace.shared.open(website) {
                            AppLog.ui.error("link open failed", ["url": website.absoluteString])
                        }
                    } label: {
                        Label(Strings.Popover.website, systemImage: Theme.Icon.website)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.Palette.textTertiary(decemberNight: isDecemberNight))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(MenuRowButtonStyle())
                    Button { openAbout() } label: {
                        Label(Strings.Popover.about, systemImage: Theme.Icon.about)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.Palette.textTertiary(decemberNight: isDecemberNight))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(MenuRowButtonStyle())
                    Button { openSettings() } label: {
                        Label(Strings.Popover.settings, systemImage: Theme.Icon.settings)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.Palette.textTertiary(decemberNight: isDecemberNight))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(MenuRowButtonStyle())
                    Button {
                        AppLog.ui.notice("quit chosen")
                        NSApplication.shared.terminate(nil)
                    } label: {
                        Label(Strings.Popover.quit, systemImage: Theme.Icon.quit)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.Palette.textTertiary(decemberNight: isDecemberNight))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(MenuRowButtonStyle())
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerRowsHeight = $0 }
                // The app's own mark, filling the corner the left-aligned rows
                // leave: as tall as the rows, so it never makes the footer taller.
                // Decorative, so VoiceOver skips it.
                Image(Theme.Icon.appIcon, bundle: noSpoilersCoreBundle)
                    .resizable()
                    .scaledToFit()
                    .frame(width: footerRowsHeight, height: footerRowsHeight)
                    .accessibilityHidden(true)
                    .padding(.trailing, Theme.Space.md)
            }
            .padding(.horizontal, Theme.Space.xs)
            .padding(.vertical, Theme.Space.xs)
        }
        .padding(.top, isDecemberNight ? Theme.December.topInset(.macPopover) : 0)
        .padding(.bottom, isDecemberNight ? Theme.December.bottomInset(.macPopover) : 0)
        .background {
            ZStack {
                NoSpoilersBackground(decemberNight: isDecemberNight)
                if isDecemberNight {
                    NoSpoilersDecemberDecoration(canvas: .macPopover, layer: .background,
                                                 startedAt: decorationStartedAt, animated: animateDecoration, contentMargins: EdgeInsets())
                }
            }
        }
        .overlay {
            if isDecemberNight {
                NoSpoilersDecemberDecoration(canvas: .macPopover, layer: .foreground,
                                             startedAt: decorationStartedAt, animated: animateDecoration, contentMargins: EdgeInsets())
            }
        }
        .onAppear {
            let openingDate = clock()
            self.now = openingDate
            decorationStartedAt = openingDate
            timingStartedAt = openingDate
            decorationVisible = true
        }
        .onDisappear { decorationVisible = false }
        .onChange(of: displayWeekend) { _, _ in timingStartedAt = now }
        .preferredColorScheme(isDecemberNight ? .dark : nil)
        .onReceive(Timer.publish(every: Theme.Motion.departureBoardCycle.rowInterval, on: .main, in: .common).autoconnect()) { _ in
            guard decorationVisible else { return }
            self.now = clock()
        }
    }

    private func weekendView(_ weekend: RaceWeekend, home: RaceWeekend?, now: Date) -> some View {
        let nextWeekend = RaceWeekendResolver.nextUpWeekend(
            after: weekend, in: store.weekends, at: now, confirmedEndDates: store.confirmedEndDates
        )
        return VStack(spacing: 0) {
            header(weekend, home: home)
            Divider()
            sessionList(weekend, now: now)
            if let next = nextWeekend {
                Divider()
                nextRoundFooter(next, now: now)
            }
        }
    }

    private func header(_ weekend: RaceWeekend, home: RaceWeekend?) -> some View {
        let previous = RaceWeekendResolver.previousWeekend(before: weekend, in: store.weekends)
        let next = RaceWeekendResolver.nextWeekend(after: weekend, in: store.weekends)
        return VStack(alignment: .leading, spacing: Theme.Space.sm) {
            // Row 1, the chrome row as on iPhone: the app's mark on the left, moving between
            // weekends on the right. "Current" only appears once you have stepped away.
            HStack(alignment: .center, spacing: Theme.Space.md) {
                NoSpoilersWordmark(size: .medium, decemberNight: isDecemberNight)
                Spacer()
                if let home, home.round != weekend.round {
                    NoSpoilersCurrentWeekendButton(decemberNight: isDecemberNight) {
                        selectedRound = nil
                        AppLog.ui.notice("weekend shown", ["weekend": home, "via": "current weekend"])
                    }
                }
                NoSpoilersWeekendStepButton(.previous, decemberNight: isDecemberNight) {
                    selectedRound = previous?.round
                    AppLog.ui.notice("weekend shown", ["weekend": previous, "via": "previous"])
                }
                .disabled(previous == nil)
                NoSpoilersWeekendStepButton(.next, decemberNight: isDecemberNight) {
                    selectedRound = next?.round
                    AppLog.ui.notice("weekend shown", ["weekend": next, "via": "next"])
                }
                .disabled(next == nil)
            }
            // Row 2: GP name · flag, centred
            HStack(alignment: .center, spacing: Theme.Header.contentSpacing(.macPopover)) {
                Text(weekend.grandPrixName)
                    .font(Theme.Typography.weekendTitle(.macPopover))
                    .foregroundStyle(Theme.Palette.textPrimary(decemberNight: isDecemberNight))
                    .multilineTextAlignment(.center)
                FlagImage(countryCode: weekend.countryCode, height: Theme.Header.flagHeight(.macPopover))
            }
            .frame(maxWidth: .infinity)
            // Row 3: round pill · location · date range
            NoSpoilersWeekendMeta(
                canvas: .macPopover,
                round: weekend.round,
                location: weekend.location,
                dateRange: weekendDateRange(of: weekend),
                decemberNight: isDecemberNight
            )
        }
        .padding(.horizontal, Theme.Space.xxl)
        .padding(.vertical, Theme.Space.xl)
        .background(Theme.Palette.surfaceTinted(decemberNight: isDecemberNight).opacity(0.3))
    }

    /// The span a weekend covers, or nil when it has no sessions to span.
    private func weekendDateRange(of weekend: RaceWeekend) -> String? {
        guard let first = weekend.allSessions.first, let last = weekend.allSessions.last else {
            return nil
        }
        return NoSpoilersCore.Strings.Schedule.dateRange(from: first.startsAt, to: last.startsAt)
    }

    private func sessionList(_ weekend: RaceWeekend, now: Date) -> some View {
        let sessions = weekend.allSessions
        return VStack(spacing: Theme.Space.xs) {
            ForEach(sessions.indices, id: \.self) { i in
                let next = i + 1 < sessions.count ? sessions[i + 1] : nil
                sessionRow(sessions[i], nextSession: next, at: now, rowIndex: i, rowCount: sessions.count)
            }
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.vertical, Theme.Space.lg)
    }

    private func sessionRow(_ session: Session, nextSession: Session?, at now: Date, rowIndex: Int, rowCount: Int) -> some View {
        let status = SessionResolver.status(for: session, at: now, nextSession: nextSession, confirmedEndAt: store.confirmedEndDates[session.id])
        return NoSpoilersSessionRow(
            canvas: .macPopover,
            status: status,
            name: Text(session.kind.displayName),
            compactName: Text(session.kind.shortName),
            detail: sessionTiming(session, status: status, at: now, rowIndex: rowIndex, rowCount: rowCount),
            decemberNight: isDecemberNight
        ) {
            statusBadge(status: status, session: session, nextSession: nextSession, at: now)
        }
    }

    @ViewBuilder
    private func sessionTiming(_ session: Session, status: SessionStatus, at now: Date,
                               rowIndex: Int, rowCount: Int) -> some View {
        if status == .upcoming {
            NoSpoilersDepartureBoardText(
                primary: Text(verbatim: countdown(to: session.startsAt, from: now)),
                alternate: Text(verbatim: NoSpoilersCore.Strings.Schedule.sessionDateTime(
                    session.startsAt, timeZone: timeZone, style: .full
                )),
                face: Theme.Motion.departureBoardCycle.face(
                    after: now.timeIntervalSince(timingStartedAt), rowIndex: rowIndex, rowCount: rowCount
                )
            )
        } else {
            Text(verbatim: NoSpoilersCore.Strings.Schedule.sessionDateTime(session.startsAt, timeZone: timeZone))
        }
    }

    @ViewBuilder
    private func statusBadge(status: SessionStatus, session: Session, nextSession: Session?, at now: Date) -> some View {
        switch status {
        case .finished:
            // Measured from the effective end, not `session.endsAt`. The scheduled end is 90
            // minutes before a race is considered over, so this used to open at "finished 1h 40m
            // ago" the moment the session flipped.
            let endedAt = SessionResolver.effectiveEndDate(
                for: session,
                nextSession: nextSession,
                confirmedEndAt: store.confirmedEndDates[session.id]
            )
            NoSpoilersStatusBadge(
                text: Strings.Popover.finishedAgo(
                    Self.finishedUnits.string(for: DurationBreakdown(since: endedAt, to: now))
                ),
                style: .finished,
                canvas: .macPopover
            )
        case .inProgress:
            NoSpoilersStatusBadge(
                textKey: NoSpoilersCore.Strings.Schedule.inProgress,
                style: .live,
                canvas: .macPopover
            )
        case .unconfirmed:
            NoSpoilersStatusBadge(
                textKey: NoSpoilersCore.Strings.Schedule.finishUnconfirmed,
                style: .upcoming,
                canvas: .macPopover
            )
        case .upcoming:
            EmptyView()
        }
    }

    /// Goes all the way down to seconds, unlike iOS. The popover is open in front of you while you
    /// read it, so a static minutes reading looks frozen. Shows no "in" prefix — the popover has
    /// the session name beside it doing that work.
    private static let countdownUnits = CountdownFormatter(units: 3, floor: .seconds)

    /// One unit, and minutes rather than the seconds `countdownUnits` uses: a finished badge is a
    /// fact that is not going to change, so ticking it is noise where ticking a countdown is not.
    ///
    /// **Shares iOS's fix and its reason.** This site had the same unbounded `totalHours` ladder
    /// written out a second time, so the popover counted a finished session upwards in hours with
    /// no days tier, forever. See the comment on `finishedUnits` in the iOS `ContentView`.
    private static let finishedUnits = CountdownFormatter(units: 1, floor: .minutes)

    private func countdown(to date: Date, from now: Date) -> String {
        let remaining = DurationBreakdown(until: date, from: now)
        guard !remaining.isElapsed else { return Strings.Popover.countdownZero }
        return Self.countdownUnits.string(for: remaining)
    }

    private func nextRoundFooter(_ weekend: RaceWeekend, now: Date) -> some View {
        NoSpoilersNextUpFooter(
            canvas: .macPopover,
            countryCode: weekend.countryCode,
            name: Text(weekend.grandPrixName),
            detail: nextRoundDetail(weekend, now: now),
            decemberNight: isDecemberNight
        ) {
            NoSpoilersRoundPill(NoSpoilersCore.Strings.Schedule.roundLabel(weekend.round), decemberNight: isDecemberNight)
        }
        .padding(.horizontal, Theme.Space.xxl)
        .padding(.vertical, Theme.Space.md)
    }

    /// When the next weekend races and how long until it starts, or nil when the
    /// feed gave us neither.
    ///
    /// **These were two `Text`s in their own `HStack`** before the footer
    /// converged — same font, same colour, 4pt apart. One string with the
    /// bullet already in it renders the same line without a nested stack.
    private func nextRoundDetail(_ weekend: RaceWeekend, now: Date) -> Text? {
        let raceDate = weekend.sessions[.race] ?? weekend.sessions[.sprint]
        let parts = [
            raceDate.map { $0.formatted(.dateTime.day().month(.abbreviated)) },
            weekend.allSessions.first.map {
                Strings.Popover.countdownWithBullet(countdown(to: $0.startsAt, from: now))
            },
        ].compactMap(\.self)
        guard !parts.isEmpty else { return nil }
        return Text(parts.joined(separator: " "))
    }

    private var noDataView: some View {
        NoSpoilersMessageCard(
            // Reached only with no schedule at all: every season has a weekend to show otherwise.
            title: Text(NoSpoilersCore.Strings.Schedule.unavailableTitle),
            bodyText: Text(Strings.Popover.unavailableBody),
            canvas: .macPopover,
            decemberNight: isDecemberNight
        )
        .padding(Theme.Space.xxl)
    }
}

struct MenuBarPopoverRootView: View {
    private enum Screen: String {
        case weekend
        case settings
        case about
    }

    @ObservedObject var store: ScheduleStore
    @ObservedObject var alerts: SessionAlertScheduler
    let clock: () -> Date
    let timeZone: TimeZone
    let decorationConfiguration: DecemberDecoration.Configuration
    let dismissPopover: () -> Void
    @State private var screen: Screen = .weekend

    var body: some View {
        Group {
            switch screen {
            case .weekend:
                WeekendPopoverView(
                    store: store,
                    clock: clock,
                    timeZone: timeZone,
                    decorationConfiguration: decorationConfiguration,
                    openSettings: { screen = .settings },
                    openAbout: { screen = .about }
                )
            case .settings:
                SettingsView(alerts: alerts, onDone: dismissPopover)
            case .about:
                AboutView(onDone: { screen = .weekend })
            }
        }
        // The popover's About and Settings screens are the Mac's sheets, and log as iOS's do.
        .onChange(of: screen) { old, new in
            if old != .weekend { AppLog.sheet(old.rawValue, shown: false) }
            if new != .weekend { AppLog.sheet(new.rawValue, shown: true) }
        }
        // The popover can close over About or Settings (Settings' Done does exactly that), and
        // closing it releases this view, so every open still has its close.
        .onDisappear {
            if screen != .weekend { AppLog.sheet(screen.rawValue, shown: false) }
        }
        .frame(width: 300)
        // Not pinned light any more. This subtree was `.preferredColorScheme(.light)` from the
        // Guideline 4 rejection of April 2026 until 2026-09-05, because the ground was a
        // hardcoded light gradient and the text was system colours. Both now come from
        // `Theme.Palette` roles with a value per appearance, so the popover follows the system
        // and the system controls in Settings follow it too.
    }
}

struct SettingsView: View {
    @AppStorage("menuBar.showFlag")      private var showFlag:      Bool = false
    @AppStorage("menuBar.showSession")   private var showSession:   Bool = false
    @AppStorage("menuBar.showCountdown") private var showCountdown: Bool = true
    @ObservedObject var alerts: SessionAlertScheduler
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // ── Header ──────────────────────────────────────────
            NoSpoilersScreenHeader(subtitle: Text(Strings.Settings.tagline))

            Divider()

            // ── Rows ─────────────────────────────────────────────
            NoSpoilersDetailRow(Strings.Settings.launchAtLogin) {
                Toggle("", isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { on in
                        // Was `try?`: a refused registration left the switch springing back with
                        // nothing anywhere to say why.
                        do {
                            if on { try SMAppService.mainApp.register() }
                            else  { try SMAppService.mainApp.unregister() }
                            // The status, not the request: a registration can succeed and still
                            // need approval in System Settings, which leaves the switch off.
                            AppLog.ui.notice("setting changed", ["key": "launchAtLogin", "value": on,
                                                                 "status": SMAppService.mainApp.status.logName])
                        } catch {
                            AppLog.ui.error("launch at login change failed",
                                            ["value": on, "error": LogValue.error(error)])
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            NoSpoilersSectionLabel(Strings.Settings.menuBar)
            NoSpoilersDetailRow(Strings.Settings.showFlag)      { Toggle("", isOn: $showFlag)      .labelsHidden().toggleStyle(.switch).controlSize(.small) }
            NoSpoilersDetailRow(Strings.Settings.showSession)   { Toggle("", isOn: $showSession)   .labelsHidden().toggleStyle(.switch).controlSize(.small) }
            NoSpoilersDetailRow(Strings.Settings.showCountdown) { Toggle("", isOn: $showCountdown) .labelsHidden().toggleStyle(.switch).controlSize(.small) }

            // The same rows the iOS screen shows, from Core. Only the frame and the route to
            // system settings differ per platform; the rule about when to spend the one-shot
            // permission prompt is shared, because it is the part that took three defects to get
            // right and must not exist twice.
            NoSpoilersSectionLabel(NoSpoilersCore.Strings.Alerts.sectionLabel)
            SessionAlertSettingsRows(scheduler: alerts, onOpenSystemSettings: openNotificationSettings)

            Divider()

            // ── Footer ────────────────────────────────────────────
            HStack {
                Spacer()
                Button(NoSpoilersCore.Strings.Actions.done) { onDone() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.small)
            }
            .padding(.horizontal, Theme.Space.xxl)
            .padding(.vertical, Theme.Space.lg)
        }
        .background(NoSpoilersBackground())
        .onChange(of: showFlag) { _, value in
            AppLog.ui.notice("setting changed", ["key": "menuBar.showFlag", "value": value])
        }
        .onChange(of: showSession) { _, value in
            AppLog.ui.notice("setting changed", ["key": "menuBar.showSession", "value": value])
        }
        .onChange(of: showCountdown) { _, value in
            AppLog.ui.notice("setting changed", ["key": "menuBar.showCountdown", "value": value])
        }
    }

    /// The Notifications pane, which is the only place a denied prompt can be undone.
    ///
    /// `x-apple.systempreferences:` with the extension identifier rather than the old
    /// `com.apple.preference.notifications`: the pane was rewritten in Ventura and this app
    /// requires macOS 14, so the modern identifier is the one that is always right here.
    private func openNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            preconditionFailure("the Notifications settings URL is not a URL")
        }
        AppLog.ui.notice("system settings chosen", ["for": "notifications"])
        if !NSWorkspace.shared.open(url) {
            AppLog.ui.error("system settings open failed", ["for": "notifications"])
        }
    }
}

private extension SMAppService.Status {
    var logName: String {
        switch self {
        case .notRegistered: return "notRegistered"
        case .enabled: return "enabled"
        case .requiresApproval: return "requiresApproval"
        case .notFound: return "notFound"
        @unknown default: return "unknown"
        }
    }
}
