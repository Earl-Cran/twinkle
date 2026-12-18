import AppKit
import Combine
import CoreMediaIO
import IOKit.ps

/// Things about the outside world that change what Twinkle shows:
/// the schedule, battery, the Christmas countdown, night-time, and the weather.
@MainActor
final class Conditions: NSObject, ObservableObject {
    static let shared = Conditions()

    @Published private(set) var scheduleActive = true
    /// e.g. "Lights come on at 16:03" while the schedule has them off.
    @Published private(set) var scheduleNote: String?
    @Published private(set) var powerSaving = false
    @Published private(set) var daysToChristmas = 0
    @Published private(set) var isNight = false
    /// Paused by hand (see AppSettings.pause).
    @Published private(set) var paused = false
    /// An app is filling a screen, so Twinkle steps aside.
    @Published private(set) var fullScreenApp = false
    /// A camera is in use (a video call), so Twinkle steps aside and stays quiet.
    @Published private(set) var cameraOn = false
    /// After sunset (or 16:00 until the sunset is known) and before 07:00.
    @Published private(set) var isDark = false

    /// Hide everything for now: a full-screen app or a video call.
    var steppingAside: Bool { fullScreenApp || cameraOn }
    @Published private(set) var sunset: Date?
    @Published private(set) var weatherSnowing = false
    @Published private(set) var weatherAmount: Double = 0.5
    @Published private(set) var weatherWind: Double = 0
    /// For frost and rain on the glass.
    @Published private(set) var weatherFreezing = false
    @Published private(set) var weatherRaining = false
    @Published private(set) var weatherSummary = ""

    /// Text in the settings' location box (not saved until a town is found).
    @Published var locationQuery = ""
    @Published private(set) var locationStatus = ""

    private var settings: AppSettings { AppSettings.shared }
    private var timer: Timer?
    /// When to next ask for the weather: 15 minutes after a success, sooner after a failure.
    private var nextWeatherAttempt = Date.distantPast
    private var weatherFailures = 0
    private var lastTheme: Theme?
    private var weatherTask: Task<Void, Never>?

    private override init() {
        super.init()
        locationQuery = AppSettings.shared.prefs.place?.name ?? ""
        timer = Timer.scheduledTimer(timeInterval: 20, target: self, selector: #selector(tick),
                                     userInfo: nil, repeats: true)
        timer?.tolerance = 5
        fullScreenTimer = Timer.scheduledTimer(timeInterval: 2, target: self, selector: #selector(checkFullScreen),
                                               userInfo: nil, repeats: true)
        fullScreenTimer?.tolerance = 0.5
        evaluate()
    }

    private var fullScreenTimer: Timer?

    @objc private func checkFullScreen() {
        let on = settings.prefs.pauseInFullScreen && Self.frontAppFillsAScreen()
        if on != fullScreenApp { fullScreenApp = on }
        let camera = settings.prefs.pauseOnCalls && Self.cameraInUse()
        if camera != cameraOn { cameraOn = camera }
    }

    /// True while any camera is being used by any app. Asks CoreMediaIO whether each video device is
    /// "running somewhere", which needs no permission and never touches the picture.
    static func cameraInUse() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == 0,
              size > 0 else { return false }
        let count = Int(size) / MemoryLayout<CMIOObjectID>.size
        var devices = [CMIOObjectID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil,
                                        size, &used, &devices) == 0 else { return false }
        for device in devices {
            var running = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var value: UInt32 = 0
            var got: UInt32 = 0
            if CMIOObjectGetPropertyData(device, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &value) == 0,
               value != 0 {
                return true
            }
        }
        return false
    }

    /// True when the app in front has a window covering a whole display: a full-screen film,
    /// game or slideshow. Uses window positions only, which needs no permission.
    static func frontAppFillsAScreen() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first
        else { return false }
        // Window bounds use top-left coordinates from the primary display.
        let displays = NSScreen.screens.map { s in
            CGRect(x: s.frame.minX, y: primary.frame.maxY - s.frame.maxY, width: s.frame.width, height: s.frame.height)
        }
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? Int32) == front.processIdentifier,
                  (w[kCGWindowLayer as String] as? Int ?? -1) >= 0,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict as CFDictionary)
            else { continue }
            if displays.contains(where: { abs($0.minX - r.minX) < 2 && abs($0.minY - r.minY) < 2
                                          && abs($0.width - r.width) < 2 && abs($0.height - r.height) < 2 }) {
                return true
            }
        }
        return false
    }

    @objc private func tick() {
        evaluate()
        let prefs = settings.prefs
        let needsWeather = prefs.snowFollowsWeather || prefs.frostOnGlass || prefs.rainOnGlass
            || (prefs.scheduleEvenings && prefs.eveningStart == -1)
        if needsWeather, prefs.place != nil, Date() >= nextWeatherAttempt {
            fetchWeather()
        }
    }

    /// Recomputes everything that doesn't need the network. Cheap; safe to call often.
    func evaluate() {
        let now = Date()
        let cal = Calendar.current
        let prefs = settings.prefs

        // Countdown
        let today = cal.startOfDay(for: now)
        var comps = cal.dateComponents([.year], from: now)
        comps.month = 12
        comps.day = 25
        if var christmas = cal.date(from: comps) {
            if christmas < today, let year = comps.year {
                comps.year = year + 1
                christmas = cal.date(from: comps) ?? christmas
            }
            let days = cal.dateComponents([.day], from: today, to: christmas).day ?? 0
            if days != daysToChristmas { daysToChristmas = days }
        }

        // Paused by hand; a pause that has run out is cleared.
        if let until = prefs.pausedUntil, until <= now {
            settings.prefs.pausedUntil = nil
        }
        let isPaused = (settings.prefs.pausedUntil ?? .distantPast) > now
        if isPaused != paused { paused = isPaused }

        // Night (for dimming)
        let hour = cal.component(.hour, from: now)
        let night = hour >= 22 || hour < 7
        if night != isNight { isNight = night }

        // Dark (for Halloween bats): from sunset, or 16:00 until it's known, until 07:00.
        let nowMinute = hour * 60 + cal.component(.minute, from: now)
        var sunsetMinute = 16 * 60
        if let sunset, cal.isDateInToday(sunset) {
            sunsetMinute = cal.component(.hour, from: sunset) * 60 + cal.component(.minute, from: sunset)
        }
        let dark = nowMinute >= sunsetMinute || nowMinute < 7 * 60
        if dark != isDark { isDark = dark }

        // Schedule
        let month = cal.component(.month, from: now)
        let day = cal.component(.day, from: now)
        let inSeason = month == 12 || (month == 1 && day <= 6)
        let minute = hour * 60 + cal.component(.minute, from: now)
        let startMinute = eveningStartMinute(prefs: prefs, calendar: cal)
        let endMinute = prefs.eveningEnd * 60
        let inEvening = startMinute <= endMinute
            ? (minute >= startMinute && minute < endMinute)
            : (minute >= startMinute || minute < endMinute)
        let active = (!prefs.scheduleSeason || inSeason) && (!prefs.scheduleEvenings || inEvening)
        if active != scheduleActive { scheduleActive = active }

        var note: String?
        if !active {
            if prefs.scheduleSeason && !inSeason {
                note = "Lights come on on 1 December"
            } else {
                note = "Lights come on at " + String(format: "%02d:%02d", startMinute / 60, startMinute % 60)
            }
        }
        if note != scheduleNote { scheduleNote = note }

        // Power
        let saving = prefs.energySaver && (Self.onBattery || ProcessInfo.processInfo.isLowPowerModeEnabled)
        if saving != powerSaving { powerSaving = saving }

        // Automatic theme: put the new theme's colours on the lights when it changes.
        let theme = settings.currentTheme
        if prefs.autoTheme, let last = lastTheme, last != theme {
            settings.menuBar.palette = theme.palette
            settings.menuBar.bulbStyle = theme.bulbStyle
        }
        lastTheme = theme
    }

    private func eveningStartMinute(prefs: Prefs, calendar cal: Calendar) -> Int {
        if prefs.eveningStart >= 0 { return prefs.eveningStart * 60 }
        if let sunset, cal.isDateInToday(sunset) {
            return cal.component(.hour, from: sunset) * 60 + cal.component(.minute, from: sunset)
        }
        return 16 * 60   // until we know the sunset: a typical winter one
    }

    private static var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return false }
        return (type as String) == "Battery Power"
    }

    // MARK: Location and weather

    func findLocation() {
        let query = locationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            settings.prefs.place = nil
            locationStatus = ""
            weatherSummary = ""
            if weatherSnowing { weatherSnowing = false }
            return
        }
        locationStatus = "Looking up \(query)…"
        Task { [weak self] in
            do {
                let place = try await WeatherService.geocode(query)
                guard let self else { return }
                if let place {
                    self.settings.prefs.place = place
                    self.locationQuery = place.name
                    self.locationStatus = "Using \(place.name)"
                    self.fetchWeather()
                } else {
                    self.locationStatus = "Couldn't find “\(query)”. Try a nearby town or city."
                }
            } catch {
                self?.locationStatus = "Couldn't reach the weather service. Check your internet connection."
            }
        }
    }

    func fetchWeather() {
        guard let place = settings.prefs.place else { return }
        // Don't ask again while this request is still waiting for the network.
        nextWeatherAttempt = Date().addingTimeInterval(120)
        weatherTask?.cancel()
        weatherTask = Task { [weak self] in
            do {
                let report = try await WeatherService.fetch(latitude: place.latitude, longitude: place.longitude)
                guard let self else { return }
                self.weatherFailures = 0
                self.nextWeatherAttempt = Date().addingTimeInterval(15 * 60)
                self.apply(report, place: place)
            } catch {
                guard let self, !Task.isCancelled else { return }
                // Usually just the network not being ready yet (e.g. straight after starting up).
                // Try again soon, backing off: 20s, 40s, 80s… up to 5 minutes.
                self.weatherFailures += 1
                let delay = min(300, 10 * pow(2, Double(self.weatherFailures)))
                self.nextWeatherAttempt = Date().addingTimeInterval(delay)
                if self.weatherSummary.isEmpty || self.weatherFailures > 3 {
                    self.weatherSummary = "Waiting for the internet to check the weather…"
                }
            }
        }
    }

    /// After waking from sleep the network takes a moment to come back; check again shortly.
    func refreshWeatherSoon() {
        nextWeatherAttempt = Date().addingTimeInterval(8)
    }

    private func apply(_ report: WeatherReport, place: Place) {
        if report.sunset != sunset { sunset = report.sunset }

        let snowing = report.isSnow
        if snowing != weatherSnowing { weatherSnowing = snowing }
        if report.amount != weatherAmount { weatherAmount = report.amount }
        if report.wind != weatherWind { weatherWind = report.wind }
        let freezing = (report.temperature ?? 99) <= 0
        if freezing != weatherFreezing { weatherFreezing = freezing }
        if report.isRain != weatherRaining { weatherRaining = report.isRain }

        let town = place.name.components(separatedBy: ",").first ?? place.name
        let summary = "\(report.description) in \(town)"
        if summary != weatherSummary { weatherSummary = summary }
        evaluate()
    }
}

// MARK: - Open-Meteo (free, no account or key; only the town and its coordinates are sent)

struct WeatherReport: Sendable {
    var code: Int
    var snowfall: Double
    var windSpeed: Double
    var windDirection: Double
    var sunset: Date?
    /// °C, when known.
    var temperature: Double? = nil

    var isSnow: Bool { [71, 73, 75, 77, 85, 86].contains(code) || snowfall > 0 }
    /// Drizzle, rain, showers or thunderstorms (not snow).
    var isRain: Bool { (51...67).contains(code) || (80...82).contains(code) || (95...99).contains(code) }

    var amount: Double {
        switch code {
        case 75, 86: return 0.95
        case 73: return 0.6
        default: return 0.35
        }
    }

    /// −1…1, positive drifts to the right. Wind blowing towards the east goes right.
    var wind: Double {
        let strength = min(1, windSpeed / 45)
        let towards = (windDirection + 180) * .pi / 180
        return strength * sin(towards)
    }

    var description: String {
        switch code {
        case 0: return "Clear"
        case 1, 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Foggy"
        case 51, 53, 55, 56, 57: return "Drizzle"
        case 61, 63, 65, 66, 67, 80, 81, 82: return "Raining"
        case 71, 85: return "Light snow"
        case 73: return "Snowing"
        case 75, 86: return "Heavy snow"
        case 77: return "Snow grains"
        case 95, 96, 99: return "Thunderstorms"
        default: return "Weather"
        }
    }
}

enum WeatherService {
    /// Waits up to a minute for a connection instead of failing straight away (e.g. just after login).
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }()

    static func fetch(latitude: Double, longitude: Double) async throws -> WeatherReport {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "weather_code,snowfall,wind_speed_10m,wind_direction_10m,temperature_2m"),
            URLQueryItem(name: "daily", value: "sunset"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "1"),
        ]
        guard let url = c.url else { throw URLError(.badURL) }

        struct Response: Decodable {
            struct Current: Decodable {
                let weather_code: Int
                let snowfall: Double?
                let wind_speed_10m: Double?
                let wind_direction_10m: Double?
                let temperature_2m: Double?
            }
            struct Daily: Decodable {
                let sunset: [String]?
            }
            let utc_offset_seconds: Int?
            let current: Current
            let daily: Daily?
        }

        let (data, _) = try await session.data(from: url)
        let r = try JSONDecoder().decode(Response.self, from: data)

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        f.timeZone = TimeZone(secondsFromGMT: r.utc_offset_seconds ?? 0)
        let sunset = r.daily?.sunset?.first.flatMap { f.date(from: $0) }

        return WeatherReport(
            code: r.current.weather_code,
            snowfall: r.current.snowfall ?? 0,
            windSpeed: r.current.wind_speed_10m ?? 0,
            windDirection: r.current.wind_direction_10m ?? 0,
            sunset: sunset,
            temperature: r.current.temperature_2m
        )
    }

    static func geocode(_ query: String) async throws -> Place? {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = c.url else { throw URLError(.badURL) }

        struct Response: Decodable {
            struct Result: Decodable {
                let name: String
                let latitude: Double
                let longitude: Double
                let country: String?
            }
            let results: [Result]?
        }

        let (data, _) = try await session.data(from: url)
        let r = try JSONDecoder().decode(Response.self, from: data)
        guard let first = r.results?.first else { return nil }
        let name = [first.name, first.country].compactMap { $0 }.joined(separator: ", ")
        return Place(name: name, latitude: first.latitude, longitude: first.longitude)
    }
}
