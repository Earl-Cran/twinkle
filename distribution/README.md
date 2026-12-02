# Twinkle

Festive lights for the Mac menu bar, with snow that settles on your windows, a visiting robin, a snowman, themes for other holidays, special-day balloons and a New Year's Eve fireworks show. It's an original app, drawn entirely in code, and it doesn't ask for any special permissions.

**Latest version: {{VERSION}}**

## Install

The quickest way: open **Terminal** (in Applications › Utilities), paste this line and press Return.

```
curl -fsSL https://raw.githubusercontent.com/{{REPO}}/main/install.sh | bash
```

It downloads the latest Twinkle, checks it, puts it in your Applications folder and opens it, with no security warning to click through. Running it again reinstalls the latest version. You can read exactly what it does in [`install.sh`](install.sh).

Or install it by hand:

1. Download **[Twinkle {{VERSION}}](https://github.com/{{REPO}}/raw/main/downloads/Twinkle-{{VERSION}}.zip)** and unzip it.
2. Drag **Twinkle** into your Applications folder and open it.
3. macOS will block it the first time, because it isn't from the App Store or a registered developer. Go to **System Settings › Privacy & Security** and click **Open Anyway**.
4. If macOS says the app is damaged instead, run `xattr -cr /Applications/Twinkle.app` in Terminal and open it again.

It runs on any Mac, Apple silicon or Intel, with macOS 14 or newer. Once it's installed, Twinkle keeps itself up to date: when there's a new version it shows what's new, and one click installs it.

## What's new in {{VERSION}}

{{NOTES}}

---

This repository only holds the finished app. It's published here automatically each time there's a new version.
