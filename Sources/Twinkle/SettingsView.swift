import AppKit
import SwiftUI

/// Hosts the SwiftUI settings in a plain AppKit window (the app has no SwiftUI `App`).
/// On macOS 26 and later the sidebar, toolbar and buttons use Liquid Glass.
@MainActor
final class SettingsWindowController {
    private let settings: AppSettings
    private let navigation = SettingsNavigation()
    private var window: NSWindow?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func show(_ pane: SettingsPane? = nil) {
        if let pane { navigation.pane = pane }
        if window == nil {
            let root = SettingsView(settings: settings, status: SystemStatus.shared, conditions: Conditions.shared,
                                    updater: Updater.shared, link: TwinkleLink.shared, navigation: navigation)
            let host = NSHostingController(rootView: root)
            host.sceneBridgingOptions = [.toolbars, .title]
            let w = NSWindow(contentViewController: host)
            w.title = "Twinkle Settings"
            w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 720, height: 600))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// The settings panes, listed in the sidebar.
enum SettingsPane: String, CaseIterable, Identifiable {
    case lights, effects, schedule, twinkles, specialDays, everyday, general, updates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lights: return "Lights"
        case .effects: return "Effects"
        case .schedule: return "Schedule"
        case .twinkles: return "Send a Twinkle"
        case .specialDays: return "Special Days"
        case .everyday: return "Everyday"
        case .general: return "General"
        case .updates: return "Updates"
        }
    }

    var symbol: String {
        switch self {
        case .lights: return "lightbulb.fill"
        case .effects: return "snowflake"
        case .schedule: return "clock.fill"
        case .twinkles: return "heart.fill"
        case .specialDays: return "gift.fill"
        case .everyday: return "timer"
        case .general: return "gearshape.fill"
        case .updates: return "arrow.down.circle.fill"
        }
    }

    /// The colour of the icon's tile, as in System Settings.
    var tint: Color {
        switch self {
        case .lights: return Color(red: 0.98, green: 0.66, blue: 0.10)
        case .effects: return Color(red: 0.25, green: 0.62, blue: 0.98)
        case .schedule: return Color(red: 0.55, green: 0.40, blue: 0.95)
        case .twinkles: return Color(red: 0.93, green: 0.22, blue: 0.45)
        case .specialDays: return Color(red: 1.0, green: 0.55, blue: 0.15)
        case .everyday: return Color(red: 0.10, green: 0.66, blue: 0.70)
        case .general: return Color(white: 0.55)
        case .updates: return Color(red: 0.20, green: 0.72, blue: 0.45)
        }
    }
}

/// Which pane is showing. (An ObservableObject rather than @State; see the note below.)
@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var pane: SettingsPane? = .lights
}

// Note: no @State anywhere. With only the Command Line Tools installed (no full Xcode),
// recent SDKs can't expand SwiftUI's @State macro, so view state lives in ObservableObjects.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var status: SystemStatus
    @ObservedObject var conditions: Conditions
    @ObservedObject var updater: Updater
    @ObservedObject var link: TwinkleLink
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.pane) {
                ForEach(SettingsPane.allCases) { pane in
                    Label {
                        Text(pane.title)
                    } icon: {
                        Image(systemName: pane.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(pane.tint.gradient))
                    }
                    .tag(pane)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail(navigation.pane ?? .lights)
                .navigationTitle((navigation.pane ?? .lights).title)
        }
        .frame(width: 720, height: 600)
    }

    @ViewBuilder
    private func detail(_ pane: SettingsPane) -> some View {
        switch pane {
        case .lights:
            LightsTab(settings: settings)
        case .effects:
            EffectsTab(settings: settings, conditions: conditions)
        case .schedule:
            ScheduleTab(settings: settings, conditions: conditions)
        case .twinkles:
            GeneralTab(part: .twinkles, settings: settings, status: status, conditions: conditions, updater: updater, link: link)
        case .specialDays:
            SpecialDaysTab(settings: settings)
        case .everyday:
            EverydayTab(settings: settings, focus: FocusTimer.shared, meetings: MeetingWatcher.shared)
        case .general:
            GeneralTab(part: .general, settings: settings, status: status, conditions: conditions, updater: updater, link: link)
        case .updates:
            GeneralTab(part: .updates, settings: settings, status: status, conditions: conditions, updater: updater, link: link)
        }
    }
}

extension View {
    /// Liquid Glass buttons on macOS 26 and later, the usual bordered look before that.
    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }
}

// MARK: - Lights

private struct LightsTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Hang lights from the menu bar", isOn: $settings.menuBarEnabled)
                Toggle("On every display", isOn: $settings.allDisplays)
                    .disabled(!settings.menuBarEnabled)
                Toggle("Only on the desktop, behind windows", isOn: $settings.prefs.lightsBehindWindows)
                    .disabled(!settings.menuBarEnabled)
            }

            Section {
                Picker("Theme", selection: Binding(
                    get: { settings.prefs.theme },
                    set: { settings.applyTheme($0) }
                )) {
                    ForEach(Theme.allCases) { Text($0.title).tag($0) }
                }
                .disabled(settings.prefs.autoTheme)
                Toggle("Change with the calendar", isOn: Binding(
                    get: { settings.prefs.autoTheme },
                    set: { on in
                        settings.prefs.autoTheme = on
                        if on {
                            settings.menuBar.palette = settings.currentTheme.palette
                            settings.menuBar.bulbStyle = settings.currentTheme.bulbStyle
                        }
                    }
                ))
            } header: {
                Text("Theme")
            } footer: {
                Text("A theme sets the light colours, the bulbs and what falls from the sky. Changing with the calendar switches to Halloween (from 15 October), New Year's Eve and Valentine's Day by itself. Pick Hanukkah and Diwali by hand, as their dates move each year.")
                    .foregroundStyle(.secondary)
            }

            LightsSections(style: $settings.menuBar, settings: settings)

            Section {
                Toggle("Lights along the Dock too", isOn: $settings.prefs.dockLights)
            } footer: {
                Text("A smaller string along the top of the Dock, in the same style. Twinkle works out where the Dock is without asking for any permission, so on an unusual Dock they may not line up exactly. They're left off while the Dock is on a side or hides itself, and with the lights on the desktop only.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Dim the lights late at night (10pm–7am)", isOn: $settings.prefs.dimAtNight)
                Toggle("Sparkle on the hour", isOn: $settings.prefs.sparkleOnHour)
                Toggle("Colourful, twinkling menu bar icon", isOn: $settings.prefs.colourfulIcon)
            } header: {
                Text("Little touches")
            }

            Section {
                Button("Restore Light Defaults") { settings.menuBar = .menuBarDefault }
                    .glassButton()
            }
        }
        .formStyle(.grouped)
    }
}

/// Colour, pattern, bulb and cable controls for the menu bar lights.
private struct LightsSections: View {
    @Binding var style: StrandStyle
    @ObservedObject var settings: AppSettings

    var body: some View {
        Section("Lights") {
            Picker("Colours", selection: $style.palette) {
                ForEach(Palette.allCases) { Text($0.title).tag($0) }
            }
            HStack(spacing: 6) {
                ForEach(Array(settings.colors(for: style.palette).enumerated()), id: \.offset) { _, c in
                    Circle()
                        .fill(Color(nsColor: c))
                        .frame(width: 14, height: 14)
                        .shadow(color: Color(nsColor: c).opacity(0.8), radius: 3)
                }
            }
            .padding(.vertical, 2)
            if style.palette == .custom {
                HStack {
                    Text("Custom colours")
                    Spacer()
                    ForEach(0..<3, id: \.self) { i in
                        ColorPicker("", selection: $settings.customColorHexes[i].asColor(), supportsOpacity: false)
                            .labelsHidden()
                    }
                }
            }
            Picker("Pattern", selection: $style.pattern) {
                ForEach(LightPattern.allCases) { Text($0.title).tag($0) }
            }
            SliderRow(title: "Speed", value: $style.speed, range: 0.25...3) { String(format: "%.1f×", $0) }
                .disabled(style.pattern == .steady)
            SliderRow(title: "Opacity", value: $style.opacity, range: 0.2...1) { "\(Int($0 * 100))%" }
        }

        Section("Bulbs") {
            Picker("Style", selection: $style.bulbStyle) {
                ForEach(BulbStyle.allCases) { Text($0.title).tag($0) }
            }
            SliderRow(title: "Size", value: $style.bulbSize, range: 6...24) { String(format: "%.0f pt", $0) }
            SliderRow(title: "Spacing", value: $style.spacing, range: 12...70) { String(format: "%.0f pt", $0) }
        }

        Section("Cable") {
            SliderRow(title: "Thickness", value: $style.cableThickness, range: 0.5...4) { String(format: "%.1f pt", $0) }
            ColorPicker("Colour", selection: $style.cableColorHex.asColor(fallback: .black), supportsOpacity: false)
            SliderRow(title: "Drop width", value: $style.dropWidth, range: 60...420) { String(format: "%.0f pt", $0) }
            SliderRow(title: "Drop height", value: $style.dropHeight, range: 0...60) { String(format: "%.0f pt", $0) }
            Toggle("Push lights aside with the pointer", isOn: $style.pushWithPointer)
        }
    }
}

// MARK: - Effects

private struct EffectsTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var conditions: Conditions

    var body: some View {
        let kind = settings.currentTheme.particles
        Form {
            Section {
                Toggle(kind.toggleTitle, isOn: $settings.snowEnabled)
                Toggle("Only on the desktop, behind windows", isOn: $settings.prefs.effectsBehindWindows)
            } footer: {
                Text("What falls depends on the theme: snow, leaves, hearts or fireworks. You can also switch it from the menu bar icon. On the desktop only, nothing settles on windows.")
                    .foregroundStyle(.secondary)
            }

            Section(kind == .fireworks ? "Fireworks" : "Falling") {
                SliderRow(title: kind == .fireworks ? "How busy" : "Amount", value: $settings.snow.amount, range: 0.05...1) { "\(Int($0 * 100))%" }
                SliderRow(title: "Size", value: $settings.snow.flakeSize, range: 0.5...2) { String(format: "%.1f×", $0) }
                SliderRow(title: "Speed", value: $settings.snow.speed, range: 0.3...2.5) { String(format: "%.1f×", $0) }
                SliderRow(title: "Wind", value: $settings.snow.wind, range: -1...1) { v in
                    abs(v) < 0.05 ? "Calm" : (v < 0 ? "← \(Int(abs(v) * 100))" : "\(Int(v * 100)) →")
                }
                if kind == .snow {
                    Picker("Snowflakes", selection: $settings.snow.flakeShape) {
                        ForEach(FlakeShape.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Snow in the lights' colours", isOn: $settings.snow.colourful)
                }
                if kind != .fireworks {
                    Toggle("Swirls away from the pointer", isOn: $settings.snow.interactsWithPointer)
                    Toggle("Shake the pointer for a gust of wind", isOn: $settings.snow.gusts)
                }
            }

            Section {
                Toggle("Snow settles on top of windows", isOn: $settings.snow.settlesOnWindows)
                    .disabled(settings.prefs.effectsBehindWindows)
                SliderRow(title: "Drift depth", value: $settings.snow.drift, range: 4...30) { String(format: "%.0f pt", $0) }
                    .disabled(!settings.snow.settlesOnWindows)
                Toggle("Snow settles on the Dock", isOn: $settings.prefs.snowOnDock)
                    .disabled(settings.prefs.effectsBehindWindows)
                Toggle("Snow builds up along the bottom of the screen", isOn: $settings.snow.groundSnow)
                SliderRow(title: "Ground depth", value: $settings.snow.groundDepth, range: 10...80) { String(format: "%.0f pt", $0) }
                    .disabled(!settings.snow.groundSnow)
                Toggle("Build a snowman when the ground snow is deep", isOn: $settings.snow.snowman)
                    .disabled(!settings.snow.groundSnow)
                Toggle("A robin visits the snow", isOn: $settings.snow.robin)
            } header: {
                Text("Settling")
            } footer: {
                Text(kind == .snow
                     ? "Move a window to shake its snow off. A gust blows snow off everything. The robin flies off if you come too close. Snow on the Dock works when the Dock is along the bottom and not hidden."
                     : "Only snow settles. Switch to the Christmas or Hanukkah theme to see it.")
                    .foregroundStyle(.secondary)
            }
            .disabled(kind != .snow)

            Section {
                Toggle("Snow when it's snowing outside", isOn: $settings.prefs.snowFollowsWeather)
                    .disabled(settings.prefs.place == nil)
                HStack {
                    Toggle("Frost in the corners when it's freezing", isOn: $settings.prefs.frostOnGlass)
                        .disabled(settings.prefs.place == nil)
                    Spacer()
                    Button("Preview") { NotificationCenter.default.post(name: .twinklePreviewGlass, object: "frost") }
                        .glassButton()
                }
                HStack {
                    Toggle("Raindrops on the glass when it's raining", isOn: $settings.prefs.rainOnGlass)
                        .disabled(settings.prefs.place == nil)
                    Spacer()
                    Button("Preview") { NotificationCenter.default.post(name: .twinklePreviewGlass, object: "rain") }
                        .glassButton()
                }
                if settings.prefs.place == nil {
                    Text("Add your town in General first.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if !conditions.weatherSummary.isEmpty {
                    Label(conditions.weatherSummary, systemImage: conditions.weatherSnowing ? "cloud.snow" : "cloud")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Real weather")
            } footer: {
                Text("While it's snowing where you are, snow falls on your screen too, with the real wind direction, even when the switch above is off. When it's below freezing, frost creeps in from the corners of the screen: rub it away with the pointer and it slowly grows back. When it's raining, drops gather on the glass and now and then one runs down.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Restore Effect Defaults") { settings.snow = SnowStyle() }
                    .glassButton()
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Schedule

private struct ScheduleTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var conditions: Conditions

    private let offHours = [18, 19, 20, 21, 22, 23, 0, 1, 2]

    var body: some View {
        Form {
            Section {
                Toggle("Only during the festive season", isOn: $settings.prefs.scheduleSeason)
                Text("1 December to 6 January")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Only in the evening", isOn: $settings.prefs.scheduleEvenings)
                Picker("Come on at", selection: $settings.prefs.eveningStart) {
                    Text("Sunset").tag(-1)
                    ForEach(12...21, id: \.self) { h in Text(String(format: "%02d:00", h)).tag(h) }
                }
                .disabled(!settings.prefs.scheduleEvenings)
                Picker("Go off at", selection: $settings.prefs.eveningEnd) {
                    ForEach(offHours, id: \.self) { h in Text(String(format: "%02d:00", h)).tag(h) }
                }
                .disabled(!settings.prefs.scheduleEvenings)
            } footer: {
                Text(settings.prefs.place == nil && settings.prefs.eveningStart == -1
                     ? "Add your town in General for real sunset times. Until then, sunset counts as 16:00."
                     : "")
                    .foregroundStyle(.secondary)
            }

            Section {
                Label(conditions.scheduleActive ? "The lights are on now." : (conditions.scheduleNote ?? "Off for now."),
                      systemImage: conditions.scheduleActive ? "lightbulb.fill" : "moon.zzz")
            } footer: {
                Text("The schedule controls the lights. Snow and the other effects have their own switch.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - General

private struct GeneralTab: View {
    /// General is split across three panes in the sidebar.
    enum Part { case general, twinkles, updates }
    let part: Part
    @ObservedObject var settings: AppSettings
    @ObservedObject var status: SystemStatus
    @ObservedObject var conditions: Conditions
    @ObservedObject var updater: Updater
    @ObservedObject var link: TwinkleLink

    var body: some View {
        Form {
            if part == .general {
                Section {
                    HStack {
                        TextField("Town or city", text: $conditions.locationQuery)
                            .onSubmit { conditions.findLocation() }
                        Button("Find") { conditions.findLocation() }
                            .glassButton()
                    }
                    if !conditions.locationStatus.isEmpty {
                        Text(conditions.locationStatus)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Your town")
                } footer: {
                    Text("Used for sunset times and real snow. Only the town is sent to Open-Meteo, a free weather service. Clear the box and press Find to forget it.")
                        .foregroundStyle(.secondary)
                }
            }

            if part == .twinkles {
                Section {
                    TextField("Your name", text: $settings.prefs.senderName)
                    if let code = settings.prefs.twinkleCode {
                        LabeledContent("Pairing code") {
                            HStack {
                                Text(code).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(code, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.borderless)
                                .help("Copy")
                            }
                        }
                        HStack {
                            Button("Send a Twinkle ♥") { link.send(name: settings.prefs.senderName) }
                                .glassButton(prominent: true)
                            Button("Preview") {
                                // Hold Option to see twinkles that waited while the Mac was off.
                                let away = NSEvent.modifierFlags.contains(.option)
                                NotificationCenter.default.post(
                                    name: .twinkleReceived, object: settings.prefs.senderName,
                                    userInfo: away ? ["count": 3, "sent": Date().addingTimeInterval(-2 * 3600), "preview": true]
                                                   : ["preview": true])
                            }
                            .glassButton()
                            .help("See what a twinkle looks like when it arrives, on this Mac only. Hold Option to see twinkles that waited while the Mac was off.")
                            Spacer()
                            Button("Unpair") { settings.prefs.twinkleCode = nil }
                                .glassButton()
                        }
                    } else {
                        Button("Create a Pairing Code") { settings.prefs.twinkleCode = TwinkleLink.newCode() }
                            .glassButton(prominent: true)
                        HStack {
                            TextField("Or type the code from the other Mac", text: $link.codeEntry)
                                .onSubmit { pair() }
                            Button("Pair") { pair() }
                                .glassButton()
                        }
                    }
                    if !link.status.isEmpty {
                        Text(link.status)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Send a twinkle")
                } footer: {
                    Text("Create a code on one Mac and type it into Twinkle on the other. Then “Send a Twinkle” in the menu makes the other Mac's lights pulse like a heartbeat, with a shower of hearts and your name. If the other Mac is off, asleep or locked, the twinkle waits for up to 12 hours and appears as soon as someone's there to see it. You'll get a little note when it's been seen, and they can send one straight back. It goes through ntfy.sh, a free messaging service: only your name and a random code are sent.")
                        .foregroundStyle(.secondary)
                }

                Section {
                    if settings.prefs.twinkleCode != nil {
                        HStack {
                            Button("Note…") { Compose.note() }
                                .glassButton()
                            Button("Party…") { Compose.party() }
                                .glassButton()
                            Button("Goodnight 🌙") { link.send(.goodnight, text: nil) }
                                .glassButton()
                            Button("Present…") { Compose.present() }
                                .glassButton()
                        }
                    }
                    Toggle("A goodnight puts my lights to sleep until morning", isOn: $settings.prefs.goodnightSleeps)
                    HStack {
                        Text("Preview")
                        Spacer()
                        Button("Note") { preview(.note, text: "Dinner at 7? I'll bring dessert ♥") }
                            .glassButton()
                        Button("Party") { preview(.party, text: "We got the house! 🎉") }
                            .glassButton()
                        Button("Goodnight") { preview(.goodnight, text: nil) }
                            .glassButton()
                        Button("Present") { GiftBox.shared.preview(from: settings.prefs.senderName) }
                            .glassButton()
                    }
                } header: {
                    Text("Notes, parties, goodnights and presents")
                } footer: {
                    Text("Also in Twinkle's menu, under Send Something Else. A goodnight shows a moon and stars, then (in the evening) gently puts the other Mac's lights to sleep until 7am. A present waits, wrapped, on the other Mac until the day you choose (Christmas Day, unless you pick another), then sits in the corner of the screen until it's opened; you'll hear when it's arrived and when it's opened. These are sealed so only your two Macs can read them: ntfy.sh just passes on a jumble. Both Macs need this version of Twinkle.")
                        .foregroundStyle(.secondary)
                }
            }

            if part == .general {
                Section {
                    Toggle("Countdown and fireworks at midnight on New Year's Eve", isOn: $settings.prefs.newYearShow)
                    Button("Preview the Midnight Show") {
                        NotificationCenter.default.post(name: .twinklePreviewNewYear, object: nil)
                    }
                    .glassButton()
                } header: {
                    Text("New Year's Eve")
                } footer: {
                    Text("From 23:59:50: a ten-second countdown, then a full fireworks show for about a minute and a half, ending in a grand finale.")
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("Keyboard shortcuts", isOn: $settings.prefs.hotKeys)
                    Text("⌃⌥L switches the lights on and off. ⌃⌥S does the same for snow (or the theme's effect). They work from any app.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Toggle("Hide from screen sharing and screenshots", isOn: $settings.prefs.hideFromCapture)
                    Toggle("Save energy on battery", isOn: $settings.prefs.energySaver)
                    Toggle("Step aside while an app is full screen", isOn: $settings.prefs.pauseInFullScreen)
                    Toggle("Step aside while your camera is on", isOn: $settings.prefs.pauseOnCalls)
                    HStack {
                        Toggle("Play sounds", isOn: $settings.prefs.sounds)
                        Spacer()
                        Button("Listen") { Sounds.play(.chime, force: true) }
                            .glassButton()
                            .help("Plays the sound a twinkle makes when it arrives")
                    }
                    Toggle("Open Twinkle when you log in", isOn: Binding(
                        get: { status.launchAtLogin },
                        set: { status.setLaunchAtLogin($0) }
                    ))
                } footer: {
                    Text("Saving energy halves the frame rate while you're on battery or in Low Power Mode. Stepping aside hides Twinkle during full-screen films, games and slideshows, and while a video call has your camera on, then brings it back where it was. Twinkle can tell the camera is on without seeing anything through it. Sounds are a chime when a twinkle arrives or a focus timer ends, a soft note before meetings, a pop for special days, sleigh bells on Christmas morning and fireworks at New Year. They're always silent on a call.")
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text("Every setting can be changed with a link, so you can automate Twinkle with the Shortcuts app (use the “Open URLs” action) or a calendar alert.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    ForEach(URLCommands.examples, id: \.self) { example in
                        HStack {
                            Text(example).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(example, forType: .string)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .help("Copy")
                        }
                    }
                } header: {
                    Text("Shortcuts & automation")
                }
            }

            if part == .updates {
                Section {
                    Toggle("Check for updates automatically", isOn: $settings.prefs.autoUpdate)
                    Toggle("Get test versions first", isOn: Binding(
                        get: { settings.prefs.betaUpdates },
                        set: { on in
                            settings.prefs.betaUpdates = on
                            updater.checkNow()
                        }
                    ))
                    HStack {
                        Text("Version \(updater.currentVersion)")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Check Now") { updater.checkNow() }
                            .glassButton()
                            .disabled(updater.busy)
                    }
                    if !updater.status.isEmpty {
                        Text(updater.status)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Updates")
                } footer: {
                    Text("Twinkle checks for a new version a few times a day and shows you what's new. Click Update Now and it installs the update and restarts itself. Test versions are new features still being tried out. Switch them off to go back to the latest normal version.")
                        .foregroundStyle(.secondary)
                }
            }

            if part == .general {
                Section {
                    Button("Show the Welcome Tour") { WelcomeTour.shared.show() }
                        .glassButton()
                    Button("Quit Twinkle") { NSApp.terminate(nil) }
                        .glassButton()
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension GeneralTab {
    fileprivate func pair() {
        if let code = TwinkleLink.normalise(link.codeEntry) {
            settings.prefs.twinkleCode = code
            link.codeEntry = ""
        }
    }

    /// Shows a note, party or goodnight on this Mac only, as if it had just arrived.
    fileprivate func preview(_ kind: Parcel.Kind, text: String?) {
        let parcel = Parcel(kind: kind, device: "preview", name: settings.prefs.senderName, text: text)
        NotificationCenter.default.post(name: .twinkleParcel, object: nil, userInfo: ["parcel": parcel, "preview": true])
    }
}

// MARK: - Everyday

private struct EverydayTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var focus: FocusTimer
    @ObservedObject var meetings: MeetingWatcher

    private static let leadTimes = [1, 2, 5, 10, 15]

    var body: some View {
        Form {
            Section {
                if focus.isRunning {
                    HStack {
                        Label(FocusTimer.leftText(focus.minutesLeft), systemImage: "timer")
                        Spacer()
                        Button("Stop") { focus.stop() }
                            .glassButton()
                    }
                } else {
                    HStack {
                        Text("Start one")
                        Spacer()
                        ForEach(FocusTimer.lengths, id: \.self) { minutes in
                            Button(minutes == 60 ? "1 hour" : "\(minutes) min") { focus.start(minutes: minutes) }
                                .glassButton()
                        }
                    }
                }
            } header: {
                Text("Focus timer")
            } footer: {
                Text("You can also start one from Twinkle's menu or the Shortcuts app. The bulbs go out one by one as the time runs down, and the minutes left show beside the menu bar icon. When it's done the lights sparkle: time for a break.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Countdown beside the menu bar icon", isOn: $settings.prefs.showCountdown)
                Picker("Count down to", selection: $settings.prefs.countdownTo) {
                    ForEach(CountdownTarget.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!settings.prefs.showCountdown)
            } header: {
                Text("Countdown")
            } footer: {
                Text("Christmas counts down through December. Birthdays and anniversaries count down from a month before, with 🎂 or 💍 beside the number; add them in Special Days.")
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Toggle("Pulse the lights before meetings", isOn: $settings.prefs.meetingWarning)
                    Spacer()
                    Button("Preview") {
                        NotificationCenter.default.post(name: .twinkleMeetingSoon, object: "Team catch-up",
                                                        userInfo: ["start": Date().addingTimeInterval(TimeInterval(settings.prefs.meetingMinutes * 60))])
                    }
                    .glassButton()
                }
                Picker("How long before", selection: $settings.prefs.meetingMinutes) {
                    ForEach(Self.leadTimes, id: \.self) { m in
                        Text(m == 1 ? "1 minute" : "\(m) minutes").tag(m)
                    }
                }
                .disabled(!settings.prefs.meetingWarning)
                if settings.prefs.meetingWarning, meetings.access == .denied {
                    HStack {
                        Text("Twinkle isn't allowed to see your calendars.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Privacy Settings") { MeetingWatcher.openPrivacySettings() }
                            .glassButton()
                    }
                }
            } header: {
                Text("Meetings")
            } footer: {
                Text("A few minutes before anything in your calendar starts, the lights pulse gently three times and its name appears at the top of the screen. All-day events and ones you've declined are skipped, and it stays quiet if you're already on a call. The first time, macOS asks whether Twinkle may see your calendars. They're read on this Mac only and never sent anywhere.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { meetings.recheck() }
    }
}

// MARK: - Special days

private struct SpecialDaysTab: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Celebrate special days", isOn: $settings.prefs.celebrateSpecialDays)
                Toggle("Party colours on the lights all day", isOn: $settings.prefs.partyLights)
                    .disabled(!settings.prefs.celebrateSpecialDays)
            } footer: {
                Text("On the day, balloons and confetti greet you the first time you use this Mac after 7am, and the lights wear party colours. Days coming up in the next week show in the menu. The dates stay on this Mac. They're never sent anywhere, not even to the paired Mac.")
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Toggle("Christmas morning surprise", isOn: $settings.prefs.christmasMorning)
                    Spacer()
                    Button("Preview") { NotificationCenter.default.post(name: .twinkleChristmasMorning, object: nil) }
                        .glassButton()
                }
                HStack {
                    Toggle("Santa's sleigh on Christmas Eve", isOn: $settings.prefs.santaSleigh)
                    Spacer()
                    Button("Preview") { NotificationCenter.default.post(name: .twinklePreviewSleigh, object: nil) }
                        .glassButton()
                }
                HStack {
                    Toggle("Bats on Halloween nights", isOn: $settings.prefs.halloweenBats)
                    Spacer()
                    Button("Preview") { NotificationCenter.default.post(name: .twinklePreviewBats, object: nil) }
                        .glassButton()
                }
            } header: {
                Text("Seasonal moments")
            } footer: {
                Text("On Christmas Day, with the Christmas theme, snow and gold stars greet you the first time you use this Mac from 7am. After dark on Christmas Eve, Santa's sleigh crosses the top of the screen every so often. With the Halloween theme, bats flit across the screen now and then after dark, and pumpkin lights flicker like candles.")
                    .foregroundStyle(.secondary)
            }

            Section {
                if settings.specialDays.isEmpty {
                    Text("No special days yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach($settings.specialDays) { $day in
                    SpecialDayRow(day: $day, remove: {
                        let id = day.id
                        settings.specialDays.removeAll { $0.id == id }
                    })
                }
                Button {
                    settings.specialDays.append(SpecialDay())
                } label: {
                    Label("Add a Special Day", systemImage: "plus")
                }
                .glassButton()
            } header: {
                Text("Dates")
            } footer: {
                Text("Add the year it started to count it, as in \"Happy 30th Birthday\".")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SpecialDayRow: View {
    @Binding var day: SpecialDay
    let remove: () -> Void

    private static let months = Calendar.current.monthSymbols
    private static let thisYear = Calendar.current.component(.year, from: Date())

    /// Days in a month, counting February as 29 so leap-day birthdays can be entered.
    private static func days(in month: Int) -> Int {
        [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][max(0, min(11, month - 1))]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Kind", selection: $day.kind) {
                    ForEach(SpecialDay.Kind.allCases) { Text("\($0.emoji) \($0.title)").tag($0) }
                }
                .labelsHidden()
                .frame(width: 150)
                TextField(day.kind == .other ? "What's the occasion?" : "Whose? (e.g. Alex)", text: $day.name)
                Button(role: .destructive, action: remove) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
            HStack {
                Picker("Day", selection: Binding(
                    get: { day.day },
                    set: { day.day = min($0, Self.days(in: day.month)) }
                )) {
                    ForEach(1...Self.days(in: day.month), id: \.self) { Text("\($0)").tag($0) }
                }
                .labelsHidden()
                .frame(width: 70)
                Picker("Month", selection: Binding(
                    get: { day.month },
                    set: { m in
                        day.month = m
                        day.day = min(day.day, Self.days(in: m))
                    }
                )) {
                    ForEach(1...12, id: \.self) { Text(Self.months[$0 - 1]).tag($0) }
                }
                .labelsHidden()
                .frame(width: 130)
                Picker("Year", selection: $day.year) {
                    Text("Any year").tag(Int?.none)
                    ForEach(Array((1920...Self.thisYear).reversed()), id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                }
                .labelsHidden()
                .frame(width: 110)
                .help("The year it started, to count it (optional)")
                Spacer()
                Button("Preview") {
                    NotificationCenter.default.post(name: .twinkleCelebrate, object: day.banner())
                }
                .glassButton()
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Shared pieces

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range)
                Text(format(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .trailing)
            }
        }
    }
}
