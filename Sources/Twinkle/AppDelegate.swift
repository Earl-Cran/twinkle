import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: AppSettings { AppSettings.shared }
    private var conditions: Conditions { Conditions.shared }
    private var menuBarLights: MenuBarLights!
    private var newYear: NewYearShow!
    private var heartBurst: HeartBurst!
    private var celebration: Celebration!
    private var specialDayWatcher: SpecialDayWatcher!
    private var bats: BatFlights!
    private var snow: SnowController!
    private var settingsWindow: SettingsWindowController!
    private var statusMenu: StatusMenuController!
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBarLights = MenuBarLights(settings: settings)
        newYear = NewYearShow()
        heartBurst = HeartBurst()
        celebration = Celebration()
        bats = BatFlights()
        specialDayWatcher = SpecialDayWatcher(settings: settings)
        snow = SnowController(settings: settings)
        settingsWindow = SettingsWindowController(settings: settings)
        statusMenu = StatusMenuController(settings: settings) { [weak self] in self?.settingsWindow.show() }

        // objectWillChange fires before the value changes, so hop to the next main-queue turn to read
        // the new values. (The main queue, unlike RunLoop.main, keeps running while a slider is dragged.)
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.conditions.evaluate()   // the schedule may have just changed
                self?.apply(force: false)
            }
            .store(in: &cancellables)
        conditions.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.apply(force: false) }
            .store(in: &cancellables)
        // The focus timer's minutes, beside the icon.
        FocusTimer.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateBadge() }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensChanged),
                              name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(motionSettingChanged),
                              name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(hotKeyPressed(_:)), name: .twinkleHotKey, object: nil)
        center.addObserver(self, selector: #selector(previewNewYear), name: .twinklePreviewNewYear, object: nil)
        center.addObserver(self, selector: #selector(twinkleArrived(_:)), name: .twinkleReceived, object: nil)
        center.addObserver(self, selector: #selector(twinkleSeen(_:)), name: .twinkleSeen, object: nil)
        center.addObserver(self, selector: #selector(celebrate(_:)), name: .twinkleCelebrate, object: nil)
        center.addObserver(self, selector: #selector(christmasMorning), name: .twinkleChristmasMorning, object: nil)
        center.addObserver(self, selector: #selector(previewBats), name: .twinklePreviewBats, object: nil)
        center.addObserver(self, selector: #selector(openSettings), name: .twinkleOpenSettings, object: nil)
        center.addObserver(self, selector: #selector(focusDone), name: .twinkleFocusDone, object: nil)
        center.addObserver(self, selector: #selector(meetingSoon(_:)), name: .twinkleMeetingSoon, object: nil)

        Updater.shared.start()

        conditions.fetchWeather()
        apply(force: true)

        // First launch: a short tour of where things are.
        let launchedKey = "hasLaunchedBefore"
        if !UserDefaults.standard.bool(forKey: launchedKey) {
            UserDefaults.standard.set(true, forKey: launchedKey)
            WelcomeTour.shared.show()
        }
    }

    @objc private func openSettings() {
        settingsWindow.show()
    }

    /// The focus timer has run out: the lights sparkle and say it's time for a break.
    @objc private func focusDone() {
        guard !settings.isPaused, !conditions.steppingAside else { return }
        menuBarLights.sparkle()
        Toast.show("Time for a break ✨", detail: "Your focus timer has finished", colours: Toast.focusColours,
                   shadow: Toast.focusShadow, hidden: settings.prefs.hideFromCapture)
        Sounds.play(.chime)
    }

    /// Something in the calendar starts soon: three soft pulses and its name. Quiet on a call.
    @objc private func meetingSoon(_ note: Notification) {
        guard !settings.isPaused, !conditions.steppingAside else { return }
        let title = note.object as? String ?? "Something in your calendar"
        let start = note.userInfo?["start"] as? Date ?? Date().addingTimeInterval(300)
        menuBarLights.remind()
        Toast.show(title, detail: MeetingWatcher.whenText(start), colours: Toast.meetingColours,
                   shadow: Toast.meetingShadow, hidden: settings.prefs.hideFromCapture)
        Sounds.play(.seen)
    }

    private func updateBadge() {
        statusMenu.updateBadge(StatusMenuController.badge(prefs: settings.prefs,
                                                          daysToChristmas: conditions.daysToChristmas,
                                                          specialDays: settings.specialDays))
    }

    @objc private func motionSettingChanged() {
        Motion.refresh()
        apply(force: true)
    }

    /// Opening the app again (e.g. from Launchpad or Finder) shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            URLCommands.handle(url, settings: settings) { settingsWindow.show() }
        }
    }

    @objc private func hotKeyPressed(_ note: Notification) {
        guard let raw = note.object as? UInt32, let shortcut = HotKeys.Shortcut(rawValue: raw) else { return }
        switch shortcut {
        case .lights: settings.menuBarEnabled.toggle()
        case .effect: settings.snowEnabled.toggle()
        }
    }

    @objc private func previewNewYear() {
        newYear.preview()
    }

    @objc private func twinkleArrived(_ note: Notification) {
        let name = note.object as? String ?? ""
        let count = note.userInfo?["count"] as? Int ?? 1
        let sent = note.userInfo?["sent"] as? Date
        let back = note.userInfo?["back"] as? Bool ?? false
        let preview = note.userInfo?["preview"] as? Bool ?? false
        menuBarLights.heartbeat()
        heartBurst.show(from: name, count: count, sent: sent, back: back, preview: preview,
                        hidden: settings.prefs.hideFromCapture)
        Sounds.play(.chime)
    }

    @objc private func christmasMorning() {
        menuBarLights.sparkle()
        celebration.showChristmasMorning(hidden: settings.prefs.hideFromCapture)
        Sounds.play(.sleighBells)
    }

    @objc private func previewBats() {
        bats.flyNow()
    }

    @objc private func celebrate(_ note: Notification) {
        guard let banner = note.object as? String, !banner.isEmpty else { return }
        menuBarLights.heartbeat()
        celebration.show(banner, hidden: settings.prefs.hideFromCapture)
        Sounds.play(.party)
    }

    @objc private func twinkleSeen(_ note: Notification) {
        let name = note.object as? String ?? ""
        let seen = note.userInfo?["seen"] as? Date ?? Date()
        heartBurst.showSeen(by: name, at: seen, hidden: settings.prefs.hideFromCapture)
        Sounds.play(.seen)
    }

    @objc private func screensChanged() {
        conditions.refreshWeatherSoon()
        conditions.evaluate()
        apply(force: true)
    }

    /// Works out what should be on screen from the settings and the current conditions.
    private func apply(force: Bool) {
        let prefs = settings.prefs
        let theme = settings.currentTheme
        var colours = settings.colors(for: settings.menuBar.palette).map(\.hexString)
        // Party colours on the lights all day on a birthday or anniversary.
        if prefs.partyLights, prefs.celebrateSpecialDays, !settings.specialDaysToday.isEmpty {
            colours = Celebration.partyHexes
        }

        // Reduce Motion: calmer patterns and slower, stiller snow.
        var strandStyle = settings.menuBar
        if Motion.reduced { strandStyle.speed *= 0.5 }

        let lights = LightsConfig(
            enabled: settings.menuBarEnabled && conditions.scheduleActive && !conditions.paused,
            allDisplays: settings.allDisplays,
            style: strandStyle,
            colors: colours,
            dim: prefs.dimAtNight && conditions.isNight ? 0.45 : 1,
            behindWindows: prefs.lightsBehindWindows
        )
        menuBarLights.refresh(config: lights, powerSaving: conditions.powerSaving, hidden: prefs.hideFromCapture,
                              sparkleOnHour: prefs.sparkleOnHour, suspended: conditions.steppingAside, force: force)
        newYear.configure(enabled: prefs.newYearShow, hidden: prefs.hideFromCapture)
        TwinkleLink.shared.configure(code: prefs.twinkleCode)
        HotKeys.setEnabled(prefs.hotKeys)

        // Real snow takes over when it's snowing outside and the manual switch is off.
        let kind = theme.particles
        var style = settings.snow
        let weatherSnow = !settings.snowEnabled && prefs.snowFollowsWeather && prefs.place != nil
            && conditions.weatherSnowing && kind == .snow
        if weatherSnow {
            style.amount = conditions.weatherAmount
            style.wind = conditions.weatherWind
        }
        if Motion.reduced {
            style.speed *= 0.6
            style.wind *= 0.5
        }
        snow.refresh(
            config: EffectsConfig(enabled: (settings.snowEnabled || weatherSnow) && !conditions.paused,
                                  style: style, kind: kind, colors: colours, behindWindows: prefs.effectsBehindWindows,
                                  onDock: prefs.snowOnDock),
            powerSaving: conditions.powerSaving,
            hidden: prefs.hideFromCapture,
            suspended: conditions.steppingAside,
            force: force
        )

        // Halloween night: bats now and then, after dark.
        bats.refresh(enabled: prefs.halloweenBats && theme == .halloween && conditions.isDark
                              && conditions.scheduleActive && !conditions.paused,
                     suspended: conditions.steppingAside, hidden: prefs.hideFromCapture,
                     behindWindows: prefs.effectsBehindWindows)

        MeetingWatcher.shared.configure(enabled: prefs.meetingWarning, minutes: prefs.meetingMinutes)
        updateBadge()
        statusMenu.updateIcon(lightsOn: lights.enabled, colourful: prefs.colourfulIcon, colours: colours,
                              pattern: settings.menuBar.pattern, speed: settings.menuBar.speed)
    }
}
