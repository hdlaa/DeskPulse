import Foundation

struct CodexQuota {
    struct Window {
        let minutes: Int?
        let remainingPercent: Double
        let reset: Date?
    }

    let windows: [Window]

    static func parse(_ result: [String: Any]) -> CodexQuota? {
        let buckets = result["rateLimitsByLimitId"] as? [String: Any]
        guard let limits = (buckets?["codex"] ?? result["rateLimits"]) as? [String: Any],
              (limits["limitId"] as? String ?? "codex") == "codex" else { return nil }

        // JSON booleans also bridge to NSNumber. Never interpret them as usage.
        func number(_ value: Any?) -> Double? {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }

        let windows = ["primary", "secondary"].compactMap { key -> Window? in
            guard let item = limits[key] as? [String: Any],
                  let used = number(item["usedPercent"]) else { return nil }
            let minutes = number(item["windowDurationMins"]).flatMap { $0 > 0 ? Int(exactly: $0) : nil }
            let reset = number(item["resetsAt"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            return Window(minutes: minutes, remainingPercent: min(100, max(0, 100 - used)), reset: reset)
        }
        return windows.isEmpty ? nil : CodexQuota(windows: windows)
    }

    /// Blocking. Call on a dedicated background queue, never on the UI or metrics queue.
    static func read() -> CodexQuota? {
        let cli = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        let files = FileManager.default
        guard files.isExecutableFile(atPath: cli) else { return nil }
        let directory = files.temporaryDirectory.appendingPathComponent("DeskPulse-\(UUID().uuidString)")
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: directory) }

            // Let the bundled CLI handle its own sign-in state. Avoid project configuration,
            // inherited API keys and shell executable lookup.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: cli)
            process.arguments = ["app-server", "--stdio", "--log-dir", directory.path]
            process.currentDirectoryURL = directory
            process.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
                                   "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            let input = Pipe(), output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
            // A child exiting mid-handshake must not send SIGPIPE to the widget.
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return nil }
            let exited = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exited.signal() }
            try process.run()
            defer {
                try? writer.close()
                try? reader.close()
                if exited.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                    process.terminate()
                    if exited.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                    }
                }
                process.waitUntilExit()
            }
            return try request(writer: writer, reader: reader)
        } catch {
            return nil
        }
    }

    private static func request(writer: FileHandle, reader: FileHandle) throws -> CodexQuota? {
        func send(_ line: String) throws {
            try writer.write(contentsOf: Data((line + "\n").utf8))
        }
        try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"deskpulse","title":"DeskPulse","version":"1.0"}}}"#)
        let deadline = DispatchTime.now() + 12
        var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = Data()
        var expectedID = 1
        while true {
            let now = DispatchTime.now()
            guard now < deadline else { return nil }
            let timeout = Int32((deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000)
            let ready = poll(&fd, 1, timeout)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0, fd.revents & Int16(POLLIN) != 0 else { return nil }
            let chunk = reader.availableData
            guard !chunk.isEmpty, buffer.count + chunk.count <= 1_048_576 else { return nil }
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                guard let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                      reply["id"] as? Int == expectedID else { continue }
                guard let result = reply["result"] as? [String: Any] else { return nil }
                if expectedID == 2 { return parse(result) }
                try send(#"{"method":"initialized"}"#)
                try send(#"{"id":2,"method":"account/rateLimits/read"}"#)
                expectedID = 2
            }
        }
    }
}
