import AppKit
import Combine
import SwiftUI

// MARK: - Patterns

enum LightPattern: String, CaseIterable, Codable, Identifiable, Sendable {
    case steady, twinkle, chase, alternate, breathe, wave, sparkle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .steady: return "Steady"
        case .twinkle: return "Twinkle"
        case .chase: return "Chase"
        case .alternate: return "Alternate"
        case .breathe: return "Slow Fade"
        case .wave: return "Wave"
        case .sparkle: return "Sparkle"
        }
    }
}

// MARK: - Palettes

enum Palette: String, CaseIterable, Codable, Identifiable, Sendable {
    case classic, warmWhite, coolWhite, candyCane, frost, retro, evergreen
    case halloween, champagne, hanukkah, diwali, valentines
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Classic"
        case .warmWhite: return "Warm White"
        case .coolWhite: return "Cool White"
        case .candyCane: return "Candy Cane"
        case .frost: return "Frost"
        case .retro: return "Retro"
        case .evergreen: return "Evergreen"
        case .halloween: return "Pumpkin"
        case .champagne: return "Champagne"
        case .hanukkah: return "Blue & Silver"
        case .diwali: return "Marigold"
        case .valentines: return "Sweetheart"
        case .custom: return "Custom"
        }
    }

    /// Hex colours for each palette. `custom` is filled in from settings.
    var hexes: [String] {
        switch self {
        case .classic: return ["#FF2E2E", "#FFB21F", "#2BE35E", "#2F8CFF", "#FF4FD2"]
        case .warmWhite: return ["#FFD49A"]
        case .coolWhite: return ["#E4F1FF"]
        case .candyCane: return ["#FF2B3A", "#FFF6F0"]
        case .frost: return ["#8ED9FF", "#F2FAFF", "#B9A8FF"]
        case .retro: return ["#FF7A1A", "#18D6C6", "#FF3355", "#FFD21F", "#3D7BFF"]
        case .evergreen: return ["#2BE35E", "#FFC53D", "#FF2E2E"]
        case .halloween: return ["#FF7A00", "#A23BFF", "#7CFF3A"]
        case .champagne: return ["#FFD27A", "#F4F1E8", "#D9B26A"]
        case .hanukkah: return ["#2F6BFF", "#F2F6FF", "#8FB8FF"]
        case .diwali: return ["#FFB000", "#FF6A00", "#FF2E8A", "#FFE08A"]
        case .valentines: return ["#FF2E5B", "#FF8FB3", "#FFF0F4"]
        case .custom: return []
        }
    }
}

// MARK: - Bulbs, themes and effects

enum BulbStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case classic, fairy, festoon, icicle, star, heart, snowflake, pumpkin, starOfDavid, year
    case clover, egg, ghost, cocktail

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Classic"
        case .fairy: return "Fairy Lights"
        case .festoon: return "Festoon"
        case .icicle: return "Icicles"
        case .star: return "Stars"
        case .heart: return "Hearts"
        case .snowflake: return "Snowflakes"
        case .pumpkin: return "Pumpkins"
        case .starOfDavid: return "Stars of David"
        case .year: return "New Year (\(BulbStyle.yearText))"
        case .clover: return "Four-Leaf Clovers"
        case .egg: return "Easter Eggs"
        case .ghost: return "Ghosts"
        case .cocktail: return "Cocktails"
        }
    }

    /// The year the "New Year" bulbs spell out: next year during December, otherwise this one.
    static var yearText: String {
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        return String((c.year ?? 2027) + ((c.month ?? 1) == 12 ? 1 : 0))
    }
}

/// What falls from the sky.
enum ParticleKind: String, Codable {
    case snow, leaves, hearts, fireworks

    var menuTitle: String {
        switch self {
        case .snow: return "Let It Snow"
        case .leaves: return "Falling Leaves"
        case .hearts: return "Falling Hearts"
        case .fireworks: return "Fireworks"
        }
    }

    var toggleTitle: String {
        switch self {
        case .snow: return "Let it snow"
        case .leaves: return "Falling leaves"
        case .hearts: return "Falling hearts"
        case .fireworks: return "Fireworks"
        }
    }
}

enum Theme: String, CaseIterable, Codable, Identifiable, Sendable {
    case christmas, halloween, newYear, hanukkah, diwali, valentines

    var id: String { rawValue }

    var title: String {
        switch self {
        case .christmas: return "Christmas"
        case .halloween: return "Halloween"
        case .newYear: return "New Year's Eve"
        case .hanukkah: return "Hanukkah"
        case .diwali: return "Diwali"
        case .valentines: return "Valentine's Day"
        }
    }

    var palette: Palette {
        switch self {
        case .christmas: return .classic
        case .halloween: return .halloween
        case .newYear: return .champagne
        case .hanukkah: return .hanukkah
        case .diwali: return .diwali
        case .valentines: return .valentines
        }
    }

    /// The bulbs that suit the theme; picking the theme puts these on the lights.
    var bulbStyle: BulbStyle {
        switch self {
        case .christmas: return .classic
        case .halloween: return .pumpkin
        case .newYear: return .year
        case .hanukkah: return .starOfDavid
        case .diwali: return .festoon
        case .valentines: return .heart
        }
    }

    var particles: ParticleKind {
        switch self {
        case .christmas, .hanukkah: return .snow
        case .halloween: return .leaves
        case .newYear, .diwali: return .fireworks
        case .valentines: return .hearts
        }
    }

    /// Fixed-date holidays only; Hanukkah and Diwali move each year, so they're picked by hand.
    static func forDate(_ date: Date) -> Theme {
        let c = Calendar.current.dateComponents([.month, .day], from: date)
        switch (c.month ?? 0, c.day ?? 0) {
        case (10, 15...31): return .halloween
        case (12, 31), (1, 1): return .newYear
        case (2, 7...14): return .valentines
        default: return .christmas
        }
    }
}

// MARK: - Styles

/// Everything that describes how one string of lights looks.
struct StrandStyle: Codable, Equatable {
    var bulbSize: Double
    var spacing: Double
    var cableThickness: Double
    var cableColorHex: String
    var palette: Palette
    var pattern: LightPattern
    var speed: Double
    var opacity: Double
    /// Distance between the points the cable is hooked to.
    var dropWidth: Double
    /// How far the cable sags between hooks.
    var dropHeight: Double
    var pushWithPointer: Bool
    var bulbStyle: BulbStyle = .classic

    static let menuBarDefault = StrandStyle(
        bulbSize: 13, spacing: 26, cableThickness: 1.5, cableColorHex: "#1E3B25",
        palette: .classic, pattern: .twinkle, speed: 1, opacity: 1,
        dropWidth: 170, dropHeight: 12, pushWithPointer: true
    )

    fileprivate enum CodingKeys: String, CodingKey {
        case bulbSize, spacing, cableThickness, cableColorHex, palette, pattern, speed, opacity
        case dropWidth, dropHeight, pushWithPointer, bulbStyle
    }
}

extension StrandStyle {
    // Tolerant decoding (in an extension so the memberwise initialiser survives).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StrandStyle.menuBarDefault
        self.init(
            bulbSize: try c.decodeIfPresent(Double.self, forKey: .bulbSize) ?? d.bulbSize,
            spacing: try c.decodeIfPresent(Double.self, forKey: .spacing) ?? d.spacing,
            cableThickness: try c.decodeIfPresent(Double.self, forKey: .cableThickness) ?? d.cableThickness,
            cableColorHex: try c.decodeIfPresent(String.self, forKey: .cableColorHex) ?? d.cableColorHex,
            palette: (try? c.decodeIfPresent(Palette.self, forKey: .palette)) ?? d.palette,
            pattern: (try? c.decodeIfPresent(LightPattern.self, forKey: .pattern)) ?? d.pattern,
            speed: try c.decodeIfPresent(Double.self, forKey: .speed) ?? d.speed,
            opacity: try c.decodeIfPresent(Double.self, forKey: .opacity) ?? d.opacity,
            dropWidth: try c.decodeIfPresent(Double.self, forKey: .dropWidth) ?? d.dropWidth,
            dropHeight: try c.decodeIfPresent(Double.self, forKey: .dropHeight) ?? d.dropHeight,
            pushWithPointer: try c.decodeIfPresent(Bool.self, forKey: .pushWithPointer) ?? d.pushWithPointer,
            bulbStyle: (try? c.decodeIfPresent(BulbStyle.self, forKey: .bulbStyle)) ?? d.bulbStyle
        )
    }
}

/// How snowflakes are drawn.
enum FlakeShape: String, CaseIterable, Codable, Identifiable {
    case soft, crystal, star, plate, mixed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .soft: return "Soft"
        case .crystal: return "Crystals"
        case .star: return "Stars"
        case .plate: return "Plates"
        case .mixed: return "Mixed"
        }
    }

    /// The share of flakes drawn as a shape; the rest are small soft dots, for depth.
    var shapedShare: Double { self == .soft ? 0.14 : 0.6 }
}

struct SnowStyle: Codable, Equatable {
    var amount: Double = 0.5        // 0.05 ... 1
    var flakeSize: Double = 1.0     // 0.5 ... 2
    var speed: Double = 1.0         // 0.3 ... 2.5
    var wind: Double = 0.0          // -1 ... 1
    var interactsWithPointer: Bool = true
    var settlesOnWindows: Bool = true
    var drift: Double = 14          // deepest snow on a window, pt (4 ... 30)
    var groundSnow: Bool = true
    var groundDepth: Double = 36    // deepest snow along the bottom of the screen, pt (10 ... 80)
    var gusts: Bool = true
    var robin: Bool = true
    var snowman: Bool = true
    var flakeShape: FlakeShape = .soft
    /// Snow in the lights' colours.
    var colourful: Bool = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case amount, flakeSize, speed, wind, interactsWithPointer, settlesOnWindows, drift
        case groundSnow, groundDepth, gusts, robin, snowman, flakeShape, colourful
    }

    // Tolerant decoding, so settings saved by older versions keep their values.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SnowStyle()
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? d.amount
        flakeSize = try c.decodeIfPresent(Double.self, forKey: .flakeSize) ?? d.flakeSize
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? d.speed
        wind = try c.decodeIfPresent(Double.self, forKey: .wind) ?? d.wind
        interactsWithPointer = try c.decodeIfPresent(Bool.self, forKey: .interactsWithPointer) ?? d.interactsWithPointer
        settlesOnWindows = try c.decodeIfPresent(Bool.self, forKey: .settlesOnWindows) ?? d.settlesOnWindows
        drift = try c.decodeIfPresent(Double.self, forKey: .drift) ?? d.drift
        groundSnow = try c.decodeIfPresent(Bool.self, forKey: .groundSnow) ?? d.groundSnow
        groundDepth = try c.decodeIfPresent(Double.self, forKey: .groundDepth) ?? d.groundDepth
        gusts = try c.decodeIfPresent(Bool.self, forKey: .gusts) ?? d.gusts
        robin = try c.decodeIfPresent(Bool.self, forKey: .robin) ?? d.robin
        snowman = try c.decodeIfPresent(Bool.self, forKey: .snowman) ?? d.snowman
        flakeShape = (try? c.decodeIfPresent(FlakeShape.self, forKey: .flakeShape)) ?? d.flakeShape
        colourful = try c.decodeIfPresent(Bool.self, forKey: .colourful) ?? d.colourful
    }
}

/// A birthday, anniversary or other date to celebrate. Kept on this Mac only: never sent anywhere.
struct SpecialDay: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case birthday, anniversary, other
        var id: String { rawValue }
        var title: String {
            switch self {
            case .birthday: return "Birthday"
            case .anniversary: return "Anniversary"
            case .other: return "Other"
            }
        }
        var emoji: String {
            switch self {
            case .birthday: return "🎂"
            case .anniversary: return "💍"
            case .other: return "🎉"
            }
        }
    }

    var id = UUID()
    var name = ""
    var kind: Kind = .birthday
    var month = 1
    var day = 1
    /// The year it started, to say "30th"; optional.
    var year: Int?

    init() {
        let c = Calendar.current.dateComponents([.month, .day], from: Date())
        month = c.month ?? 1
        day = c.day ?? 1
    }

    private enum CodingKeys: String, CodingKey { case id, name, kind, month, day, year }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .birthday
        month = min(12, max(1, (try? c.decodeIfPresent(Int.self, forKey: .month)) ?? 1))
        day = min(31, max(1, (try? c.decodeIfPresent(Int.self, forKey: .day)) ?? 1))
        year = try? c.decodeIfPresent(Int.self, forKey: .year)
    }

    /// Whether it falls on this date. A 29 February date is kept on the 28th in other years.
    func isOn(_ date: Date, calendar cal: Calendar = .current) -> Bool {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        guard let m = c.month, let d = c.day, let y = c.year else { return false }
        if month == 2, day == 29, m == 2, d == 28 {
            let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
            return !leap
        }
        return m == month && d == day
    }

    /// "Happy 30th Birthday, Alex! 🎂"
    func banner(on date: Date = Date()) -> String {
        let who = name.trimmingCharacters(in: .whitespaces)
        var nth = ""
        if let year, let now = Calendar.current.dateComponents([.year], from: date).year, now > year {
            let f = NumberFormatter()
            f.numberStyle = .ordinal
            nth = (f.string(from: NSNumber(value: now - year)) ?? "") + " "
        }
        switch kind {
        case .birthday:
            return who.isEmpty ? "Happy \(nth)Birthday! 🎂" : "Happy \(nth)Birthday, \(who)! 🎂"
        case .anniversary:
            return who.isEmpty ? "Happy \(nth)Anniversary! 💍" : "Happy \(nth)Anniversary, \(who)! 💍"
        case .other:
            return who.isEmpty ? "It's a special day! 🎉" : "It's \(who)! 🎉"
        }
    }

    /// Whole days from `date` until the next time this day comes round (0 if it's today).
    func daysUntil(from date: Date = Date(), calendar cal: Calendar = .current) -> Int {
        let today = cal.startOfDay(for: date)
        for offset in 0...366 {
            if let d = cal.date(byAdding: .day, value: offset, to: today), isOn(d, calendar: cal) { return offset }
        }
        return 366
    }

    /// For the menu: "Alex's birthday".
    var shortTitle: String {
        let who = name.trimmingCharacters(in: .whitespaces)
        switch kind {
        case .birthday: return who.isEmpty ? "A birthday" : "\(who)'s birthday"
        case .anniversary: return who.isEmpty ? "An anniversary" : "\(who)'s anniversary"
        case .other: return who.isEmpty ? "A special day" : who
        }
    }
}

/// What the number beside the menu bar icon counts down to.
enum CountdownTarget: String, CaseIterable, Codable, Identifiable, Sendable {
    case christmas, specialDays, sooner

    var id: String { rawValue }

    var title: String {
        switch self {
        case .christmas: return "Christmas"
        case .specialDays: return "Birthdays and anniversaries"
        case .sooner: return "Whichever comes first"
        }
    }
}

/// A town picked for weather and sunset times.
struct Place: Codable, Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
}

/// Everything else: schedule, theme, little touches, privacy and power.
struct Prefs: Codable, Equatable {
    var hideFromCapture = true
    var showCountdown = true
    var scheduleSeason = false
    var scheduleEvenings = false
    /// -1 = at sunset, otherwise the hour (0–23) the lights come on.
    var eveningStart = -1
    /// The hour (0–23) the lights go off.
    var eveningEnd = 23
    var energySaver = true
    var dimAtNight = false
    var sparkleOnHour = true
    var theme: Theme = .christmas
    var autoTheme = false
    var snowFollowsWeather = false
    var place: Place?
    var newYearShow = true
    var hotKeys = true
    var colourfulIcon = true
    var autoUpdate = true
    /// Shared with the other Mac to send twinkles; nil until paired.
    var twinkleCode: String?
    var senderName = ""
    /// Get test versions before everyone else. Off unless switched on, on each Mac.
    var betaUpdates = false
    /// Lights and effects can sit behind app windows, on the desktop only.
    var lightsBehindWindows = false
    var effectsBehindWindows = false
    /// Hide everything while an app fills the screen (a film, a slideshow).
    var pauseInFullScreen = true
    /// Paused by hand until this time; `distantFuture` means until resumed.
    var pausedUntil: Date?
    /// Balloons and confetti on special days, and party colours on the lights all day.
    var celebrateSpecialDays = true
    var partyLights = true
    /// Hide everything while a camera is on (a video call).
    var pauseOnCalls = true
    /// Soft sounds for twinkles, celebrations and fireworks. Off unless switched on.
    var sounds = false
    /// A show on Christmas morning, and bats on Halloween night.
    var christmasMorning = true
    var halloweenBats = true
    /// Snow settles along the top of the Dock.
    var snowOnDock = true
    /// What the countdown beside the icon counts to.
    var countdownTo: CountdownTarget = .christmas
    /// Pulse the lights a few minutes before anything in the calendar starts. Needs Calendar access,
    /// so it's off unless switched on.
    var meetingWarning = false
    var meetingMinutes = 5
    /// Santa's sleigh crosses the screen now and then after dark on Christmas Eve.
    var santaSleigh = true
    /// A goodnight from the paired Mac fades the lights out and pauses Twinkle until 7am.
    var goodnightSleeps = true
    /// A second, smaller string of lights along the top of the Dock.
    var dockLights = false
    /// With a town set: frost creeps in from the corners while it's freezing there.
    var frostOnGlass = true
    /// With a town set: raindrops on the glass while it's raining there. Off unless chosen (it rains a lot).
    var rainOnGlass = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case hideFromCapture, showCountdown, scheduleSeason, scheduleEvenings, eveningStart, eveningEnd
        case energySaver, dimAtNight, sparkleOnHour, theme, autoTheme, snowFollowsWeather, place
        case newYearShow, hotKeys, colourfulIcon, autoUpdate
        case twinkleCode, senderName, betaUpdates
        case lightsBehindWindows, effectsBehindWindows, pauseInFullScreen, pausedUntil
        case celebrateSpecialDays, partyLights
        case pauseOnCalls, sounds, christmasMorning, halloweenBats, snowOnDock
        case countdownTo, meetingWarning, meetingMinutes
        case santaSleigh, goodnightSleeps, dockLights, frostOnGlass, rainOnGlass
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Prefs()
        hideFromCapture = try c.decodeIfPresent(Bool.self, forKey: .hideFromCapture) ?? d.hideFromCapture
        showCountdown = try c.decodeIfPresent(Bool.self, forKey: .showCountdown) ?? d.showCountdown
        scheduleSeason = try c.decodeIfPresent(Bool.self, forKey: .scheduleSeason) ?? d.scheduleSeason
        scheduleEvenings = try c.decodeIfPresent(Bool.self, forKey: .scheduleEvenings) ?? d.scheduleEvenings
        eveningStart = try c.decodeIfPresent(Int.self, forKey: .eveningStart) ?? d.eveningStart
        eveningEnd = try c.decodeIfPresent(Int.self, forKey: .eveningEnd) ?? d.eveningEnd
        energySaver = try c.decodeIfPresent(Bool.self, forKey: .energySaver) ?? d.energySaver
        dimAtNight = try c.decodeIfPresent(Bool.self, forKey: .dimAtNight) ?? d.dimAtNight
        sparkleOnHour = try c.decodeIfPresent(Bool.self, forKey: .sparkleOnHour) ?? d.sparkleOnHour
        theme = (try? c.decodeIfPresent(Theme.self, forKey: .theme)) ?? d.theme
        autoTheme = try c.decodeIfPresent(Bool.self, forKey: .autoTheme) ?? d.autoTheme
        snowFollowsWeather = try c.decodeIfPresent(Bool.self, forKey: .snowFollowsWeather) ?? d.snowFollowsWeather
        place = try? c.decodeIfPresent(Place.self, forKey: .place)
        newYearShow = try c.decodeIfPresent(Bool.self, forKey: .newYearShow) ?? d.newYearShow
        hotKeys = try c.decodeIfPresent(Bool.self, forKey: .hotKeys) ?? d.hotKeys
        colourfulIcon = try c.decodeIfPresent(Bool.self, forKey: .colourfulIcon) ?? d.colourfulIcon
        autoUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoUpdate) ?? d.autoUpdate
        twinkleCode = try? c.decodeIfPresent(String.self, forKey: .twinkleCode)
        senderName = try c.decodeIfPresent(String.self, forKey: .senderName) ?? d.senderName
        betaUpdates = try c.decodeIfPresent(Bool.self, forKey: .betaUpdates) ?? d.betaUpdates
        lightsBehindWindows = try c.decodeIfPresent(Bool.self, forKey: .lightsBehindWindows) ?? d.lightsBehindWindows
        effectsBehindWindows = try c.decodeIfPresent(Bool.self, forKey: .effectsBehindWindows) ?? d.effectsBehindWindows
        pauseInFullScreen = try c.decodeIfPresent(Bool.self, forKey: .pauseInFullScreen) ?? d.pauseInFullScreen
        pausedUntil = try? c.decodeIfPresent(Date.self, forKey: .pausedUntil)
        celebrateSpecialDays = try c.decodeIfPresent(Bool.self, forKey: .celebrateSpecialDays) ?? d.celebrateSpecialDays
        partyLights = try c.decodeIfPresent(Bool.self, forKey: .partyLights) ?? d.partyLights
        pauseOnCalls = try c.decodeIfPresent(Bool.self, forKey: .pauseOnCalls) ?? d.pauseOnCalls
        sounds = try c.decodeIfPresent(Bool.self, forKey: .sounds) ?? d.sounds
        christmasMorning = try c.decodeIfPresent(Bool.self, forKey: .christmasMorning) ?? d.christmasMorning
        halloweenBats = try c.decodeIfPresent(Bool.self, forKey: .halloweenBats) ?? d.halloweenBats
        snowOnDock = try c.decodeIfPresent(Bool.self, forKey: .snowOnDock) ?? d.snowOnDock
        countdownTo = (try? c.decodeIfPresent(CountdownTarget.self, forKey: .countdownTo)) ?? d.countdownTo
        meetingWarning = try c.decodeIfPresent(Bool.self, forKey: .meetingWarning) ?? d.meetingWarning
        meetingMinutes = min(30, max(1, try c.decodeIfPresent(Int.self, forKey: .meetingMinutes) ?? d.meetingMinutes))
        santaSleigh = try c.decodeIfPresent(Bool.self, forKey: .santaSleigh) ?? d.santaSleigh
        goodnightSleeps = try c.decodeIfPresent(Bool.self, forKey: .goodnightSleeps) ?? d.goodnightSleeps
        dockLights = try c.decodeIfPresent(Bool.self, forKey: .dockLights) ?? d.dockLights
        frostOnGlass = try c.decodeIfPresent(Bool.self, forKey: .frostOnGlass) ?? d.frostOnGlass
        rainOnGlass = try c.decodeIfPresent(Bool.self, forKey: .rainOnGlass) ?? d.rainOnGlass
    }
}

// MARK: - Settings store

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private enum Key {
        static let menuBarEnabled = "menuBarEnabled"
        static let snowEnabled = "snowEnabled"
        static let allDisplays = "allDisplays"
        static let menuBar = "menuBarStyle"
        static let snow = "snowStyle"
        static let customColors = "customColors"
        static let prefs = "prefs"
        static let specialDays = "specialDays"
    }

    private let defaults = UserDefaults.standard

    @Published var menuBarEnabled: Bool { didSet { defaults.set(menuBarEnabled, forKey: Key.menuBarEnabled) } }
    @Published var snowEnabled: Bool { didSet { defaults.set(snowEnabled, forKey: Key.snowEnabled) } }
    @Published var allDisplays: Bool { didSet { defaults.set(allDisplays, forKey: Key.allDisplays) } }
    @Published var menuBar: StrandStyle { didSet { save(menuBar, Key.menuBar) } }
    @Published var snow: SnowStyle { didSet { save(snow, Key.snow) } }
    @Published var customColorHexes: [String] { didSet { defaults.set(customColorHexes, forKey: Key.customColors) } }
    @Published var prefs: Prefs { didSet { save(prefs, Key.prefs) } }
    /// Stored on this Mac only.
    @Published var specialDays: [SpecialDay] { didSet { save(specialDays, Key.specialDays) } }

    /// Today's special days.
    var specialDaysToday: [SpecialDay] { specialDays.filter { $0.isOn(Date()) } }

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            Key.menuBarEnabled: true,
            Key.snowEnabled: false,
            Key.allDisplays: true,
        ])
        menuBarEnabled = d.bool(forKey: Key.menuBarEnabled)
        snowEnabled = d.bool(forKey: Key.snowEnabled)
        allDisplays = d.bool(forKey: Key.allDisplays)
        menuBar = Self.load(StrandStyle.self, Key.menuBar, from: d) ?? .menuBarDefault
        snow = Self.load(SnowStyle.self, Key.snow, from: d) ?? SnowStyle()
        let custom = d.stringArray(forKey: Key.customColors) ?? []
        customColorHexes = custom.count == 3 ? custom : ["#FF2E2E", "#FFD49A", "#2BE35E"]
        prefs = Self.load(Prefs.self, Key.prefs, from: d) ?? Prefs()
        specialDays = Self.load([SpecialDay].self, Key.specialDays, from: d) ?? []
    }

    /// Resolved bulb colours for a palette.
    func colors(for palette: Palette) -> [NSColor] {
        let hexes = palette == .custom ? customColorHexes : palette.hexes
        let colors = hexes.compactMap { NSColor(hex: $0) }
        return colors.isEmpty ? [.systemRed] : colors
    }

    /// Used by the menu and URL commands.
    func setPatternEverywhere(_ pattern: LightPattern) {
        menuBar.pattern = pattern
    }

    func setPaletteEverywhere(_ palette: Palette) {
        menuBar.palette = palette
    }

    /// Picks a theme by hand: its colours go on the lights and its effect replaces the snow.
    func applyTheme(_ theme: Theme) {
        prefs.theme = theme
        prefs.autoTheme = false
        menuBar.palette = theme.palette
        menuBar.bulbStyle = theme.bulbStyle
    }

    // MARK: Pausing

    var isPaused: Bool { (prefs.pausedUntil ?? .distantPast) > Date() }

    /// Pauses for some minutes, or until resumed when nil.
    func pause(minutes: Int?) {
        prefs.pausedUntil = minutes.map { Date().addingTimeInterval(Double($0) * 60) } ?? .distantFuture
    }

    /// Pauses until 7 o'clock tomorrow morning.
    func pauseUntilTomorrow() {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
        prefs.pausedUntil = cal.date(bySettingHour: 7, minute: 0, second: 0, of: tomorrow)
    }

    func resume() { prefs.pausedUntil = nil }

    /// The theme in force right now.
    var currentTheme: Theme {
        prefs.autoTheme ? Theme.forDate(Date()) : prefs.theme
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, from d: UserDefaults) -> T? {
        guard let data = d.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

// MARK: - Colour helpers

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
            green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255,
            alpha: 1
        )
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        let r = Int((c.redComponent * 255).rounded()).clamped(0, 255)
        let g = Int((c.greenComponent * 255).rounded()).clamped(0, 255)
        let b = Int((c.blueComponent * 255).rounded()).clamped(0, 255)
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    func mixed(with other: NSColor, _ fraction: CGFloat) -> NSColor {
        let a = usingColorSpace(.sRGB) ?? self
        let b = other.usingColorSpace(.sRGB) ?? other
        return a.blended(withFraction: fraction, of: b) ?? a
    }
}

extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), hi) }
}

extension Binding where Value == String {
    /// Bridges a stored hex string to a SwiftUI `Color` for `ColorPicker`.
    func asColor(fallback: NSColor = .systemRed) -> Binding<Color> {
        Binding<Color>(
            get: { Color(nsColor: NSColor(hex: wrappedValue) ?? fallback) },
            set: { wrappedValue = NSColor($0).hexString }
        )
    }
}
