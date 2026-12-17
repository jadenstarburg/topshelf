# TopShelf

A notch dashboard for macOS that you own and can change. Touch the notch with the pointer and it opens; move away and it closes. On a trackpad, a two-finger swipe down on the notch opens it and a swipe up on the island's top strip closes it; up or sideways on a peek or notification dismisses it (Settings > General > Two-finger swipe: down opens, up closes).

- **Home widgets**: pages of widgets you arrange yourself. Ships with Now Playing, Calendar, Reminders, Agents, Inbox, Timer, Weather, a file Shelf and Clipboard history.
- **Reminders**: your open reminders from the Reminders app, soonest first. Click the circle to check one off; type in the box to add one, and a date in the text ("call the vet tomorrow at 3pm") becomes the due date. Each Reminders widget can show every list, one list or several: click its title (or right-click the widget) and tick the lists you want.
- **Now playing** from any app (Spotify, Music, browser tabs, podcasts), with artwork, scrubbing and transport controls. At Small or Medium (say, beside the wide calendar) it stacks: artwork across the top, title and artist under it, then the bar and controls. The button at the right of the controls shows where sound is going (speakers, headphones, AirPods, AirPlay) and lets you switch, like the Sound menu. The artwork glows in its own color, and bouncing bars in that color sit beside the notch while something plays (they're for show: macOS doesn't let apps read other apps' audio levels). Reduce Motion keeps them still.
- **Calendar**: what's next today, a countdown, and a Join button for Zoom / Meet / Teams links. From 15 minutes before your next meeting with a video link, the closed notch shows an orange countdown ("14m", then "0:45"). From two minutes before it starts, the left ear becomes a Join button you can click without opening the island, and it stays (the right ear says "Now" once the start has passed) until you join, swipe it away, or the meeting ends. Nothing about a meeting slides out below the notch. While you're in the meeting the countdown turns green and counts to its end. Both are under Settings > Calendar > Meeting countdown and Join, and the countdown shows on the pill on other displays too. At Wide, the Calendar widget shows the month grid beside the agenda.
- **Coding agents**: live status of Claude Code and Codex sessions, approve or deny permission prompts, and type a reply without leaving what you're doing.
- **Inbox and Notifications**: two tabs. Inbox (tray) holds people writing to you: your text messages, with replies to iMessage / SMS typed right there, and email notifications from Mail, Notion Mail, Outlook, Spark and similar apps, plus Gmail and Outlook on the web. Notifications (bell) holds everything else apps announce. Both flash under the notch as they arrive; unread counts show as dots on the tab bar, never on the collapsed notch. The Inbox shows only unread by default; flip the switch in the tab (or Settings > Inbox) to see everything.
- **Claude Duet**: Duet's replies flash under the notch and list in the Notifications tab like any other notification, and the Claude Duet widget on Home brings the Duet app forward in one click. Chatting with Duet inside the notch isn't possible: Duet has no API, URL scheme or Shortcuts support for other apps to use.
- **External displays**: Settings > General > Show on keeps the island on the built-in display (the default), moves it to whichever display the pointer is on, or follows the display you're working in. On a display without a notch it rests as a small pill in the menu bar while something is playing or running, and disappears otherwise.
- **Peeks**: a slim strip slides out under the notch for a few seconds when a new song starts, a timer finishes, the charger is plugged in or out (with its wattage and the time left on battery), or the battery drops to 20% and 10%. Changing the volume or screen brightness shows a level bar there too (Apple's own indicator still appears; hiding it would need the Accessibility permission). Each can be turned off in Settings > Music & system.
- **Settings** is a list of categories down the left (General, Home, Calendar, Music & system, Inbox, Agents) with the chosen one beside it.
- **Liquid Glass** panel on macOS 26 and later (a blurred panel on macOS 14 and 15), hanging from a black cap so it still reads as part of the notch.

## Arranging Home

- Click the sliders icon at the top right of Home to enter edit mode. Each widget shows arrows to move it, a size menu, and a trash button; the bar underneath adds widgets and adds, renames or deletes pages.
- Switch pages by clicking a page name or swiping sideways with two fingers.
- Sizes, for every widget: Small is narrow, Medium is the usual width, Large is wider, Wide takes most of the island. Any of them can also be Half height (the last item in the size menu): two half-height widgets of the same width next to each other stack in one column, so two Wide ones can sit one above the other. Sizes that wouldn't fit on the page are greyed out in the menu. Many pages scroll sideways in the header.
- The island fits each page: a page with only a few widgets gets a narrower island, and a page of only half-height widgets that fit in one row (side by side) a half-height one. Settings > General > Fit the island to each Home page turns this off.
- Settings > General > Close after sets how long the island waits once the pointer leaves, and Stay open until I close it keeps it open until you click the X at the end of the tab bar.
- Drag a file or image towards the notch and the island opens before you reach the top of the screen; drop it anywhere on the island and it goes on the Shelf. Opening early means you let go before the screen edge, where macOS would start Mission Control. If Mission Control still gets in the way, turn off System Settings > Desktop & Dock > "Drag windows to top of screen to enter Mission Control".
- **Timer**: drag the minute ruler sideways to set the length (up to 12 hours), then Start Timer. The gear shows quick presets.
- **Calendar & Reminders**: a month grid with today in red beside the next seven days from the day you pick, events and reminders together in time order. Click a reminder's circle to finish it; the + adds a reminder in plain words ("call the vet tomorrow at 3pm"). Use the **Wide** size for the grid; narrower sizes show just the list. In the Wide size, drag the line between the month and the list to give either side more room; double-click it to go back to the default.
- **Clipboard**: the last 20 things you copied (text, links, images, files); click one to put it back on the clipboard. Kept in memory only, so quitting TopShelf forgets it, and anything a password manager marks as a password is never kept. macOS asks before an app reads the clipboard, so click **Allow…** on the widget once and set TopShelf to **Always Allow** in System Settings > Privacy & Security > Paste from Other Apps; until then it records nothing. Settings > General turns it off.
- **Shelf**: AirDrop everything on it from the AirDrop button, or one file from its right-click menu; the island stays open while the AirDrop window is up. Right-click an image for **Convert to** (PNG, JPEG, HEIC, TIFF, and WebP where your macOS can write it) or **Remove background** (on-device, the same subject lifting as Photos; saves a transparent PNG). The result appears next to the original as a new item, named like `photo.jpg` or `photo-no-bg.png`, ready to drag out; the original is never changed. Animated GIFs and other multi-page images can't be converted. Items leave the shelf after a day (Settings > Home: 1 hour to 1 week, or never). Leaving the shelf never touches your own files; the only things deleted are TopShelf's own copies (an image dragged in from a browser, or a Convert or Remove background result), and those go to the Trash.

## Install

Requires macOS 14 or later.

### From a CI build

1. Open the repo's **Releases** page and download `TopShelf.zip` from **TopShelf (latest build)**. Every push to `main` replaces it.
2. Unzip it and move `TopShelf.app` to `/Applications`.
3. The build isn't from the App Store or a registered Apple developer, so macOS blocks it the first time. Open it once, then go to **System Settings > Privacy & Security**, scroll down, click **Open Anyway** and confirm. Or, from Terminal, clear the download flag and open it:

```bash
xattr -dr com.apple.quarantine /Applications/TopShelf.app
```

```bash
open /Applications/TopShelf.app
```

4. Type your city in **Settings > Home > Weather** for the weather widget. Everything else (layout, tabs, permissions) is per Mac; nothing is shared between computers or people.

### Updating

TopShelf updates itself. Once a day it asks GitHub whether a newer build than yours is out (Settings > General > Updates; turn off **Daily** to only check when you click **Check**). When one is, click **Update**: it downloads `TopShelf.zip`, checks the new app is signed by the same certificate as the one you're running (and refuses it otherwise), swaps it in, and relaunches. Your settings and permissions stay. If anything goes wrong, the copy you have is left as it was.

Builds from before the updater existed can't do this, so download `TopShelf.zip` by hand once more, as in the steps above. After that, updates come from inside the app.

### Working on it with Claude Code on your Mac

Clone the repo, start Claude Code in the folder, and ask for changes; it rebuilds and relaunches the app after each one, so there's nothing to download. `CLAUDE.md` holds the project notes it needs. Set up signing first (see "Things to know") so your permissions survive each rebuild.

### From source

Needs the Xcode Command Line Tools (`xcode-select --install`). No Xcode project required.

```bash
./scripts/build-app.sh --install
```

That compiles, bundles, copies to `/Applications` and launches.

## First run

1. **Calendar**: allow access when macOS asks. It reads whatever accounts are set up in the Calendar app.
2. **Agents**: open the notch, go to Settings (gear) > Agents, and click **Install** next to Claude Code and/or Codex. This adds hook entries to `~/.claude/settings.json` and `~/.codex/hooks.json` (a one-time backup of each file is saved alongside as `*.topshelf-backup`). Sessions started after that report in. When one finishes its turn, a toast under the notch shows its last reply; click it to open that session (Settings > "Show when an agent finishes"). Otherwise their status shows only in the Agents tab and widget; turn on Settings > "Agent alerts outside the Agents tab" for alerts in the notch, a strip on Home and popping open. Codex asks you to review new hooks the next time it starts.
3. **Open at login**: toggle it in Settings.

macOS asks for Automation permission the first time you reply to an agent in Terminal or iTerm.

## Inbox: notifications and texts

macOS has no API that lets one app see another app's notifications or your messages, so the Inbox reads the two local databases where macOS keeps them. That needs **Full Disk Access**:

1. Open the Inbox tab (tray) and click **Open Full Disk Access**.
2. Click **Show TopShelf in Finder**, drag TopShelf into the list in System Settings, and switch it on.
3. Click **Relaunch**.

The first time, macOS also asks for Contacts (to show names instead of numbers) and, on your first reply, for permission to control Messages.

- **Getting them instead of the normal banners.** An app can't suppress macOS's banners, so turn them off yourself for the apps you want here: System Settings > Notifications > pick the app > alert style **None** (leave "Show in Notification Center" on). The app's notifications then arrive silently and TopShelf shows them. Settings > Inbox > **Banner styles** jumps to that pane.
- **Reaching for a toast** opens the island on that item. For a text, that's the thread with a reply box.
- **Replies** are sent by the Messages app itself, to the existing conversation, so it picks iMessage, SMS or RCS exactly as it would if you typed there. Starting a brand-new conversation isn't supported.
- **Mute app** on a notification stops that app flashing in the notch; it still lists in its tab.
- **An email app landing in Notifications?** Add its bundle identifier to `mailApps` in `Inbox/InboxModel.swift`.
- **Limits.** Hiding something in TopShelf doesn't clear it from Notification Center, and reading a text here doesn't mark it read in Messages; macOS offers no way to do either. Nothing is sent anywhere: both databases are read on your Mac only.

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
| Low-battery thresholds, charger and battery peeks | `System/PowerModel.swift` (`lowThresholds`), wording in `App/AppModel.swift` (`powerPeek`) |
| Which tab opens by default | `App/AppModel.swift` (`chooseTab`) |
| Where notifications and texts are read from | `Inbox/Sources.swift` |
| What counts as unread, what gets a toast, which apps count as email | `Inbox/InboxModel.swift` |
| Collapsed island not matching your notch | Settings > Notch height (nudges it a point at a time) |
| How tall the island may get | Settings > Max height, or `NotchMetrics` in `Notch/NotchController.swift` |
| How agent events map to statuses | `Agents/AgentStore.swift` (`handle`) |
| Which terminals can be typed into | `Agents/TerminalBridge.swift` |
| Update checks, what counts as newer, the signature check | `Support/Updater.swift` and `Support/UpdateInstaller.swift` |
| Adding a setting | `Support/Prefs.swift` + `Views/SettingsView.swift` |
| The app icon | `scripts/make-icon.swift` (shapes and colours) and the fill colour in `scripts/make-icon.sh`; run `./scripts/make-icon.sh` (needs Xcode), then rebuild. `Resources/AppIcon.icon` also opens in Icon Composer |
| Adding a tab | `NotchTab` in `Notch/NotchController.swift`, then a `case` in `ExpandedView` |

Preview UI changes without clicking around:

```bash
./scripts/build-app.sh && build/TopShelf.app/Contents/MacOS/TopShelf --smoke-test
```

That loads sample data, saves a PNG of every tab into `./smoke/`, and exits.

## Things to know

- **Permissions survive updates** because release builds are signed with one self-signed certificate, stored as the `SIGNING_P12` repository secret. macOS remembers permissions for "TopShelf signed by that certificate", so a new build keeps them. Builds made without the secret (a fork, or `./scripts/build-app.sh` on your own Mac) are ad-hoc signed and macOS treats each one as a new app. To build on your own Mac with the same identity, run `./scripts/make-signing-cert.sh --install` once and paste the value it copies into the `SIGNING_P12` secret; `build-app.sh` then signs local builds with it automatically.
- **The first download still needs the `xattr` command** (or Open Anyway); updates the app installs itself don't. Skipping that requires Apple notarization, which needs a paid Apple Developer account.
- **System-wide now playing** relies on [MediaRemote Adapter](https://github.com/ungive/mediaremote-adapter) (BSD 3-Clause), because Apple restricts that data to its own processes. If a macOS update breaks it, TopShelf falls back to talking to Spotify and Music directly, and bumping `ADAPTER_COMMIT` in `scripts/build-app.sh` usually restores full coverage.
- **Weather** comes from [Open-Meteo](https://open-meteo.com), which needs no account. The only thing sent is the latitude and longitude of the city you set in Settings.
- **Uninstall**: click Remove for each hook in Settings, quit, delete the app, then `rm -rf ~/.topshelf`.

## License

TopShelf is under the MIT License (see `LICENSE`).

It bundles [MediaRemote Adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg and contributors for system-wide now playing, under the BSD 3-Clause License. Its notice ships inside the app at `Contents/Resources/MediaRemoteAdapter-LICENSE.txt`.
