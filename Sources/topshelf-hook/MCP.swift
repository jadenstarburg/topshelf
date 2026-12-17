// `topshelf-hook mcp`: a tiny MCP server (stdio, JSON-RPC one message per line)
// for Claude Desktop's Chat and Cowork. It offers one tool, ask_user_via_notch:
// the question goes to TopShelf over the same owner-only unix socket the hooks
// use, and the answer typed in the notch comes back as the tool's result.
//
// Nothing listens on a network port. If TopShelf isn't running, or nobody
// answers, the tool says so and Claude asks in the chat instead.

import Darwin
import Foundation

private let outputLock = NSLock()

private func emit(_ object: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
    data.append(0x0A)
    outputLock.lock()
    FileHandle.standardOutput.write(data)
    outputLock.unlock()
}

private func result(_ id: Any, _ value: [String: Any]) {
    emit(["jsonrpc": "2.0", "id": id, "result": value])
}

private let toolName = "ask_user_via_notch"

private let tool: [String: Any] = [
    "name": toolName,
    "description": """
        Ask the user a question in the TopShelf notch at the top of their Mac's screen and wait for the answer they type there. \
        Use it when the user has asked you to check in through the notch, or when you need a decision from them before you can go on \
        and they may not be watching this window. Put what they need to know to answer in `context`, and keep `question` short. \
        If it returns an error, ask in the chat instead.
        """,
    "inputSchema": [
        "type": "object",
        "properties": [
            "question": ["type": "string", "description": "The question, in one or two sentences."],
            "context": ["type": "string", "description": "What the user needs to know to answer: what you are doing, the options, a short summary."],
            "project": ["type": "string", "description": "Short name for the task or project, shown as the heading."],
        ],
        "required": ["question"],
    ] as [String: Any],
]

/// Which app started us, for the label in the notch.
private func appName() -> String {
    let bundle = (ProcessInfo.processInfo.environment["__CFBundleIdentifier"] ?? "").lowercased()
    return bundle.contains("duet") ? "Claude Duet" : "Claude Desktop"
}

/// Sends the question to TopShelf and waits for the answer. nil means no answer.
private func ask(question: String, context: String?, project: String?) -> (answer: String?, error: String?) {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return (nil, "Couldn't reach TopShelf.") }
    defer { close(fd) }
    var noSigPipe: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    // TOPSHELF_SOCKET is for testing against a stand-in.
    let path = ProcessInfo.processInfo.environment["TOPSHELF_SOCKET"] ?? (NSHomeDirectory() + "/.topshelf/hook.sock")
    let pathBytes = Array(path.utf8)
    guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return (nil, "Couldn't reach TopShelf.") }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: pathBytes) }
    let connected = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard connected == 0 else { return (nil, "TopShelf isn't running, so the notch can't ask. Ask the user in the chat instead.") }

    var payload: [String: Any] = [
        "hook_event_name": "Ask",
        // One row in the notch per running Claude app.
        "session_id": "desktop-\(getppid())",
        "question": question,
        "app": appName(),
    ]
    if let context { payload["context"] = context }
    if let project { payload["project"] = project }
    var envelope: [String: Any] = ["v": 1, "kind": "chat", "pid": Int(getpid()), "payload": payload]
    if let bundle = ProcessInfo.processInfo.environment["__CFBundleIdentifier"] { envelope["bundle_id"] = bundle }
    guard var message = try? JSONSerialization.data(withJSONObject: envelope) else { return (nil, "Couldn't reach TopShelf.") }
    message.append(0x0A)
    let bytes = [UInt8](message)
    var sent = 0
    while sent < bytes.count {
        let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress!.advanced(by: sent), bytes.count - sent) }
        if n <= 0 {
            if n < 0, errno == EINTR { continue }
            return (nil, "Couldn't reach TopShelf.")
        }
        sent += n
    }

    // Wait up to 20 minutes for the answer line.
    var response = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    let deadline = Date().addingTimeInterval(20 * 60)
    while !response.contains(0x0A) {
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
    }
    if let newline = response.firstIndex(of: 0x0A) { response = response.subdata(in: response.startIndex..<newline) }
    if let object = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any],
       let answer = (object["answer"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty {
        return (answer, nil)
    }
    return (nil, "No answer came from the notch (it was dismissed or timed out). Ask the user in the chat instead.")
}

private func call(id: Any, params: [String: Any]) {
    guard (params["name"] as? String) == toolName else {
        emit(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Unknown tool"]])
        return
    }
    let arguments = params["arguments"] as? [String: Any] ?? [:]
    let question = (arguments["question"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !question.isEmpty else {
        result(id, ["content": [["type": "text", "text": "`question` is required."]], "isError": true])
        return
    }
    let context = (arguments["context"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let project = (arguments["project"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let outcome = ask(question: question,
                      context: context?.isEmpty == false ? context : nil,
                      project: project?.isEmpty == false ? project : nil)
    if let answer = outcome.answer {
        result(id, ["content": [["type": "text", "text": answer]]])
    } else {
        result(id, ["content": [["type": "text", "text": outcome.error ?? "No answer."]], "isError": true])
    }
}

func runMCP() -> Never {
    signal(SIGPIPE, SIG_IGN)
    while let line = readLine(strippingNewline: true) {
        guard let data = line.data(using: .utf8),
              let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = message["id"], !(id is NSNull) else {
            continue // notifications (no id) need no reply
        }
        switch message["method"] as? String ?? "" {
        case "initialize":
            let params = message["params"] as? [String: Any]
            result(id, [
                "protocolVersion": (params?["protocolVersion"] as? String) ?? "2025-06-18",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "topshelf", "version": "1.0"],
            ])
        case "ping":
            result(id, [:])
        case "tools/list":
            result(id, ["tools": [tool]])
        case "tools/call":
            // The answer can take minutes; keep answering pings meanwhile.
            let params = message["params"] as? [String: Any] ?? [:]
            Thread.detachNewThread { call(id: id, params: params) }
        default:
            emit(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]])
        }
    }
    exit(0)
}
