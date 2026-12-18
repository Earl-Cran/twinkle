import AppIntents

// Actions for the Shortcuts app, Siri and Spotlight.
//
// Note: the build runs Apple's appintentsmetadataprocessor (see build.sh) so Shortcuts can find
// these. Titles and options must stay as plain literals for that tool to read them.

// MARK: - Choices

enum OnOffToggle: String, AppEnum {
    case on, off, toggle

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "On or Off"
    static var caseDisplayRepresentations: [OnOffToggle: DisplayRepresentation] = [
        .on: "On",
        .off: "Off",
        .toggle: "Toggle",
    ]

    func apply(to current: Bool) -> Bool {
        switch self {
        case .on: return true
        case .off: return false
        case .toggle: return !current
        }
    }
}

enum PauseLength: String, AppEnum {
    case thirtyMinutes, oneHour, twoHours, tomorrowMorning, untilResumed

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "How Long"
    static var caseDisplayRepresentations: [PauseLength: DisplayRepresentation] = [
        .thirtyMinutes: "30 minutes",
        .oneHour: "1 hour",
        .twoHours: "2 hours",
        .tomorrowMorning: "Until tomorrow morning",
        .untilResumed: "Until resumed",
    ]
}

extension Theme: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Theme"
    static var caseDisplayRepresentations: [Theme: DisplayRepresentation] = [
        .christmas: "Christmas",
        .halloween: "Halloween",
        .newYear: "New Year's Eve",
        .hanukkah: "Hanukkah",
        .diwali: "Diwali",
        .valentines: "Valentine's Day",
    ]
}

extension Palette: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Colours"
    static var caseDisplayRepresentations: [Palette: DisplayRepresentation] = [
        .classic: "Classic",
        .warmWhite: "Warm White",
        .coolWhite: "Cool White",
        .candyCane: "Candy Cane",
        .frost: "Frost",
        .retro: "Retro",
        .evergreen: "Evergreen",
        .halloween: "Pumpkin",
        .champagne: "Champagne",
        .hanukkah: "Blue & Silver",
        .diwali: "Marigold",
        .valentines: "Sweetheart",
        .custom: "Custom",
    ]
}

extension LightPattern: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Pattern"
    static var caseDisplayRepresentations: [LightPattern: DisplayRepresentation] = [
        .steady: "Steady",
        .twinkle: "Twinkle",
        .chase: "Chase",
        .alternate: "Alternate",
        .breathe: "Slow Fade",
        .wave: "Wave",
        .sparkle: "Sparkle",
    ]
}

extension BulbStyle: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Bulbs"
    static var caseDisplayRepresentations: [BulbStyle: DisplayRepresentation] = [
        .classic: "Classic",
        .fairy: "Fairy Lights",
        .festoon: "Festoon",
        .icicle: "Icicles",
        .star: "Stars",
        .heart: "Hearts",
        .snowflake: "Snowflakes",
        .pumpkin: "Pumpkins",
        .starOfDavid: "Stars of David",
        .year: "New Year",
        .clover: "Four-Leaf Clovers",
        .egg: "Easter Eggs",
        .ghost: "Ghosts",
        .cocktail: "Cocktails",
    ]
}

// MARK: - Actions

struct SetLightsIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Lights On or Off"
    static var description = IntentDescription("Switches Twinkle's lights along the top of the screen.")

    @Parameter(title: "Lights", default: .toggle)
    var state: OnOffToggle

    static var parameterSummary: some ParameterSummary {
        Summary("Turn Twinkle's lights \(\.$state)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let settings = AppSettings.shared
        settings.menuBarEnabled = state.apply(to: settings.menuBarEnabled)
        return .result()
    }
}

struct SetEffectIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Snow On or Off"
    static var description = IntentDescription("Switches what's falling: snow, or the theme's leaves, hearts or fireworks.")

    @Parameter(title: "Snow", default: .toggle)
    var state: OnOffToggle

    static var parameterSummary: some ParameterSummary {
        Summary("Turn Twinkle's snow \(\.$state)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let settings = AppSettings.shared
        settings.snowEnabled = state.apply(to: settings.snowEnabled)
        return .result()
    }
}

struct SetThemeIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Theme"
    static var description = IntentDescription("Changes Twinkle's theme, which sets the colours, bulbs and what falls.")

    @Parameter(title: "Theme")
    var theme: Theme

    static var parameterSummary: some ParameterSummary {
        Summary("Set Twinkle's theme to \(\.$theme)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppSettings.shared.applyTheme(theme)
        return .result()
    }
}

struct SetColoursIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Light Colours"
    static var description = IntentDescription("Changes the colours of Twinkle's lights.")

    @Parameter(title: "Colours")
    var palette: Palette

    static var parameterSummary: some ParameterSummary {
        Summary("Set Twinkle's lights to \(\.$palette)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppSettings.shared.setPaletteEverywhere(palette)
        return .result()
    }
}

struct SetPatternIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Light Pattern"
    static var description = IntentDescription("Changes how Twinkle's lights blink.")

    @Parameter(title: "Pattern")
    var pattern: LightPattern

    static var parameterSummary: some ParameterSummary {
        Summary("Make Twinkle's lights \(\.$pattern)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppSettings.shared.setPatternEverywhere(pattern)
        return .result()
    }
}

struct SetBulbsIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Bulbs"
    static var description = IntentDescription("Changes the shape of Twinkle's bulbs.")

    @Parameter(title: "Bulbs")
    var bulbs: BulbStyle

    static var parameterSummary: some ParameterSummary {
        Summary("Use \(\.$bulbs) bulbs in Twinkle")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppSettings.shared.menuBar.bulbStyle = bulbs
        return .result()
    }
}

struct PauseTwinkleIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause Twinkle"
    static var description = IntentDescription("Hides the lights and snow for a while, for a presentation or a call.")

    @Parameter(title: "How Long", default: .oneHour)
    var length: PauseLength

    static var parameterSummary: some ParameterSummary {
        Summary("Pause Twinkle for \(\.$length)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let settings = AppSettings.shared
        switch length {
        case .thirtyMinutes: settings.pause(minutes: 30)
        case .oneHour: settings.pause(minutes: 60)
        case .twoHours: settings.pause(minutes: 120)
        case .tomorrowMorning: settings.pauseUntilTomorrow()
        case .untilResumed: settings.pause(minutes: nil)
        }
        return .result()
    }
}

struct ResumeTwinkleIntent: AppIntent {
    static var title: LocalizedStringResource = "Resume Twinkle"
    static var description = IntentDescription("Brings the lights and snow back after a pause.")

    @MainActor
    func perform() async throws -> some IntentResult {
        AppSettings.shared.resume()
        return .result()
    }
}

struct SendTwinkleIntent: AppIntent {
    static var title: LocalizedStringResource = "Send a Twinkle"
    static var description = IntentDescription("Sends a shower of hearts to the paired Mac.")

    @MainActor
    func perform() async throws -> some IntentResult {
        TwinkleLink.shared.send(name: AppSettings.shared.prefs.senderName)
        return .result()
    }
}

struct StartFocusTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Focus Timer"
    static var description = IntentDescription("Starts a focus timer: Twinkle's bulbs go out one by one as it runs down.")

    @Parameter(title: "Minutes", default: 25)
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Start a \(\.$minutes)-minute focus timer in Twinkle")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        FocusTimer.shared.start(minutes: minutes)
        return .result()
    }
}

struct StopFocusTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop Focus Timer"
    static var description = IntentDescription("Stops Twinkle's focus timer and lights every bulb again.")

    @MainActor
    func perform() async throws -> some IntentResult {
        FocusTimer.shared.stop()
        return .result()
    }
}

// MARK: - Ready-made shortcuts (no setting up needed; Siri and Spotlight know these)

struct TwinkleShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SetLightsIntent(),
                    phrases: ["Toggle \(.applicationName) lights", "Switch \(.applicationName) lights"],
                    shortTitle: "Lights", systemImageName: "lightbulb")
        AppShortcut(intent: SetEffectIntent(),
                    phrases: ["Toggle \(.applicationName) snow", "Make it snow with \(.applicationName)"],
                    shortTitle: "Snow", systemImageName: "snowflake")
        AppShortcut(intent: SetThemeIntent(),
                    phrases: ["Set \(.applicationName) theme to \(\.$theme)", "Change \(.applicationName) theme"],
                    shortTitle: "Theme", systemImageName: "paintpalette")
        AppShortcut(intent: PauseTwinkleIntent(),
                    phrases: ["Pause \(.applicationName)"],
                    shortTitle: "Pause", systemImageName: "pause")
        AppShortcut(intent: StartFocusTimerIntent(),
                    phrases: ["Start a \(.applicationName) focus timer", "Focus with \(.applicationName)"],
                    shortTitle: "Focus Timer", systemImageName: "timer")
        AppShortcut(intent: SendTwinkleIntent(),
                    phrases: ["Send a twinkle with \(.applicationName)", "Send a \(.applicationName)"],
                    shortTitle: "Send a Twinkle", systemImageName: "heart.fill")
    }
}
