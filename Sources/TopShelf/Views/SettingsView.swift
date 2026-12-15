import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var nowPlaying: NowPlayingModel

    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var claudeInstalled = HookInstaller.isInstalled(.claude)
    @State private var codexInstalled = HookInstaller.isInstalled(.codex)
    @State private var hookNote: String?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    section("Agents") {
                        hookRow(.claude, installed: $claudeInstalled)
                        hookRow(.codex, installed: $codexInstalled)
                        if let hookNote {
                            Text(hookNote)
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        toggle("Approve prompts from the notch", $prefs.approveFromNotch)
                        toggle("Pop open when an agent needs me", $prefs.autoOpenOnAttention)
                        toggle("Find Claude sessions without hooks", $prefs.discoverClaudeSessions)
                        HStack(spacing: 6) {
                            label("Wait for me")
                            Picker("", selection: $prefs.permissionHoldSeconds) {
                                Text("30 sec").tag(30.0)
                                Text("2 min").tag(120.0)
                                Text("5 min").tag(300.0)
                                Text("9 min").tag(540.0)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .frame(width: 90)
                            .help("How long a prompt waits for the notch before the terminal takes over")
                        }
                    }
                    section("Images") {
                        toggle("Save next to the original", $prefs.saveNextToOriginal)
                        if !prefs.saveNextToOriginal {
                            Text("Converted images go to Downloads.")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.tertiary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 12) {
                    section("General") {
                        Toggle(isOn: $launchAtLogin) { label("Open at login") }
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .onChange(of: launchAtLogin) { _, enabled in
                                LoginItem.set(enabled)
                                launchAtLogin = LoginItem.isEnabled
                            }
                        toggle("Haptic tap when it opens", $prefs.hapticOnOpen)
                        HStack(spacing: 6) {
                            label("Hover delay")
                            Slider(value: $prefs.hoverDelay, in: 0...0.5)
                                .controlSize(.mini)
                                .frame(width: 90)
                            Text(prefs.hoverDelay < 0.02 ? "Instant" : String(format: "%.2fs", prefs.hoverDelay))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(Theme.tertiary)
                        }
                        HStack(spacing: 6) {
                            label("Music source")
                            Text(nowPlaying.source == "system" ? "Everything (system-wide)" : "Spotify and Music only")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.tertiary)
                        }
                    }
                    section("Calendars") {
                        if calendar.access != .granted {
                            PillButton(title: "Allow calendar access") {
                                if calendar.access == .denied {
                                    calendar.openPrivacySettings()
                                } else {
                                    calendar.requestAccess()
                                }
                            }
                        }
                        ForEach(calendar.calendars) { source in
                            Toggle(isOn: visibility(of: source.id)) {
                                HStack(spacing: 5) {
                                    Circle().fill(Color(nsColor: source.color)).frame(width: 7, height: 7)
                                    Text(source.title).font(.system(size: 11)).lineLimit(1)
                                }
                            }
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                        }
                    }
                    PillButton(title: "Quit TopShelf", symbol: "power") {
                        NSApp.terminate(nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.tertiary)
            content()
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.85))
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) { label(title) }
            .toggleStyle(.switch)
            .controlSize(.mini)
    }

    private func visibility(of calendarID: String) -> Binding<Bool> {
        Binding(
            get: { !prefs.hiddenCalendarIDs.contains(calendarID) },
            set: { visible in
                var hidden = prefs.hiddenCalendarIDs.filter { $0 != calendarID }
                if !visible { hidden.append(calendarID) }
                prefs.hiddenCalendarIDs = hidden
            }
        )
    }

    private func hookRow(_ target: HookInstaller.Target, installed: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: installed.wrappedValue ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 11))
                .foregroundStyle(installed.wrappedValue ? Theme.success : Theme.tertiary)
            label("\(target.displayName) hooks")
            Spacer(minLength: 4)
            PillButton(title: installed.wrappedValue ? "Remove" : "Install") {
                do {
                    if installed.wrappedValue {
                        try HookInstaller.uninstall(target)
                        hookNote = "Removed from \(target.configURL.lastPathComponent)."
                    } else {
                        try HookInstaller.install(target)
                        hookNote = target == .claude
                            ? "Added to ~/.claude/settings.json. New Claude Code sessions report here."
                            : "Added to ~/.codex/hooks.json. Codex asks you to review new hooks the next time it starts."
                    }
                } catch {
                    hookNote = error.localizedDescription
                }
                installed.wrappedValue = HookInstaller.isInstalled(target)
            }
        }
    }
}
