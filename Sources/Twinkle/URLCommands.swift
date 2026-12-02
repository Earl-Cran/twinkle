import Foundation

/// `twinkle://` links, so the lights can be driven from Shortcuts, calendar alerts, scripts, etc.
///
///   twinkle://menubar/on | off | toggle
///   twinkle://snow/on | off | toggle
///   twinkle://all/on | off            (same as menubar)
///   twinkle://pattern/<steady|twinkle|chase|alternate|breathe|wave|sparkle>
///   twinkle://colours/<classic|warmWhite|coolWhite|candyCane|frost|retro|evergreen|halloween|champagne|hanukkah|diwali|valentines|custom>
///   twinkle://theme/<christmas|halloween|newYear|hanukkah|diwali|valentines|auto>
///   twinkle://bulbs/<classic|fairy|festoon|icicle|star|heart|snowflake|pumpkin|starOfDavid|year>
///   twinkle://pause/<minutes|tomorrow|forever>   twinkle://resume
///   twinkle://newyear/preview
///   twinkle://update
///   twinkle://send                    (send a twinkle to the paired Mac)
///   twinkle://focus/<minutes|stop>    (start or stop a focus timer)
///   twinkle://settings
@MainActor
enum URLCommands {
    static let examples = [
        "twinkle://snow/toggle",
        "twinkle://all/off",
        "twinkle://pattern/chase",
        "twinkle://colours/warmWhite",
        "twinkle://theme/halloween",
        "twinkle://focus/25",
    ]

    static func handle(_ url: URL, settings: AppSettings, openSettings: () -> Void) {
        guard url.scheme?.lowercased() == "twinkle", let target = url.host?.lowercased() else { return }
        let arg = url.pathComponents.dropFirst().first ?? "toggle"

        func flag(_ current: Bool) -> Bool {
            switch arg.lowercased() {
            case "on", "true", "1", "start": return true
            case "off", "false", "0", "stop": return false
            default: return !current
            }
        }

        switch target {
        case "menubar":
            settings.menuBarEnabled = flag(settings.menuBarEnabled)
        case "snow":
            settings.snowEnabled = flag(settings.snowEnabled)
        case "all", "lights":
            settings.menuBarEnabled = flag(settings.menuBarEnabled)
        case "pattern":
            if let p = LightPattern.allCases.first(where: { $0.rawValue.lowercased() == arg.lowercased() }) {
                settings.setPatternEverywhere(p)
            }
        case "colours", "colors", "palette":
            if let p = Palette.allCases.first(where: { $0.rawValue.lowercased() == arg.lowercased() }) {
                settings.setPaletteEverywhere(p)
            }
        case "theme":
            if arg.lowercased() == "auto" {
                settings.prefs.autoTheme = true
                settings.menuBar.palette = settings.currentTheme.palette
                settings.menuBar.bulbStyle = settings.currentTheme.bulbStyle
            } else if let t = Theme.allCases.first(where: { $0.rawValue.lowercased() == arg.lowercased() }) {
                settings.applyTheme(t)
            }
        case "bulbs":
            if let b = BulbStyle.allCases.first(where: { $0.rawValue.lowercased() == arg.lowercased() }) {
                settings.menuBar.bulbStyle = b
            }
        case "effects", "fireworks", "leaves", "hearts":
            settings.snowEnabled = flag(settings.snowEnabled)
        case "pause":
            switch arg.lowercased() {
            case "off", "stop", "resume": settings.resume()
            case "tomorrow", "morning": settings.pauseUntilTomorrow()
            case "toggle": if settings.isPaused { settings.resume() } else { settings.pause(minutes: 60) }
            default:
                if let minutes = Int(arg), minutes > 0 { settings.pause(minutes: minutes) } else { settings.pause(minutes: nil) }
            }
        case "resume":
            settings.resume()
        case "newyear":
            NotificationCenter.default.post(name: .twinklePreviewNewYear, object: nil)
        case "send", "twinkle":
            TwinkleLink.shared.send(name: settings.prefs.senderName)
        case "focus", "timer":
            switch arg.lowercased() {
            case "stop", "off", "cancel": FocusTimer.shared.stop()
            default: FocusTimer.shared.start(minutes: Int(arg) ?? 25)
            }
        case "update":
            Updater.shared.checkNow()
        case "settings", "preferences":
            openSettings()
        default:
            break
        }
    }
}
