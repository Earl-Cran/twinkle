# Twinkle

Festive lights for the Mac menu bar, with snow that settles on your windows, a visiting robin, a snowman, themes for other holidays and a New Year's Eve fireworks show. It's an original app, drawn entirely in code, and it doesn't ask for any special permissions.

## Install

Twinkle is published at **[github.com/Earl-Cran/twinkle-releases](https://github.com/Earl-Cran/twinkle-releases)**, which has the download and a one-line install command:

```
curl -fsSL https://raw.githubusercontent.com/Earl-Cran/twinkle-releases/main/install.sh | bash
```

It runs on any Mac, Apple silicon or Intel, with macOS 14 or newer. Once it's installed, Twinkle checks for new versions a few times a day. When there's one it shows what's new, and one click installs it.

## Features

**Lights**
- **Menu bar lights** on every display, hanging in loops from the bottom of the menu bar, and optionally a smaller string **along the Dock** (no permission needed: the Dock's size is estimated).
- **14 bulb styles:** Classic, Fairy Lights, Festoon, Icicles, Stars, Hearts, Snowflakes, Pumpkins, Stars of David, the new year's digits, Four-Leaf Clovers, Easter Eggs, Ghosts and Cocktails. Each theme picks the bulbs that suit it.
- **On the desktop only**, if you like: lights and snow can sit behind your windows.
- **13 colour palettes**, including Custom, and **7 patterns** with adjustable speed.
- **Push the lights aside with the pointer.** They swing out of the way, then spring back.
- **Little touches:** a sparkle on the hour, optional dimming late at night, and a colourful menu bar icon that twinkles along.

**Themes and effects**
- **Themes:** Christmas, Halloween, New Year's Eve, Hanukkah, Diwali and Valentine's Day. Each sets the colours, the bulbs and what falls: snow, autumn leaves, fireworks or hearts. It can also change with the calendar.
- **Snowflake styles:** soft, crystals, stars, plates or a mix, in white or the lights' colours.
- **Settling snow** builds up on the tops of windows, along the top of the Dock and along the bottom of the screen. Move a window and its snow pours off.
- **Gusts:** shake the pointer quickly from side to side and a gust blows snow off everything.
- **A robin** visits snowy window edges. **A snowman** builds itself once the snow is deep. Touch it and it falls apart.
- **Real weather:** add your town and it snows on screen whenever it's snowing outside. Frost creeps in from the corners when it's freezing (the pointer melts it), and raindrops gather on the glass when it's raining, if you like.
- **Santa's sleigh:** after dark on Christmas Eve, a sleigh and four reindeer cross the top of the screen every so often, trailing gold sparkles.
- **Christmas morning:** on Christmas Day, snow and gold stars greet you with "Merry Christmas!" the first time you use your Mac.
- **Halloween night:** bats flit across the screen after dark, and pumpkin lights flicker like candles.
- **New Year's Eve:** a countdown from 23:59:50, then "Happy New Year!", an opening salvo and a minute and a half of fireworks (rings, willows, glitter, crossettes and more), ending in a grand finale.

**Everyday**
- **Schedule:** only during the festive season, only in the evening, or both.
- **Pause** from the menu for half an hour, an hour or until tomorrow. Twinkle also steps aside by itself during full-screen films, games and slideshows, and while your camera is on for a video call.
- **Special days:** add birthdays and anniversaries, and on the day balloons and confetti greet you and the lights wear party colours. Days coming up in the next week show in the menu. The dates stay on that Mac and are never sent anywhere.
- **A countdown beside the menu bar icon:** days to Christmas through December, or to the next birthday or anniversary from a month before, or whichever comes first.
- **Focus timer:** start one from the menu and the bulbs go out one by one as it runs down, with the minutes left beside the icon. When it ends the lights sparkle: time for a break.
- **Meeting reminders**, if you switch them on: a few minutes before anything in your calendar, the lights pulse gently and its name appears at the top of the screen. Needs Calendar access; the calendars are read on that Mac only.
- **Hide from screen sharing and screenshots**, a **battery saver** and **Open at login**. Steady lights rest when nothing's moving, to save energy.
- **Reduce Motion** is respected: slower snow, glowing rather than flashing lights, and gliding bats.
- **A welcome tour** for new installs, and **What's New** in the menu.
- **Keyboard shortcuts:** ⌃⌥L for the lights and ⌃⌥S for snow.
- **Sounds**, if you like: a chime when a twinkle arrives or a focus timer ends, a soft note before meetings, sleigh bells on Christmas morning and fireworks at New Year. All made in code, off by default and silent on calls.
- **Send a twinkle:** pair two Macs with a code, then make the other Mac's lights pulse like a heartbeat with a shower of hearts and your name. This goes through ntfy.sh, a free messaging service. Only your name and a random code are sent. If the other Mac is off, asleep or locked, the twinkle waits up to 12 hours and appears when someone's there, saying when it was sent. You get a note when it's been seen, and a **Twinkle back** button sends one straight back.
- **Notes, parties, goodnights and presents** for the paired Mac too. A goodnight shows a moon and stars, then puts that Mac's lights to sleep until 7am. A present waits, wrapped, until its day (Christmas Day unless you pick another), then sits in the corner of the screen to be unwrapped. These are sealed with AES-GCM using a key worked out from the pairing code, on a topic named after a fingerprint of the code, so ntfy.sh can't read them.
- **Shortcuts actions:** lights, snow, theme, colours, pattern, bulbs, pause, resume, focus timer and Send a Twinkle, ready to use in the Shortcuts app and with Siri.
- **Automation through `twinkle://` links** too, e.g. `twinkle://snow/toggle`, `twinkle://pause/60`, `twinkle://focus/25` or `twinkle://theme/halloween`.

## How new versions get published

Every change is built on a GitHub Mac by `.github/workflows/release.yml`, for both Apple silicon and Intel, and published to the public downloads repository, [Earl-Cran/twinkle-releases](https://github.com/Earl-Cran/twinkle-releases). That lets this code repository stay private. Publishing there uses a key stored in this repository's `RELEASES_TOKEN` secret, which can only change that one repository.

- **Test versions** come from the `beta` branch. Each push becomes a pre-release in the downloads repository, numbered `<VERSION>.<build>`, e.g. `1.2.1.57`. Only copies with **Get test versions first** switched on (Settings › Updates, off by default) pick these up. Switching it off goes back to the latest normal version.
- **Normal versions** come from `main`. When the number in `VERSION` is new, the workflow adds `downloads/Twinkle-<version>.zip` to the downloads repository, updates its `latest.json` and download page, and creates a release. Every copy offers the update within a few hours, or straight away with **Check Now**.
- **Release notes** live in `WHATSNEW.md`. Rewrite its bullet points before bumping `VERSION`: they go into `latest.json`, the release, the download page and the app, and appear in the update pop-up. The download page itself is `distribution/README.md`, and `install.sh` is copied across with it. Test versions show the latest commit's summary instead.

To try a change: push it to `beta`. To ship it: merge `beta` into `main` and bump `VERSION`. Any other branch is only built (by `check.yml`), never published, which is handy for catching mistakes.

## Building it yourself

You need macOS 14 or later and Xcode or the Command Line Tools (`xcode-select --install`).

```bash
./build.sh --install     # builds, copies to ~/Applications and launches
./build.sh --release     # also makes build/Twinkle-<version>.zip
./build.sh --universal   # Apple silicon + Intel (needs full Xcode)
```

## Notes

- Window positions come from the Window Server, which doesn't need Screen Recording permission. Twinkle reads where windows are, not what's in them.
- Weather and sunset times come from Open-Meteo (free, no account). Only your town and its coordinates are sent.
- The app is built for both Apple silicon and Intel (`./build.sh --universal`, which needs full Xcode). GitHub always builds it that way.
- Hiding from screen sharing works with screenshots and most calling apps. Some newer capture methods may still show the overlays.

## Project layout

```
Package.swift                 Swift package (executable target)
build.sh                      Builds and signs Twinkle.app (--install, --release)
VERSION                       Version number; bump it to publish
latest.json, downloads/       Published versions (written by the workflow)
Resources/                    Info.plist, app icon
Sources/Twinkle/
  main.swift, AppDelegate.swift       App start-up and wiring
  Settings.swift, Conditions.swift    Settings; schedule, battery, countdown, weather
  Strand.swift, BulbArt.swift         A string of lights
  MenuBarLights.swift, Overlay.swift  The lights along the menu bar
  Snow.swift, WindowLedges.swift      Snow, leaves, hearts, drifts, gusts
  Fireworks.swift, NewYear.swift      Fireworks and the midnight show
  Celebration.swift                   Special days and Christmas morning
  Bats.swift, Sounds.swift            Halloween bats; sounds made in code
  Sleigh.swift, Presents.swift        Santa's sleigh; presents and the note prompts
  Glass.swift                         Frost and rain on the glass
  WelcomeTour.swift                   The first-run tour
  FocusTimer.swift, Meetings.swift    The focus timer; pulses before meetings
  Toast.swift                         Short messages under the lights
  DockShape.swift                     Where the Dock is, for snow on it
  Intents.swift                       Shortcuts actions (indexed by build.sh)
  Robin.swift, Snowman.swift          The visitors
  TwinkleLink.swift                   Send a twinkle (pairing, ntfy.sh, heart shower)
  StatusMenu.swift, SettingsView.swift, URLCommands.swift, HotKeys.swift
  Updater.swift, WhatsNew.swift, LaunchAtLogin.swift, SystemStatus.swift, Geometry.swift
```
