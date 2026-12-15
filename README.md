# TopShelf

A notch dashboard for macOS that you own and can change. Touch the notch with the pointer and it opens; move away and it closes.

- **Home widgets**: pages of widgets you arrange yourself. Ships with Now Playing, Calendar, Agents, Timer, Weather and a file Shelf.
- **Now playing** from any app (Spotify, Music, browser tabs, podcasts), with artwork, scrubbing and transport controls.
- **Calendar**: what's next today, a countdown, and a Join button for Zoom / Meet / Teams links.
- **Image tools**: drop images on the notch to convert format, resize, squeeze under a file size, or remove the background.
- **Coding agents**: live status of Claude Code and Codex sessions, approve or deny permission prompts, and type a reply without leaving what you're doing.
- **Liquid Glass** panel on macOS 26 and later (a blurred panel on macOS 14 and 15), hanging from a black cap so it still reads as part of the notch.

## Arranging Home

- Click the sliders icon at the top right of Home to enter edit mode. Each widget shows arrows to move it, a size button, and a trash button; the bar underneath adds widgets and adds, renames or deletes pages.
- Switch pages by clicking a page name or swiping sideways with two fingers.
- Sizes: Small is half height (two smalls stack in one column), Medium is full height, Large is full height and wider.
- Drag a file onto the notch and it asks where it should go: the Shelf (hold it for later) or the image converter.

## Install

Requires macOS 14 or later.

### From a CI build

1. Open the repo's **Releases** page and download `TopShelf.zip` from **TopShelf (latest build)**. Every push to `main` replaces it.
2. Unzip it and move `TopShelf.app` to `/Applications`.
3. The build isn't notarized, so clear the download flag once, then open it:

```bash
xattr -dr com.apple.quarantine /Applications/TopShelf.app
```

```bash
open /Applications/TopShelf.app
```

### From source

Needs the Xcode Command Line Tools (`xcode-select --install`). No Xcode project required.

```bash
./scripts/build-app.sh --install
```

That compiles, bundles, copies to `/Applications` and launches.

## First run

1. **Calendar**: allow access when macOS asks. It reads whatever accounts are set up in the Calendar app.
2. **Agents**: open the notch, go to Settings (gear), and click **Install** next to Claude Code and/or Codex. This adds hook entries to `~/.claude/settings.json` and `~/.codex/hooks.json` (a one-time backup of each file is saved alongside as `*.topshelf-backup`). Sessions started after that report in. Codex asks you to review new hooks the next time it starts.
3. **Open at login**: toggle it in Settings.

macOS asks for Automation permission the first time you reply to an agent in Terminal or iTerm.

## How replying to agents works

| Where the agent runs | Approve / deny | Typed replies |
| --- | --- | --- |
| Terminal.app | Yes | Yes |
| iTerm2 | Yes | Yes |
| Any terminal inside tmux | Yes | Yes |
| Ghostty, Warp, VS Code terminal, Claude desktop app | Yes | Copies the reply and brings the terminal forward; press ⌘V |
| Claude Code cloud session (pinned by link) | n/a | Yes, via `claude -p ... --cloud <id>` |

Approvals go through the agents' official `PermissionRequest` hook. Typed replies have no official API, so TopShelf types into the terminal tab the session lives in.

Cloud sessions don't expose status through any documented API, so they show as pinned links with a message box rather than live status.

## Customizing

Everything is plain Swift and SwiftUI in `Sources/TopShelf`:

| Want to change | Look in |
| --- | --- |
| Size of the island, ear width, corner radii | `Notch/NotchController.swift` (`NotchMetrics`) |
| Hover / open / close behaviour | `Notch/NotchController.swift` |
| Colours | `Views/NotchRootView.swift` (`Theme`) |
| Add a new Home widget | a `case` in `WidgetKind` (`Home/HomeLayout.swift`), then draw it in `WidgetHost.content` (`Views/HomeView.swift`) |
| Default pages and widgets | `Home/HomeLayout.swift` (`defaultPages`) |
| How an existing widget looks | `Views/HomeView.swift` (music, calendar) and `Views/Widgets.swift` (the rest) |
| How see-through the glass is | `Views/NotchRootView.swift` (`Theme.glassTint`) |
| Timer presets | `Home/TimerModel.swift` (`presets`) |
| Which tab opens by default | `App/AppModel.swift` (`chooseTab`) |
| Image presets (sizes, file-size targets, formats) | `Images/ImageTools.swift` (`ImageOptions`, `OutputFormat`) |
| How agent events map to statuses | `Agents/AgentStore.swift` (`handle`) |
| Which terminals can be typed into | `Agents/TerminalBridge.swift` |
| Adding a setting | `Support/Prefs.swift` + `Views/SettingsView.swift` |
| Adding a tab | `NotchTab` in `Notch/NotchController.swift`, then a `case` in `ExpandedView` |

Preview UI changes without clicking around:

```bash
./scripts/build-app.sh && build/TopShelf.app/Contents/MacOS/TopShelf --smoke-test
```

That loads sample data, saves a PNG of every tab into `./smoke/`, and exits.

## Things to know

- **Permissions reset on rebuild.** Builds are ad-hoc signed, so macOS treats each one as a new app and asks for Calendar and Automation again. To avoid that, set `SIGN_IDENTITY` to a real signing certificate when running the build script.
- **System-wide now playing** relies on [MediaRemote Adapter](https://github.com/ungive/mediaremote-adapter) (BSD 3-Clause), because Apple restricts that data to its own processes. If a macOS update breaks it, TopShelf falls back to talking to Spotify and Music directly, and bumping `ADAPTER_COMMIT` in `scripts/build-app.sh` usually restores full coverage.
- **Weather** comes from [Open-Meteo](https://open-meteo.com), which needs no account. The only thing sent is the latitude and longitude of the city you set in Settings.
- **Uninstall**: click Remove for each hook in Settings, quit, delete the app, then `rm -rf ~/.topshelf`.
