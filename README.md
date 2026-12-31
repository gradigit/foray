<img src="docs/icon.png" width="128" alt="Foray's icon: blue light rising over a dark, curved horizon">

# Foray

The free, open-source launcher for the Mac. Fast, native, and your coding agent can set it up for you.

https://github.com/user-attachments/assets/a6fc93ef-bf5b-4179-8cf9-322c5a9d4d85


Press a key, type a few letters, press Return. It opens apps, projects, browser tabs, windows, settings and links, does sums, starts timers, and learns what you pick. English and Korean both work, whichever keyboard layout is on.

<img src="docs/search.png" width="750" alt="Foray with cal typed: a link, two apps, a folder and a web search">

- **Free, all of it.** Open source under the MIT licence, themes included. Read it, change it, keep it.
- **Fast.** Finding an app among 457 takes about 5 millionths of a second, and showing the results takes 1 to 3 thousandths. A display shows a new picture every 8 at best, so what you typed is there with the next one. [How fast, exactly](#how-fast).
- **Small and quiet.** One Swift app, no Electron, no account. It sends nothing anywhere, except a web search you ask for, today's exchange rates when you convert money, and GitHub when you choose Check for Foray Updates, or once a day if you turn that on.
- **Made for agents.** Every setting is in one JSON file that reloads by itself. Tell Claude Code or Codex "add a shortcut for our wiki" and it is there.

## Install

Foray needs macOS 27 or newer on Apple silicon. It is always made for the newest macOS.

1. Download the DMG from [Releases](https://github.com/gradigit/foray/releases/latest), open it, and drag Foray to Applications.
2. Open Foray. macOS says it can't check it for malicious software, because Foray is free and doesn't pay Apple for its approval. Click **Done**.
3. Open **System Settings → Privacy & Security**, scroll to the bottom, click **Open Anyway** next to Foray, and confirm with your password. This is only needed once.
4. Press **⌥Space** (Option–Space) to open and close it. **⌘,** opens Settings, where you can turn on Launch at login.

If you would rather not trust a download, [build it yourself](#build-it): it takes one command.

macOS asks for permissions when a feature needs them. **Settings → Permissions** shows which, and what for. You grant them once: every release is signed with the same certificate, so updates keep them.

**Updating:** type “update” in Foray. If you turn on the daily look, a new version waits in the footer. Foray checks the download's signature before it replaces anything.

## What to type

| Type | To |
| --- | --- |
| `chat gpt`, `gohstty` | open an app, typos included |
| a tab, window or folder name | switch to it (Chrome, Safari, Finder, Ghostty) |
| `lock`, `dark mode`, `empty trash` | run a system command |
| `lid`, `lid 2h` | keep the Mac running with the lid closed |
| `caf` | keep it from sleeping |
| `12*4`, `5 km to mi`, `20 usd to krw` | get an answer, and paste it with Return |
| `timer 10m` | start a timer |
| `: smile` | find an emoji |
| `k ` | see what uses the most CPU, and quit it |
| `/invoice`, `?notes` | find files, or Markdown and HTML, in your folders |
| `g cats` | search the web |
| `gh swift` | search GitHub; add links like this of your own |
| `claude myproject` | start Claude Code or Codex in a project |

The bottom line of the panel shows the keys for the selected row. **⌘K** lists everything you can do with it.

Some features need another app and stay hidden without it: [Ghostty](https://ghostty.org) for coding agents, [LiquidBar](https://github.com/gradigit/LiquidBar) for window layouts, Spotify for its controls.

## How fast

Measured on an M4 Mac in everyday use, December 2026. Lower is better.

| | Typical |
| --- | --- |
| Search 457 items | 0.005 ms |
| Search 5,457 items | 0.05 to 0.07 ms |
| The search in the film, 5,282 items on a less busy Mac | 0.018 ms |
| A letter, from key to finished drawing | 0.9 to 2.9 ms |
| Opening, once it is running | about 1 ms |
| Memory | about 22 MB at first, 32 to 34 MB after most of a day |
| Download | 2.7 MB |

These are Foray's own work. macOS and the display add theirs, as for every app. Measure your Mac with `--bench` and `--bench-keys classic`.

## Make it yours

Ask your agent. **Settings → Settings file → Copy Instructions** gives you a line to paste. Or use Settings, or edit `~/Library/Application Support/Foray/Settings/local.json` yourself; the [settings guide](.claude/skills/foray-settings/SKILL.md) lists every key.

<img src="docs/themes.png" width="750" alt="Four of the six themes: Clear, Glass, Last Light and Night Walk">

**Themes:** type `theme` and move through the list; the launcher changes as you go, Tab shows everything a theme looks like, and Return keeps one. Or have one made: tell your agent

> Design a Foray theme for me. Read ~/Library/Application Support/Foray/Settings/Themes/AGENTS.md first. I want: a rainy evening in Seoul

A theme is a folder with colours, an icon and a small shader for its living scene. Foray shows every change the moment it is saved. The comet in the film was made this way; it is sped up there, and is not one of the six that come with Foray. Good ones are welcome here as pull requests, in [Resources/Themes](Resources). [How to make one](.claude/skills/foray-theme/SKILL.md).

**Lid closed:** macOS allows this only to an administrator, so it needs a one-time rule, which Settings → Permissions copies for you. It stops at the time you set, under 20% battery, or when Foray quits. A Mac working in a closed bag gets hot.

## Build it

With Xcode or its command line tools:

```sh
swift test
scripts/build-app
open build/Foray.app
```

Your own builds are signed with your Apple certificate or one made for your Mac, so they are a different app to macOS than a release: it asks for permissions again when you switch, and in-app updates are off.

## Remove it

Quit Foray, then delete the app and `~/Library/Application Support/Foray`. If you set up lid-closed awake: `sudo rm /etc/sudoers.d/foray-pmset`.

## Help out

[CONTRIBUTING.md](CONTRIBUTING.md) says how to add a theme or a fix.

## Licence

Free to use, change and share under the [MIT licence](LICENSE). The fonts in Resources/Fonts are under the SIL Open Font License, each with its own copy. Foray is not connected to Apple, Spotify or any other company whose app it opens.
