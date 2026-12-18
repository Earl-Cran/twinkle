import AppKit

/// The menu bar icon and its menu.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let settings: AppSettings
    private let openSettings: () -> Void
    private let item: NSStatusItem
    private let menu: NSMenu
    private var conditions: Conditions { Conditions.shared }

    // Twinkling icon
    private struct IconState: Equatable {
        var animated: Bool
        var colours: [String]
        var pattern: LightPattern
        var speed: Double
    }
    private var iconState: IconState?
    private var iconTimer: Timer?
    private let iconStart = CACurrentMediaTime()

    init(settings: AppSettings, openSettings: @escaping () -> Void) {
        self.settings = settings
        self.openSettings = openSettings
        self.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.menu = NSMenu()
        super.init()
        item.button?.image = StatusIcon.make()
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "Twinkle"
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
    }

    /// A colourful icon whose three bulbs twinkle along with the lights.
    func updateIcon(lightsOn: Bool, colourful: Bool, colours: [String], pattern: LightPattern, speed: Double) {
        // With Reduce Motion (or steady lights) the colourful icon holds still instead of twinkling.
        let still = Motion.reduced || pattern == .steady
        let state = IconState(animated: lightsOn && colourful, colours: colours,
                              pattern: still ? .steady : pattern, speed: speed)
        guard state != iconState else { return }
        iconState = state
        if state.animated && still {
            iconTimer?.invalidate()
            iconTimer = nil
            redrawIcon()
        } else if state.animated {
            if iconTimer == nil {
                iconTimer = Timer.scheduledTimer(timeInterval: 0.25, target: self, selector: #selector(redrawIcon),
                                                 userInfo: nil, repeats: true)
                iconTimer?.tolerance = 0.05
            }
            redrawIcon()
        } else {
            iconTimer?.invalidate()
            iconTimer = nil
            item.button?.image = StatusIcon.make()
        }
    }

    @objc private func redrawIcon() {
        guard let state = iconState, state.animated else { return }
        let t = (CACurrentMediaTime() - iconStart) * state.speed
        let levels = (0..<3).map { i in
            CGFloat(Strand.brightness(state.pattern, bulb: i, phase: hash01(i, 11) * .pi * 2,
                                      rate: 0.6 + hash01(i, 17) * 0.9, t: t))
        }
        let colours = state.colours.compactMap { NSColor(hex: $0) }
        item.button?.image = StatusIcon.make(colours: colours.isEmpty ? nil : colours, levels: levels)
    }

    /// A little "12" (or "🎂 5", or "18m" during a focus timer) next to the icon.
    func updateBadge(_ title: String) {
        if item.button?.title != title { item.button?.title = title }
    }

    /// What to show beside the icon: the focus timer's minutes, else the chosen countdown.
    static func badge(prefs: Prefs, daysToChristmas: Int, specialDays: [SpecialDay]) -> String {
        let focus = FocusTimer.shared
        if focus.isRunning { return " \(focus.minutesLeft)m" }
        guard prefs.showCountdown else { return "" }

        // Christmas through December; birthdays and anniversaries from a month before.
        let december = Calendar.current.component(.month, from: Date()) == 12
        let christmas: Int? = december && (1...24).contains(daysToChristmas) ? daysToChristmas : nil
        let special = prefs.celebrateSpecialDays
            ? specialDays.map { ($0, $0.daysUntil()) }.filter { $0.1 <= 30 }.min { $0.1 < $1.1 }
            : nil
        func christmasText(_ days: Int) -> String { " \(days)" }
        func specialText(_ s: (SpecialDay, Int)) -> String {
            s.1 == 0 ? " \(s.0.kind.emoji)" : " \(s.0.kind.emoji) \(s.1)"
        }

        switch prefs.countdownTo {
        case .christmas:
            return christmas.map(christmasText) ?? ""
        case .specialDays:
            return special.map(specialText) ?? ""
        case .sooner:
            if let s = special, s.1 < (christmas ?? .max) { return specialText(s) }
            return christmas.map(christmasText) ?? ""
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let prefs = settings.prefs
        let theme = settings.currentTheme

        if let update = Updater.shared.pending {
            let name = update.version.split(separator: ".").count > 3 ? "Test Version \(update.version)" : "Twinkle \(update.version)"
            let item = NSMenuItem(title: "Update to \(name)…", action: #selector(showUpdate), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
            menu.addItem(item)
            menu.addItem(.separator())
        }

        let today = settings.specialDaysToday
        if prefs.celebrateSpecialDays, !today.isEmpty {
            for day in today {
                menu.addItem(note("\(day.kind.emoji) \(day.shortTitle) today", symbol: "gift"))
            }
            let again = NSMenuItem(title: "Celebrate Again", action: #selector(celebrateAgain), keyEquivalent: "")
            again.target = self
            again.image = symbol("party.popper")
            menu.addItem(again)
            menu.addItem(.separator())
        }

        // Special days coming up in the next week.
        if prefs.celebrateSpecialDays {
            let soon = settings.specialDays
                .map { ($0, $0.daysUntil()) }
                .filter { $0.1 >= 1 && $0.1 <= 7 }
                .sorted { $0.1 < $1.1 }
            for (day, days) in soon {
                let when = days == 1 ? "tomorrow" : "in \(days) days"
                menu.addItem(note("\(day.kind.emoji) \(day.shortTitle) \(when)", symbol: "calendar"))
            }
            if !soon.isEmpty, today.isEmpty { menu.addItem(.separator()) }
        }

        if prefs.showCountdown, prefs.countdownTo != .specialDays, let line = countdownLine(conditions.daysToChristmas) {
            menu.addItem(note(line, symbol: "gift"))
            menu.addItem(.separator())
        }

        let lightsItem = toggle("Lights", on: settings.menuBarEnabled, #selector(toggleLights))
        lightsItem.image = symbol("lightbulb")
        if prefs.hotKeys {
            lightsItem.keyEquivalent = "l"
            lightsItem.keyEquivalentModifierMask = [.control, .option]
        }
        menu.addItem(lightsItem)
        if settings.menuBarEnabled, let scheduleNote = conditions.scheduleNote {
            menu.addItem(note(scheduleNote, symbol: "moon.zzz"))
        }
        let effectItem = toggle(theme.particles.menuTitle, on: settings.snowEnabled, #selector(toggleEffect))
        effectItem.image = symbol(Self.symbolName(for: theme.particles))
        if prefs.hotKeys {
            effectItem.keyEquivalent = "s"
            effectItem.keyEquivalentModifierMask = [.control, .option]
        }
        menu.addItem(effectItem)
        if !settings.snowEnabled, prefs.snowFollowsWeather, theme.particles == .snow, !conditions.weatherSummary.isEmpty {
            menu.addItem(note(conditions.weatherSummary, symbol: "cloud.snow"))
        }

        if let until = prefs.pausedUntil, settings.isPaused {
            let when = until == .distantFuture ? "Paused" : "Paused until \(Self.timeText(until))"
            menu.addItem(note(when, symbol: "pause.circle"))
            let resume = NSMenuItem(title: "Resume", action: #selector(resumeAll), keyEquivalent: "")
            resume.target = self
            resume.image = symbol("play.fill")
            menu.addItem(resume)
        } else {
            let pauses = NSMenu()
            for (title, minutes) in [("For 30 Minutes", 30), ("For 1 Hour", 60), ("For 2 Hours", 120)] {
                let i = NSMenuItem(title: title, action: #selector(pauseFor(_:)), keyEquivalent: "")
                i.target = self
                i.tag = minutes
                pauses.addItem(i)
            }
            let tomorrow = NSMenuItem(title: "Until Tomorrow Morning", action: #selector(pauseUntilTomorrow), keyEquivalent: "")
            tomorrow.target = self
            pauses.addItem(tomorrow)
            let forever = NSMenuItem(title: "Until I Resume", action: #selector(pauseFor(_:)), keyEquivalent: "")
            forever.target = self
            forever.tag = 0
            pauses.addItem(forever)
            let pauseItem = NSMenuItem(title: "Pause", action: nil, keyEquivalent: "")
            pauseItem.submenu = pauses
            pauseItem.image = symbol("pause")
            menu.addItem(pauseItem)
        }

        let focus = FocusTimer.shared
        if focus.isRunning {
            menu.addItem(note("Focus: \(FocusTimer.leftText(focus.minutesLeft))", symbol: "timer"))
            let stop = NSMenuItem(title: "Stop Focus Timer", action: #selector(stopFocus), keyEquivalent: "")
            stop.target = self
            stop.image = symbol("stop.circle")
            menu.addItem(stop)
        } else {
            let lengths = NSMenu()
            for minutes in FocusTimer.lengths {
                let i = NSMenuItem(title: FocusTimer.title(minutes), action: #selector(startFocus(_:)), keyEquivalent: "")
                i.target = self
                i.tag = minutes
                lengths.addItem(i)
            }
            let focusItem = NSMenuItem(title: "Focus Timer", action: nil, keyEquivalent: "")
            focusItem.submenu = lengths
            focusItem.image = symbol("timer")
            menu.addItem(focusItem)
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: "Style"))

        let themes = NSMenu()
        for t in Theme.allCases {
            let i = NSMenuItem(title: t.title, action: #selector(pickTheme(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = t.rawValue
            i.state = !prefs.autoTheme && prefs.theme == t ? .on : .off
            themes.addItem(i)
        }
        themes.addItem(.separator())
        let auto = NSMenuItem(title: "Change with the Calendar", action: #selector(toggleAutoTheme), keyEquivalent: "")
        auto.target = self
        auto.state = prefs.autoTheme ? .on : .off
        themes.addItem(auto)
        let themeItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        themeItem.submenu = themes
        themeItem.image = symbol("paintpalette")
        menu.addItem(themeItem)

        let patterns = NSMenu()
        for p in LightPattern.allCases {
            let i = NSMenuItem(title: p.title, action: #selector(pickPattern(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = p.rawValue
            i.state = settings.menuBar.pattern == p ? .on : .off
            patterns.addItem(i)
        }
        let patternItem = NSMenuItem(title: "Pattern", action: nil, keyEquivalent: "")
        patternItem.submenu = patterns
        patternItem.image = symbol("waveform.path")
        menu.addItem(patternItem)

        let palettes = NSMenu()
        for p in Palette.allCases {
            let i = NSMenuItem(title: p.title, action: #selector(pickPalette(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = p.rawValue
            i.state = settings.menuBar.palette == p ? .on : .off
            i.image = PaletteSwatch.image(settings.colors(for: p))
            palettes.addItem(i)
        }
        let paletteItem = NSMenuItem(title: "Colours", action: nil, keyEquivalent: "")
        paletteItem.submenu = palettes
        paletteItem.image = symbol("swatchpalette")
        menu.addItem(paletteItem)

        let bulbs = NSMenu()
        for b in BulbStyle.allCases {
            let i = NSMenuItem(title: b.title, action: #selector(pickBulb(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = b.rawValue
            i.state = settings.menuBar.bulbStyle == b ? .on : .off
            bulbs.addItem(i)
        }
        let bulbItem = NSMenuItem(title: "Bulbs", action: nil, keyEquivalent: "")
        bulbItem.submenu = bulbs
        bulbItem.image = symbol("lightbulb.2")
        menu.addItem(bulbItem)

        menu.addItem(.separator())

        // Presents from the paired Mac: waiting for their day, or ready to open.
        let box = GiftBox.shared
        if let present = box.due {
            let who = present.name.trimmingCharacters(in: .whitespaces)
            let open = NSMenuItem(title: who.isEmpty ? "Open Your Present 🎁" : "Open Your Present from \(who) 🎁",
                                  action: #selector(openPresent), keyEquivalent: "")
            open.target = self
            open.image = symbol("gift.fill")
            menu.addItem(open)
        }
        for present in box.waiting {
            let who = present.name.trimmingCharacters(in: .whitespaces)
            let from = who.isEmpty ? "A present" : "A present from \(who)"
            menu.addItem(note("\(from) · \(GiftBox.whenText(present.opens ?? Date()))", symbol: "gift"))
        }

        if prefs.twinkleCode != nil {
            let send = NSMenuItem(title: "Send a Twinkle ♥", action: #selector(sendTwinkle), keyEquivalent: "")
            send.target = self
            send.image = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil)
            menu.addItem(send)

            let more = NSMenu()
            let options: [(String, String, Selector)] = [
                ("Note…", "text.bubble", #selector(sendNote)),
                ("Party…", "party.popper", #selector(sendParty)),
                ("Goodnight 🌙", "moon.stars", #selector(sendGoodnight)),
                ("Present…", "gift", #selector(sendPresent)),
            ]
            for (title, image, action) in options {
                let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
                i.target = self
                i.image = symbol(image)
                more.addItem(i)
            }
            let moreItem = NSMenuItem(title: "Send Something Else", action: nil, keyEquivalent: "")
            moreItem.submenu = more
            moreItem.image = symbol("paperplane")
            menu.addItem(moreItem)
            menu.addItem(.separator())
        } else if box.due != nil || !box.waiting.isEmpty {
            menu.addItem(.separator())
        }

        let midnight = NSMenuItem(title: "Preview the New Year Show", action: #selector(previewNewYear), keyEquivalent: "")
        midnight.target = self
        midnight.image = symbol("fireworks")
        if Calendar.current.component(.month, from: Date()) == 12 { menu.addItem(midnight) }

        let updates = Updater.shared
        let checkItem = NSMenuItem(title: updates.busy ? "Checking for Updates…" : "Check for Updates…",
                                   action: #selector(checkForUpdates), keyEquivalent: "")
        checkItem.target = self
        checkItem.isEnabled = !updates.busy
        checkItem.image = symbol("arrow.triangle.2.circlepath")
        menu.addItem(checkItem)

        let newsItem = NSMenuItem(title: "What's New…", action: #selector(showWhatsNew), keyEquivalent: "")
        newsItem.target = self
        newsItem.image = symbol("sparkles")
        menu.addItem(newsItem)

        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        prefsItem.target = self
        prefsItem.image = symbol("gearshape")
        menu.addItem(prefsItem)

        let quit = NSMenuItem(title: "Quit Twinkle", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        quit.image = symbol("power")
        menu.addItem(quit)
    }

    private func countdownLine(_ days: Int) -> String? {
        switch days {
        case 0: return "Merry Christmas!"
        case 1: return "Christmas Eve: 1 sleep to go"
        case 2...55: return "\(days) sleeps until Christmas"
        default: return nil
        }
    }

    private func toggle(_ title: String, on: Bool, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        i.state = on ? .on : .off
        return i
    }

    /// Menu icons, as macOS 26 menus use them.
    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    private static func symbolName(for kind: ParticleKind) -> String {
        switch kind {
        case .snow: return "snowflake"
        case .leaves: return "leaf"
        case .hearts: return "heart"
        case .fireworks: return "sparkles"
        }
    }

    private func note(_ title: String, symbol: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return i
    }

    @objc private func toggleLights() { settings.menuBarEnabled.toggle() }
    @objc private func toggleEffect() { settings.snowEnabled.toggle() }
    @objc private func toggleAutoTheme() {
        settings.prefs.autoTheme.toggle()
        if settings.prefs.autoTheme {
            settings.menuBar.palette = settings.currentTheme.palette
            settings.menuBar.bulbStyle = settings.currentTheme.bulbStyle
        }
    }
    @objc private func showSettings() { openSettings() }
    @objc private func showUpdate() { Updater.shared.offer() }
    @objc private func pauseFor(_ sender: NSMenuItem) { settings.pause(minutes: sender.tag > 0 ? sender.tag : nil) }
    @objc private func pauseUntilTomorrow() { settings.pauseUntilTomorrow() }
    @objc private func resumeAll() { settings.resume() }
    @objc private func startFocus(_ sender: NSMenuItem) { FocusTimer.shared.start(minutes: sender.tag) }
    @objc private func stopFocus() { FocusTimer.shared.stop() }
    @objc private func celebrateAgain() {
        let banner = settings.specialDaysToday.map { $0.banner() }.joined(separator: "  ·  ")
        NotificationCenter.default.post(name: .twinkleCelebrate, object: banner)
    }

    private static func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
        f.doesRelativeDateFormatting = true
        return f.string(from: date)
    }
    @objc private func checkForUpdates() { Updater.shared.checkNow(report: true) }
    @objc private func showWhatsNew() {
        WhatsNewWindow.shared.show(WhatsNewModel(kind: .current, version: Updater.shared.currentVersion,
                                                 notes: ReleaseNotes.bundled()))
    }
    @objc private func sendNote() { Compose.note() }
    @objc private func sendParty() { Compose.party() }
    @objc private func sendGoodnight() { TwinkleLink.shared.send(.goodnight, text: nil) }
    @objc private func sendPresent() { Compose.present() }
    @objc private func openPresent() { GiftBox.shared.openDue() }

    @objc private func sendTwinkle() {
        TwinkleLink.shared.send(name: settings.prefs.senderName)
    }
    @objc private func previewNewYear() { NotificationCenter.default.post(name: .twinklePreviewNewYear, object: nil) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func pickTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let t = Theme(rawValue: raw) else { return }
        settings.applyTheme(t)
    }

    @objc private func pickPattern(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let p = LightPattern(rawValue: raw) else { return }
        settings.setPatternEverywhere(p)
    }

    @objc private func pickPalette(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let p = Palette(rawValue: raw) else { return }
        settings.setPaletteEverywhere(p)
    }

    @objc private func pickBulb(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let b = BulbStyle(rawValue: raw) else { return }
        settings.menuBar.bulbStyle = b
    }
}

/// A little string of three bulbs, drawn as a template image so it adapts to light/dark menu bars.
enum StatusIcon {
    /// With no colours: a plain template icon. With colours: bulbs in those colours at the given brightness.
    static func make(colours: [NSColor]? = nil, levels: [CGFloat] = [1, 1, 1]) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let wire = colours == nil ? NSColor.black : NSColor.labelColor
            ctx.setStrokeColor(wire.cgColor)
            ctx.setFillColor(wire.cgColor)

            ctx.setLineWidth(1.2)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: 1, y: 15))
            ctx.addCurve(to: CGPoint(x: 17, y: 15),
                         control1: CGPoint(x: 6, y: 10.5), control2: CGPoint(x: 12, y: 10.5))
            ctx.strokePath()

            let bulbs: [(CGFloat, CGFloat, CGFloat)] = [(4.4, 12.7, -0.3), (9.0, 11.6, 0.0), (13.6, 12.7, 0.3)]
            for (i, bulb) in bulbs.enumerated() {
                ctx.saveGState()
                ctx.translateBy(x: bulb.0, y: bulb.1)
                ctx.rotate(by: bulb.2)
                ctx.setFillColor(wire.cgColor)
                ctx.fill(CGRect(x: -1, y: -1.8, width: 2, height: 1.8))
                if let colours {
                    let level = i < levels.count ? levels[i] : 1
                    let c = colours[i % colours.count]
                    ctx.setFillColor(c.withAlphaComponent(0.35 + 0.65 * level).cgColor)
                }
                ctx.fillEllipse(in: CGRect(x: -1.75, y: -7.0, width: 3.5, height: 5.4))
                ctx.restoreGState()
            }
            return true
        }
        image.isTemplate = colours == nil
        image.accessibilityDescription = "Twinkle"
        return image
    }
}

/// Colour dots for the palette menu.
enum PaletteSwatch {
    static func image(_ colors: [NSColor]) -> NSImage {
        let shown = Array(colors.prefix(5))
        let d: CGFloat = 8, gap: CGFloat = 2
        let width = CGFloat(shown.count) * d + CGFloat(max(0, shown.count - 1)) * gap
        return NSImage(size: NSSize(width: max(width, d), height: d), flipped: false) { _ in
            for (i, c) in shown.enumerated() {
                c.setFill()
                NSBezierPath(ovalIn: CGRect(x: CGFloat(i) * (d + gap), y: 0, width: d, height: d)).fill()
            }
            return true
        }
    }
}
