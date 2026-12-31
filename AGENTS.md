# Working on Foray

A native Mac launcher in Swift. Users never need this file; changing settings is in .claude/skills/foray-settings/SKILL.md.

- `swift test` runs everything. `scripts/build-app` makes build/Foray.app. `scripts/test-signing` checks scripts/sign-app.
- Sources/Catalog ranks and matches, with no AppKit. The search itself is C (Sources/CatalogCore/core.c). Its rules are also written in Swift as `Catalog.reference`, in test builds only: change both, and CoreTests compares them. Sources/Foray is the app: Palette.swift is the panel, Keys.swift the hotkeys, Actions.swift the built-in commands, Home.swift the settings folder, Updater.swift the updates.
- Only the newest macOS is supported. When a new one is out, raise it in Package.swift, scripts/build-app, README.md and ci.yml, use what it brings, and delete what was for the last one. No `#available` fallbacks.
- Typing must stay instant: no disk, network or subprocess per keystroke. Keep the idle app free of polling.
- Keep Korean working: match on key codes and `Dubeolsik`, and test with composed text.
- A prefix with rows of its own (`k `, `: `) goes into both `update` and `showsApps` in Palette.swift, or a background reload replaces its rows with apps.
- Looks live in Sources/Foray/Themes. The launcher takes only colours and shapes from a theme, never anything that moves: typing must cost the same in all of them. Four are Swift; all others are folders read by CustomTheme.swift, from Resources/Themes (ours) and Settings/Themes (theirs). Its format is a promise to people's own themes: add keys, never change or remove one.
- `Foray --shot <theme> <folder>` draws the launcher, first run, updates and scenes without a window. Look at the pictures after any change to how things look. `scripts/theme-icons` redraws the bundled icons.
- `.build/debug/Foray --shot-live clear <folder>`: the real glass, which exists only on a display. Shows a launcher over made-up windows for about 15 seconds, takes no keyboard or clicks, and prints how long opening and typing take. Its pictures show your own apps and projects, so don't publish them.
- `Foray --bench-keys <theme> [folder]`: what opening, each letter and the arrow keys cost, typed through the real field on screen without taking the keyboard. Compare the instructions, which other programs don't disturb, and also the wall time: a drawing that waits for the display costs no instructions. `FORAY_PAUSE=0.004` types faster than the display refreshes. With a folder it photographs 42 searches, to compare two builds pixel by pixel (they show your own apps: don't publish them).
- Every command has a sign of its own in Icons.swift, on a tile whose colour says what kind it is. Foray's own rows wear its icon and say Foray, because macOS has settings and updates too.
- The app's icon is docs/icon.png, 1024 x 1024 with a clear margin. After changing it run `scripts/make-icon`, which writes Resources/Foray.icns for the app and for Foray's own rows, and look at it at 16 and 32 points in Finder. Each theme has an icon of its own besides.
- A row's words and icons are finished pictures (`Pictures` in Chrome.swift). Anything that changes how they look must be in the key, or call `Pictures.forget()`.
- A feature that needs another app is listed in Companions.swift and hides without it. THUD and Veil are the maintainer's own apps, not published: their code here does nothing for anyone else.
- A new setting goes into Settings, `Configuration`'s checks, the skill, and `Setting` in SettingsIndex.swift, which gives its row and the search their words. Every change in the window goes through `PreferencesModel.change`, which writes it at once or says why not.
- `Foray --shot <theme> <folder>` also draws every page of Settings, dark and light, without showing a window. Defaults go into commands.json and must work on any Mac.

## Releases

macOS remembers permissions by signature, so every release must be signed with the one certificate named in Updater.swift (`scripts/create-release-certificate` made it; the key stays with the maintainer). Raise VERSION, commit, run `scripts/build-app --release`, and attach build/Foray-<version>.dmg, .zip and their .sha256 files to a GitHub release tagged `v<version>`. The updater needs the ZIP under exactly that name.
