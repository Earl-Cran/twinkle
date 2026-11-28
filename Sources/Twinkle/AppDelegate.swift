import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: AppSettings { AppSettings.shared }
    private var conditions: Conditions { Conditions.shared }
    private var menuBarLights: MenuBarLights!
    private var windowLights: WindowLights!
    private var newYear: NewYearShow!
    private var aurora: Aurora!
    private var heartBurst: HeartBurst!
    private var snow: SnowController!
    private var settingsWindow: SettingsWindowController!
    private var statusMenu: StatusMenuController!
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBarLights = MenuBarLights(settings: settings)
        windowLights = WindowLights()
        newYear = NewYearShow()
        aurora = Aurora()
        heartBurst = HeartBurst()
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

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensChanged),
                              name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(hotKeyPressed(_:)), name: .twinkleHotKey, object: nil)
        center.addObserver(self, selector: #selector(previewNewYear), name: .twinklePreviewNewYear, object: nil)
        center.addObserver(self, selector: #selector(twinkleArrived(_:)), name: .twinkleReceived, object: nil)

        Updater.shared.start()

        conditions.fetchWeather()
        apply(force: true)

        // First launch: show the settings so people know where things are.
        let launchedKey = "hasLaunchedBefore"
        if !UserDefaults.standard.bool(forKey: launchedKey) {
            UserDefaults.standard.set(true, forKey: launchedKey)
            settingsWindow.show()
        }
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
        menuBarLights.heartbeat()
        heartBurst.show(from: name, hidden: settings.prefs.hideFromCapture)
    }

    @objc private func screensChanged() {
        aurora.reset()
        conditions.refreshWeatherSoon()
        conditions.evaluate()
        apply(force: true)
    }

    /// Works out what should be on screen from the settings and the current conditions.
    private func apply(force: Bool) {
        let prefs = settings.prefs
        let theme = settings.currentTheme
        let colours = settings.colors(for: settings.menuBar.palette).map(\.hexString)

        let lights = LightsConfig(
            enabled: settings.menuBarEnabled && conditions.scheduleActive,
            allDisplays: settings.allDisplays,
            style: settings.menuBar,
            colors: colours,
            dim: prefs.dimAtNight && conditions.isNight ? 0.45 : 1
        )
        menuBarLights.refresh(config: lights, powerSaving: conditions.powerSaving, hidden: prefs.hideFromCapture,
                              sparkleOnHour: prefs.sparkleOnHour, force: force)
        windowLights.refresh(enabled: prefs.windowLights, config: lights, powerSaving: conditions.powerSaving,
                             hidden: prefs.hideFromCapture, force: force)
        newYear.configure(enabled: prefs.newYearShow, hidden: prefs.hideFromCapture)
        aurora.refresh(enabled: prefs.northernLights && conditions.isDark,
                       powerSaving: conditions.powerSaving, hidden: prefs.hideFromCapture)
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
        snow.refresh(
            config: EffectsConfig(enabled: settings.snowEnabled || weatherSnow, style: style, kind: kind, colors: colours),
            powerSaving: conditions.powerSaving,
            hidden: prefs.hideFromCapture,
            force: force
        )

        statusMenu.updateBadge(days: conditions.daysToChristmas, show: prefs.showCountdown)
        statusMenu.updateIcon(lightsOn: lights.enabled, colourful: prefs.colourfulIcon, colours: colours,
                              pattern: settings.menuBar.pattern, speed: settings.menuBar.speed)
    }
}
