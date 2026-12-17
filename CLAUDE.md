# TopShelf

A macOS notch dashboard for one person (the repo owner). Touch the notch and it opens; move away and it closes. Swift + SwiftUI + AppKit, built with Swift Package Manager, no Xcode project. `README.md` is the user-facing guide, including a "which file to edit" table. This file is what you need to work on it.

## Working loop on the owner's Mac

```bash
./scripts/build-app.sh --install
```

Builds, replaces `/Applications/TopShelf.app`, relaunches. Do this after every change so the owner sees it. About 20 seconds.

To check your own work before handing it over, render every screen with sample data and look at the PNGs:

```bash
./scripts/build-app.sh && build/TopShelf.app/Contents/MacOS/TopShelf --smoke-test
```

Screenshots land in `./smoke/` (quit the running TopShelf first; a second copy exits immediately). They are transparent PNGs of the panel, so the glass background does not show; for the glass, take a real screen capture.

**Look at every screenshot your change could touch, including `collapsed.png` and `toast.png`.** A layout bug shipped once because only the open-state images were reviewed.

## Signing: do this before the first local build

macOS ties privacy permissions (Full Disk Access, Calendar, Reminders, Contacts, Automation) to the signing identity. Releases from GitHub are signed with a self-signed certificate held in the `SIGNING_P12` Actions secret. Local builds must use the same certificate or every build resets the owner's permissions.

```bash
./scripts/make-signing-cert.sh --install
```

That creates a certificate in the login keychain (`build-app.sh` finds it automatically) and puts the matching secret value on the clipboard. The owner then has to paste it into the `SIGNING_P12` secret on GitHub; say so, and wait for them. The first build with a new certificate asks for all permissions once more; after that they stick. If `build-app.sh` prints "ad-hoc signed", stop and fix signing before installing over the owner's copy.

## Releases

Every push to `main` runs `.github/workflows/build.yml` on a macOS runner: build, sign, smoke test, publish a rolling `latest` release with `TopShelf.zip` and the screenshots. The repo is public (since 2026-12-16), so Actions minutes are free, but each push still replaces the release friends download from, so don't push speculative commits. Never commit keys, certificates or personal details: everything pushed is world-readable. The owner has no terminal habit; give them exact steps and the release link, not git instructions.

## In-app updater

`Support/Updater.swift` (state, daily check, Settings > General > Updates row, `Prefs.autoUpdateCheck`) drives `Support/UpdateInstaller.swift` (pure Foundation + Security: parse, compare, unzip, verify, swap). `build-app.sh` stamps `TopShelfCommit`, `TopShelfBuildTime` (epoch seconds) and `TopShelfRepository` (from `GITHUB_*` in CI, git locally) into Info.plist; nothing names the owner in code. The check is an anonymous GET of `api.github.com/repos/<repo>/releases/tags/latest`.

- "Newer": never for a build without a stamp; not if the release's `target_commitish` equals our commit; otherwise only if `TopShelf.zip`'s `updated_at` is more than 30 minutes after our build time (CI uploads up to ~20 minutes after it stamps, and the owner builds locally just before pushing). A local build made after the release is never offered an update.
- Signer check: the downloaded app must pass `SecStaticCodeCheckValidity` (strict, nested code, all architectures) against the running app's designated requirement (bundle id + leaf certificate), and its leaf certificate must be byte-identical. An ad-hoc signed running copy can't update. Changing the signing certificate breaks updates for everyone on the old one, as well as their permissions.
- Swap: unzip with ditto into a scratch folder on the app's volume, rename the old app to `.TopShelf-previous.app` beside it, rename the new one in, relaunch through a detached `/bin/sh` that waits for this process to exit (and puts the old copy back if `open` fails). The new app deletes `.TopShelf-previous.app` on start. Refuses if the app's folder isn't writable.
- The unzip, signature and swap steps were tested against copies of a local build; a real release-to-release update over the network has never been verified.

## Keeping GitHub in sync (the owner wants this; don't ask each time)

Every change made on the owner's Mac must end up on GitHub. Once a change is built, installed and checked, commit it to `main` without asking; this clone has a post-commit hook (`scripts/git-hooks/post-commit`) that pushes `main` to `origin` in the background. One commit per finished change, not per experiment, since each push rebuilds the public release. After committing, check `.git/auto-push.log` is empty or confirm with `git status -sb` that `main` isn't ahead of `origin`; if the push failed, fix it and push by hand.

In a fresh clone, turn the hook on once:

```bash
git config core.hooksPath scripts/git-hooks
```

## Layout of the code

| Folder | What lives there |
| --- | --- |
| `Sources/TopShelf/Notch` | The panel, hover state machine, sizes (`NotchMetrics`), toast and tab definitions |
| `Sources/TopShelf/Views` | All SwiftUI. `NotchRootView` is the root and holds `Theme`; one file per tab; `Widgets.swift` for Home widgets |
| `Sources/TopShelf/Home` | Widget layout model (`HomeLayout`, `WidgetKind`) and the timer, weather, shelf, reminders, clipboard models |
| `Sources/TopShelf/Inbox` | Notification and Messages readers (`Sources.swift`), `InboxModel`, Duet helper |
| `Sources/TopShelf/Agents` | Hook server, hook installer, session store, terminal typing, cloud sessions |
| `Sources/TopShelf/Music`, `Calendar` | One model each |
| `Sources/TopShelf/System` | Hardware and system state: `PowerModel` (battery and charger, IOKit), `LevelsModel` (volume via CoreAudio, brightness via private DisplayServices), `AudioOutputModel` (list and switch sound outputs, CoreAudio) |
| `Sources/TopShelf/App` | `AppModel` (wires everything), `AppDelegate`, `SmokeTest` |
| `Sources/topshelf-hook` | Tiny CLI that agent hooks run; forwards to the app over a unix socket |

Adding a Home widget: a `case` in `WidgetKind`, a view, and a `case` in `WidgetHost.content`. Give new widgets sample data in `SmokeTest` so they appear in a screenshot.

## Code conventions that matter here

- The repo is meant to be shareable (MIT, `LICENSE`). Keep the owner's personal details (town, names, accounts, paths) out of code and defaults; their own values live in their Mac's preferences.

- Swift 5 language mode on purpose. No `async`/`await`, no `@MainActor` annotations on our own types; hop threads with `DispatchQueue`. This sidesteps strict-concurrency errors.
- Never mutate a captured local `var` inside a dispatched closure; use `Box` (in `Support/Shell.swift`).
- Timer and NotificationCenter targets must be `NSObject` subclasses.
- `private` stored properties in a `View` must be property wrappers with defaults (`@State private var x = ...`), or the memberwise initializer becomes private.
- Run AppleScript through `Shell.appleScript` with arguments passed as `argv`, never string-interpolated.
- Comments explain why, in plain language; the owner reads this code to customize it.

## Layout gotchas

- The island is a `ZStack` with a fixed frame. Any child whose minimum size exceeds that frame makes the stack overflow and re-centre, shifting everything. Keep oversized layers out of the collapsed state (see `IslandBackground`).
- Widgets get their usable height and width from `@Environment(\.widgetHeight)` and `@Environment(\.widgetWidth)` and must degrade when either is small. Usable height is about 160 pt at the default setting on a 13-inch screen; a Small (narrow) widget is about 100 pt wide inside, a Wide one about 450. Check new widget work against the `sizes-*` and `fit-*` smoke screenshots (`TOPSHELF_SMOKE_ONLY=sizes` renders just those).
- The island's open size is `state.openSize`, which `NotchController.applyFit` narrows (and halves, for a page of only Short widgets) to fit the Home page. Size anything inside the island from `state.openSize`, never from `NotchMetrics.maxOpenSize`. The panel stays full size; the clear margin lets clicks through.
- The smoke test sets `layout.persists = false` before adding sample pages. Keep it first: on the owner's Mac the smoke test reads and would otherwise save over their real layout.
- The panel is click-through while collapsed (`ignoresMouseEvents`). Nothing in the collapsed island or a toast can be clicked; reaching for it opens the island instead. The one exception is the meeting Join button in the left ear: while the pointer is over that ear (`NotchController.joinRect`) the panel takes clicks and hover-to-open is held off, and it goes back to click-through as soon as the pointer leaves (`NotchController.pointerMoved`).
- The panel rarely has keyboard focus, so system controls draw greyed out. Use `IslandToggleStyle`, `PillButton`, `IconButton` rather than stock toggles and buttons.
- Every button answers the pointer: a custom `Button` takes `.buttonStyle(IslandButtonStyle(hover: ...))` (`Views/IslandButtonStyle.swift`), never `.plain`. Text sizes come from `TextSize` and greys from `Theme` (both in `Views/NotchRootView.swift`); nothing smaller than `TextSize.caption`.
- Trackpad gestures (`Notch/NotchGestures.swift`, `NotchController.gesture`) come from a global scroll monitor while collapsed and a local one while open. Close-by-swipe only works over the top strip, because lists below scroll vertically. After a gesture closes or dismisses, hover won't reopen until the pointer leaves the notch.
- Only one Liquid Glass effect at a time: a second `.glassEffect` next to the island's (or both in a `GlassEffectContainer`) made the island's contents vanish. The tab bar uses `BehindWindowBlur` instead.
- While typing in a text field, set a lock (`state.setLock`) so the island does not close when the pointer drifts off, and clear it on disappear.

## Decisions the owner has made (don't re-ask)

- Open island is at most a quarter of the screen height (Settings > Max height).
- Glass panel with a black cap by the notch; collapsed state stays black. The open island's top corners flare wide into the menu bar (`NotchMetrics.openTopRadius`) and the cap fades slowly into the glass.
- Tabs live in a floating pill under the open island (`FloatingTabBar`), not in the header; Settings > Tab bar picks which tabs show (Settings itself always shows). The header holds the date badge and Home's pages.
- Home is pages of widget slots. Every widget comes in four widths (Small, which is narrow; Medium; Large; Wide) and can be half height at any of them (`WidgetSlot.size == .short` with `stackWidth` for the width; raw value "small" and no `stackWidth` in old layouts means Medium width). Two consecutive half-height widgets of the same width stack in one column. With Settings > "Fit the island to each Home page" (on), a page that needs less than the full island gets a narrower one, and a page of only half-height widgets that fit in one row lays them side by side under a half-height island.
- The month grid's day numbers and today circle are one size at every island height; a taller island only adds space between the weeks. Its width is never changed automatically: the owner sets it by dragging the divider in the Wide Calendar & Reminders widget (`Prefs.agendaGridWidth`).
- Each Reminders widget chooses its own lists (`WidgetSlot.lists`, nil for all); the Calendar & Reminders widget always shows every list.
- The collapsed notch's ears show only live things: music, a running timer, a meeting countdown (agents only with that setting on). No unread counts there; those are dots on the tab bar.
- Agent status stays in the Agents tab and widget: no ears, Home strip, tab-bar dot or popping open unless Settings > "Agent alerts outside the Agents tab" is on (`Prefs.agentAlerts`, off by default). The owner works with agents all day and doesn't want to be nagged. The exception is a toast when an agent finishes its turn (`Prefs.agentFinishToasts`, on), which opens that session.
- Meeting countdown in the ears (and pill) only for events with a video link: orange to the start from 15 minutes out, green to the end while it's on. Nothing about a meeting shows below the notch. From 2 minutes before the start the left ear is a Join button, and it stays (right ear says "Now" once the start has passed) until the owner joins (clicks Join anywhere in TopShelf, or another app's camera or mic turns on), swipes it away, or the meeting ends (`CalendarModel.meetingEars`).
- The standalone Calendar widget shows the month grid at Wide, sharing the divider and `Prefs.agendaGridWidth` with Calendar & Reminders (`MonthSplit`).
- Settings is a category rail (General, Home, Calendar, Music & system, Inbox, Agents) with the chosen category beside it; new settings go in the category for their feature.
- The Inbox tab shows only unread by default (`Prefs.inboxUnreadOnly`, switch in the tab and in Settings > Inbox); the row that's open stays listed.
- Inbox reads the notification and Messages databases with Full Disk Access; the owner turns off system banners per app themselves.
- Inbox tab is texts and email only; every other notification goes in the Notifications tab. Email is decided by app (`InboxModel.mailApps`) or a web-mail site named in a browser notification.
- No Images tab (the owner had it removed). Convert and Remove background are right-click actions on image items in the Shelf (`Home/ImageTools.swift`); results are new files in `ShelfModel.ownFolder`, added beside the original, which is never modified. Anything dropped on the island goes on the Shelf, and a file drag opens the island 150 pt below the top of the screen so the drop happens before macOS's Mission Control edge.
- Claude Duet: no chat in the notch (Duet has no interface for other apps). Its notifications show in the Inbox and the Duet widget opens the app. No Duet button in the tab strip (the owner had it removed).
- Cloud Claude Code sessions: pinned by link, message via `claude -p ... --cloud <id>`, no live status (no API for it).

## Things that depend on undocumented macOS behaviour

Expect these to break on some macOS update, and check them first when the owner reports "X went blank":

- System-wide now playing: the vendored MediaRemote adapter run through `/usr/bin/perl` (`ADAPTER_COMMIT` in `scripts/build-app.sh`; bump it to pick up upstream fixes). Falls back to AppleScript for Spotify and Music.
- Notifications: `~/Library/Group Containers/group.com.apple.usernoted/db2/db`.
- Messages: `~/Library/Messages/chat.db`, including the `attributedBody` typedstream decoder.
- Typing replies into Terminal / iTerm via AppleScript.
- Clipboard history needs `NSPasteboard.accessBehavior == .alwaysAllow` (macOS 15.4+ clipboard privacy). Until then `ClipboardModel` only watches `changeCount` and reads nothing, so it never pops the paste alert on its own. The System Settings pane link (`Privacy_Pasteboard`) is a guess.
- Screen brightness: `DisplayServicesGetBrightness` from the private DisplayServices framework, polled in `System/LevelsModel.swift`. If it disappears, the brightness bar just stops appearing; volume is public CoreAudio and unaffected.

## What has never been verified on real hardware

CI has no notch, no Full Disk Access and no real data, so these were only exercised with sample data or not at all: reading the real notification and Messages databases, sending a text, real Claude Code and Codex hook sessions and typed replies, swipe paging, opening early for a file drag (`approachingWithFile`), the timer sound, how the glass looks over a wallpaper, and the island following the pointer or active window onto an external display (Settings > Show on). Treat the owner's first report on any of these as new information, not as user error.
