// topshelf-hook: tiny bridge between a coding agent's hook system and the TopShelf app.
//
// Claude Code and Codex both run "command" hooks with a JSON document on stdin.
// This helper wraps that JSON with a little process context (tty, pid, terminal)
// and forwards it to the app over a unix socket. For PermissionRequest events it
// waits for the app's decision and prints it on stdout, which is how the agent
// receives allow / deny.
//
// Golden rule: never break or slow down the agent. Every failure path exits 0
// with no output, which the agent treats as "no opinion".

import Darwin
import Foundation

signal(SIGPIPE, SIG_IGN)

let kind = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "claude"
// `topshelf-hook mcp` is the ask-in-notch tool for Claude Desktop (MCP.swift).
if kind == "mcp" { runMCP() }
let stdinData = FileHandle.standardInput.readDataToEndOfFile()

guard var payload = (try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any] else {
    exit(0)
}

// MARK: - Trim the payload (tool output can be megabytes)

func trimmed(_ value: Any, depth: Int) -> Any {
    if let string = value as? String {
        return string.count > 2000 ? String(string.prefix(2000)) + "…" : string
    }
    if depth > 6 { return value is [Any] || value is [String: Any] ? NSNull() : value }
    if let dict = value as? [String: Any] {
        var out: [String: Any] = [:]
        for (key, inner) in dict { out[key] = trimmed(inner, depth: depth + 1) }
        return out
    }
    if let array = value as? [Any] {
        return array.prefix(50).map { trimmed($0, depth: depth + 1) }
    }
    return value
}

// Suggestions must round-trip byte-for-byte to be usable as "always allow" rules.
let suggestions = payload["permission_suggestions"]
payload.removeValue(forKey: "tool_response")
payload.removeValue(forKey: "permission_suggestions")
var slim = (trimmed(payload, depth: 0) as? [String: Any]) ?? [:]
if let suggestions { slim["permission_suggestions"] = suggestions }

// MARK: - Process context (which terminal is this agent in?)

struct ProcInfo {
    let parent: pid_t
    let tty: String?
    let name: String
}

func procInfo(_ pid: pid_t) -> ProcInfo? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }

    var tty: String?
    let device = info.kp_eproc.e_tdev
    if device != -1, let cName = devname(device, mode_t(S_IFCHR)) {
        let name = String(cString: cName)
        if !name.isEmpty, !name.hasPrefix("?") { tty = "/dev/" + name }
    }
    let name = withUnsafePointer(to: &info.kp_proc.p_comm) { pointer in
        pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
    }
    return ProcInfo(parent: info.kp_eproc.e_ppid, tty: tty, name: name)
}

// Hooks are usually spawned as agent -> sh -c -> this helper. Walk up past any
// shells to find the agent's own pid (used for liveness) and its tty.
let shellNames: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "env"]
var agentPID = getppid()
var ttyPath: String?
var foundAgent = false
var cursor = getppid()
var hops = 0
while cursor > 1, hops < 8, let info = procInfo(cursor) {
    if ttyPath == nil { ttyPath = info.tty }
    if !foundAgent, !shellNames.contains(info.name) {
        agentPID = cursor
        foundAgent = true
    }
    if foundAgent, ttyPath != nil { break }
    cursor = info.parent
    hops += 1
}

var envelope: [String: Any] = ["v": 1, "kind": kind, "pid": Int(agentPID), "payload": slim]
if let ttyPath { envelope["tty"] = ttyPath }
let environment = ProcessInfo.processInfo.environment
let forwarded = [
    ("term_program", "TERM_PROGRAM"),
    ("tmux", "TMUX"),
    ("tmux_pane", "TMUX_PANE"),
    ("bundle_id", "__CFBundleIdentifier"),
]
for (key, variable) in forwarded {
    if let value = environment[variable], !value.isEmpty { envelope[key] = value }
}

guard var message = try? JSONSerialization.data(withJSONObject: envelope) else { exit(0) }
message.append(0x0A)

// MARK: - Send to the app

let socketPath = NSHomeDirectory() + "/.topshelf/hook.sock"
let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else { exit(0) }

var noSigPipe: Int32 = 1
setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

var address = sockaddr_un()
address.sun_family = sa_family_t(AF_UNIX)
let pathBytes = Array(socketPath.utf8)
guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { exit(0) }
withUnsafeMutableBytes(of: &address.sun_path) { raw in
    raw.copyBytes(from: pathBytes)
}
let addressLength = socklen_t(MemoryLayout<sockaddr_un>.size)
let connected = withUnsafePointer(to: &address) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, addressLength) }
}
// App not running: nothing to do.
guard connected == 0 else { exit(0) }

let bytes = [UInt8](message)
var sent = 0
while sent < bytes.count {
    let n = bytes.withUnsafeBytes { raw in
        write(fd, raw.baseAddress!.advanced(by: sent), bytes.count - sent)
    }
    if n <= 0 {
        if n < 0, errno == EINTR { continue }
        exit(0)
    }
    sent += n
}

// Only permission requests get an answer; everything else is fire-and-forget.
guard (payload["hook_event_name"] as? String) == "PermissionRequest" else {
    close(fd)
    exit(0)
}

var response = Data()
var buffer = [UInt8](repeating: 0, count: 65536)
let deadline = Date().addingTimeInterval(590)
while true {
    let remaining = deadline.timeIntervalSinceNow
    if remaining <= 0 { break }
    var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    let ready = poll(&descriptor, 1, Int32(min(remaining, 30) * 1000))
    if ready < 0 {
        if errno == EINTR { continue }
        break
    }
    if ready == 0 { continue }
    let n = read(fd, &buffer, buffer.count)
    if n <= 0 { break }
    response.append(contentsOf: buffer[0..<n])
    if response.contains(0x0A) { break }
}
close(fd)

if let newline = response.firstIndex(of: 0x0A) {
    response = response.subdata(in: response.startIndex..<newline)
}
if !response.isEmpty,
   let object = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any],
   !object.isEmpty {
    FileHandle.standardOutput.write(response)
}
exit(0)
