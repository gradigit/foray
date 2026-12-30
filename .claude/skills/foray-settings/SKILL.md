---
name: foray-settings
description: Changes the settings of Foray, a Mac launcher, by editing its JSON file, such as adding a shortcut, a quicklink, a hotkey or an agent alias, replacing Spotlight, or turning on lid-closed awake. Use when the user wants Foray set up, customised or fixed. Not for changing Foray's code.
---

# Foray settings

Foray is a Mac launcher. Everything it can be told is in one file, which the running app reloads within a second of a save:

`~/Library/Application Support/Foray/Settings/local.json`

A file it rejects changes nothing: the last good settings stay on, with a warning in the panel. `commands.json` beside it only shows
the defaults and is rewritten by updates; never edit that one.

## Change a setting

1. Edit `local.json`, keeping keys you don't know. If it is missing, open Foray once.
2. Check it, and fix what it names:

```sh
/Applications/Foray.app/Contents/MacOS/Foray --check
/Applications/Foray.app/Contents/MacOS/Foray --search wiki     # what a query finds, best first
/Applications/Foray.app/Contents/MacOS/Foray --login on        # open at login; off turns it off
```

   Hotkeys are only tried by the running app, so ask the user to press a new one.

```json
{"name": "Team wiki", "target": "https://example.com/wiki", "aliases": ["wiki"], "key": "ctrl+option+w"}
```

| Key | What it does |
| --- | --- |
| `toggle` | The hotkey that opens Foray: modifiers `cmd` `ctrl` `option` `shift`, joined with `+` |
| `commands` | Quicklinks. `target` is an `https://` link, an app, a file or a folder (`~` works, and it must exist). Never a shell command. A link with `?q={query}` takes words after its alias. Aliases are unique across the file; `key` is optional |
| `agents` | Words that start a coding agent in a project, each `{"word", "name", "resume", "continue"}`. They are typed into a new Ghostty tab, so the user's shell aliases work. `word` and `resume` are single words that run as they are; to run something longer, add `command` or `resumeCommand` |
| `projectFolders` | Folders whose subfolders are projects, default `["~/Projects"]` |
| `folders` | Folders searched by `/name` and `?document` |
| `searchPrefix`, `searchURL`, `altSearchURL`, `commandBrowser`, `optionBrowser` | Web search. Browsers are bundle ids |
| `excludedApps`, `disabledFeatures` | Apps to hide by name; built-in groups to turn off: `system` `caffeinate` `nightShift` `spotify` `media` `folders` `processes` `calculator` `emoji` `timers` `windows` `warmAgent` |
| `theme` | The look: `glass`, `last-light`, `condense`, `night-walk`, `classic`, or a folder in `Themes`. To design one, read `Themes/AGENTS.md` |
| `rows`, `adaptive`, `korean`, `glossy`, `lidAwakeMinBattery` | 4 to 8 rows; learn from use; match Korean typed on an English layout and back; dark gloss; battery % at which lid-closed awake stops |

If `agents` is missing, the words are `claude` and `codex`. Look at the user's shell config for aliases they already use before
suggesting others.

**Replacing Spotlight:** `cmd+space` works as `toggle` only after the user turns Spotlight's shortcut off, in System Settings →
Keyboard → Keyboard Shortcuts → Spotlight.

## Needs another app

These stay hidden until it is installed: coding agents (Ghostty), window layouts (LiquidBar), Spotify controls (Spotify).

## Lid-closed awake

`lid` in the panel keeps the Mac running with the lid closed, `lid 2h` for a time. It stops by itself at the time limit, under 20%
battery, or when Foray quits. An update carries it on. macOS allows this only to an administrator, so it needs one rule that permits exactly these two
commands without a password. Settings → Permissions copies the command, or show it here. The user runs it themselves; it changes who
may do what on their Mac:

```sh
rule=$(mktemp) && echo "$(id -un) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0" > "$rule"
sudo visudo -cf "$rule" && sudo install -m 0440 -o root -g wheel "$rule" /etc/sudoers.d/foray-pmset; rm "$rule"
```

(In fish, run it inside `bash`; the command copied from Settings works anywhere.) Check the file with `visudo` before installing it, as above: a broken file there can lock `sudo`.
If they set `disablesleep` by hand before, `sudo pmset -a disablesleep 0` first, so that Foray is what turns it on and off. A Mac
running in a closed bag gets hot; say so.

To undo: `sudo rm /etc/sudoers.d/foray-pmset`.

## Permissions and updates

**Settings → Permissions** (⌘, in the panel) shows what macOS has to allow. Only the user can grant those, once: updates come from
**Settings → General → Check for Updates** and keep them.
