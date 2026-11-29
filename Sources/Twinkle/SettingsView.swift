import AppKit
import SwiftUI

/// Hosts the SwiftUI settings in a plain AppKit window (the app has no SwiftUI `App`).
@MainActor
final class SettingsWindowController {
    private let settings: AppSettings
    private var window: NSWindow?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func show() {
        if window == nil {
            let root = SettingsView(settings: settings, status: SystemStatus.shared, conditions: Conditions.shared,
                                    updater: Updater.shared, link: TwinkleLink.shared)
            let host = NSHostingController(rootView: root)
            let w = NSWindow(contentViewController: host)
            w.title = "Twinkle Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 500, height: 640))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

// Note: no @State anywhere. With only the Command Line Tools installed (no full Xcode),
// recent SDKs can't expand SwiftUI's @State macro, so view state lives in ObservableObjects.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var status: SystemStatus
    @ObservedObject var conditions: Conditions
    @ObservedObject var updater: Updater
    @ObservedObject var link: TwinkleLink

    var body: some View {
        TabView {
            LightsTab(settings: settings)
                .tabItem { Label("Lights", systemImage: "menubar.rectangle") }
            EffectsTab(settings: settings, conditions: conditions)
                .tabItem { Label("Effects", systemImage: "snowflake") }
            ScheduleTab(settings: settings, conditions: conditions)
                .tabItem { Label("Schedule", systemImage: "clock") }
            GeneralTab(settings: settings, status: status, conditions: conditions, updater: updater, link: link)
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 500, height: 640)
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
                        if on { settings.menuBar.palette = settings.currentTheme.palette }
                    }
                ))
            } header: {
                Text("Theme")
            } footer: {
                Text("A theme sets the light colours and what falls from the sky. Changing with the calendar switches to Halloween (from 15 October), New Year's Eve and Valentine's Day by itself. Pick Hanukkah and Diwali by hand, as their dates move each year.")
                    .foregroundStyle(.secondary)
            }

            LightsSections(style: $settings.menuBar, settings: settings)

            Section {
                Toggle("Dim the lights late at night (10pm–7am)", isOn: $settings.prefs.dimAtNight)
                Toggle("Sparkle on the hour", isOn: $settings.prefs.sparkleOnHour)
                Toggle("Colourful, twinkling menu bar icon", isOn: $settings.prefs.colourfulIcon)
            } header: {
                Text("Little touches")
            }

            Section {
                Button("Restore Light Defaults") { settings.menuBar = .menuBarDefault }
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
            } footer: {
                Text("What falls depends on the theme: snow, leaves, hearts or fireworks. You can also switch it from the menu bar icon.")
                    .foregroundStyle(.secondary)
            }

            Section(kind == .fireworks ? "Fireworks" : "Falling") {
                SliderRow(title: kind == .fireworks ? "How busy" : "Amount", value: $settings.snow.amount, range: 0.05...1) { "\(Int($0 * 100))%" }
                SliderRow(title: "Size", value: $settings.snow.flakeSize, range: 0.5...2) { String(format: "%.1f×", $0) }
                SliderRow(title: "Speed", value: $settings.snow.speed, range: 0.3...2.5) { String(format: "%.1f×", $0) }
                SliderRow(title: "Wind", value: $settings.snow.wind, range: -1...1) { v in
                    abs(v) < 0.05 ? "Calm" : (v < 0 ? "← \(Int(abs(v) * 100))" : "\(Int(v * 100)) →")
                }
                if kind != .fireworks {
                    Toggle("Swirls away from the pointer", isOn: $settings.snow.interactsWithPointer)
                    Toggle("Shake the pointer for a gust of wind", isOn: $settings.snow.gusts)
                }
            }

            Section {
                Toggle("Snow settles on top of windows", isOn: $settings.snow.settlesOnWindows)
                SliderRow(title: "Drift depth", value: $settings.snow.drift, range: 4...30) { String(format: "%.0f pt", $0) }
                    .disabled(!settings.snow.settlesOnWindows)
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
                     ? "Move a window to shake its snow off. A gust blows snow off everything. The robin flies off if you come too close."
                     : "Only snow settles. Switch to the Christmas or Hanukkah theme to see it.")
                    .foregroundStyle(.secondary)
            }
            .disabled(kind != .snow)

            Section {
                Toggle("Northern lights after dark", isOn: $settings.prefs.northernLights)
            } header: {
                Text("Night sky")
            } footer: {
                Text("A soft aurora shimmers along the top of the screen from sunset until 7am, glowing through the menu bar. With your town set, it follows the real sunset.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Snow when it's snowing outside", isOn: $settings.prefs.snowFollowsWeather)
                    .disabled(settings.prefs.place == nil)
                if settings.prefs.place == nil {
                    Text("Add your town in the General tab first.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if !conditions.weatherSummary.isEmpty {
                    Label(conditions.weatherSummary, systemImage: conditions.weatherSnowing ? "cloud.snow" : "cloud")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Real weather")
            } footer: {
                Text("While it's snowing where you are, snow falls on your screen too, with the real wind direction, even when the switch above is off.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Restore Effect Defaults") { settings.snow = SnowStyle() }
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
                     ? "Add your town in the General tab for real sunset times. Until then, sunset counts as 16:00."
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
    @ObservedObject var settings: AppSettings
    @ObservedObject var status: SystemStatus
    @ObservedObject var conditions: Conditions
    @ObservedObject var updater: Updater
    @ObservedObject var link: TwinkleLink

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Town or city", text: $conditions.locationQuery)
                        .onSubmit { conditions.findLocation() }
                    Button("Find") { conditions.findLocation() }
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
                        Button("Preview") {
                            NotificationCenter.default.post(name: .twinkleReceived, object: settings.prefs.senderName)
                        }
                        .help("See what a twinkle looks like when it arrives, on this Mac only")
                        Spacer()
                        Button("Unpair") { settings.prefs.twinkleCode = nil }
                    }
                } else {
                    Button("Create a Pairing Code") { settings.prefs.twinkleCode = TwinkleLink.newCode() }
                    HStack {
                        TextField("Or type the code from the other Mac", text: $link.codeEntry)
                            .onSubmit { pair() }
                        Button("Pair") { pair() }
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
                Text("Create a code on one Mac and type it into Twinkle on the other. Then “Send a Twinkle” in the menu makes the other Mac's lights pulse like a heartbeat, with a shower of hearts and your name. It goes through ntfy.sh, a free messaging service: only your name and a random code are sent.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Countdown and fireworks at midnight on New Year's Eve", isOn: $settings.prefs.newYearShow)
                Button("Preview the Midnight Show") {
                    NotificationCenter.default.post(name: .twinklePreviewNewYear, object: nil)
                }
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
                Toggle("Christmas countdown in the menu", isOn: $settings.prefs.showCountdown)
                Toggle("Hide from screen sharing and screenshots", isOn: $settings.prefs.hideFromCapture)
                Toggle("Save energy on battery", isOn: $settings.prefs.energySaver)
                Toggle("Open Twinkle when you log in", isOn: Binding(
                    get: { status.launchAtLogin },
                    set: { status.setLaunchAtLogin($0) }
                ))
            } footer: {
                Text("Saving energy halves the frame rate while you're on battery or in Low Power Mode.")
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

            Section {
                Button("Quit Twinkle") { NSApp.terminate(nil) }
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
