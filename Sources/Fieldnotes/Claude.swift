import Darwin
import Foundation

enum Claude {
    private struct SignIn: Decodable {
        let loggedIn: Bool
        let authMethod: String?
        let apiProvider: String?
        let subscriptionType: String?
    }

    private struct Reply: Decodable {
        let result: String?
        let is_error: Bool?
        let subtype: String?
        let stop_reason: String?
    }

    static func subscriptionStatus() async throws -> String {
        try await subscriptionStatus(executable: executable())
    }

    static func complete(system: String, input: String) async throws -> String {
        let binary = try executable()
        _ = try await subscriptionStatus(executable: binary)
        try Task.checkCancellation()
        let arguments = [
            "--safe-mode", "--restricted", "--strict-mcp-config", "--tools", "",
            "--disable-slash-commands", "--no-chrome", "--permission-mode", "dontAsk",
            "--settings", "{\"disableAllHooks\":true}", "--no-session-persistence",
            "--system-prompt", system, "--output-format", "json", "-p"
        ]
        let output = try await run(binary, arguments: arguments, input: input, timeout: 240)
        let reply = try? JSONDecoder().decode(Reply.self, from: output.stdout)
        guard output.status == 0, reply?.is_error == false, reply?.subtype == "success" else {
            throw ClaudeFailure.execution(reply?.result ?? output.diagnostic)
        }
        guard reply?.stop_reason != "max_tokens" else {
            throw ClaudeFailure.message("Claude reached its output limit. Try a shorter source or a narrower question.")
        }
        guard let result = reply?.result?.trimmingCharacters(in: .whitespacesAndNewlines), !result.isEmpty else {
            throw ClaudeFailure.message("Claude returned an empty answer. Try again.")
        }
        return result
    }

    private static func subscriptionStatus(executable: URL) async throws -> String {
        let output = try await run(executable, arguments: ["--safe-mode", "auth", "status", "--json"], timeout: 25)
        guard let status = try? JSONDecoder().decode(SignIn.self, from: output.stdout) else {
            throw ClaudeFailure.execution(output.diagnostic)
        }
        guard output.status == 0, status.loggedIn, status.authMethod == "claude.ai", status.apiProvider == "firstParty" else {
            throw ClaudeFailure.message("Sign in to your Claude subscription in Terminal with claude auth login --claudeai, then try again.")
        }
        return status.subscriptionType?.capitalized ?? "Claude subscription"
    }

    private static let binDirectories = [
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"
    ]

    private static func executable() throws -> URL {
        for directory in binDirectories {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("claude")
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        throw ClaudeFailure.message("Install Claude Code from claude.com/claude-code, then run claude auth login --claudeai in Terminal.")
    }

    private static func run(_ executable: URL, arguments: [String], input: String = "", timeout: UInt64) async throws -> ClaudeOutput {
        let invocation = ClaudeInvocation()
        let clock = Task {
            try await Task.sleep(nanoseconds: timeout * 1_000_000_000)
            await invocation.stop(with: ClaudeFailure.message("Claude timed out. Check your connection and try again."))
        }
        defer { clock.cancel() }
        let env = ProcessInfo.processInfo.environment
        var environment = env.filter { ["USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE"].contains($0.key) }
        environment["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        environment["PATH"] = binDirectories.joined(separator: ":")
        environment["DISABLE_NON_ESSENTIAL_MODEL_CALLS"] = "1"
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await invocation.run(executable, arguments: arguments, environment: environment, input: input)
        } onCancel: {
            Task { await invocation.stop(with: CancellationError()) }
        }
    }
}

private enum ClaudeFailure: LocalizedError {
    case message(String)
    case execution(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): return message
        case .execution(let diagnostic):
            let message = diagnostic.trimmingCharacters(in: .whitespacesAndNewlines)
            if message.isEmpty { return "Claude Code could not complete the request. Check your connection and Claude sign-in, then try again." }
            return "Claude Code: " + String(message.prefix(600))
        }
    }
}

private struct ClaudeOutput {
    let status: Int32
    let stdout: Data
    let diagnostic: String
}

private actor ClaudeInvocation {
    private let process = Process()
    private var failure: Error?
    private var finished = false

    func run(_ binary: URL, arguments: [String], environment: [String: String], input: String) async throws -> ClaudeOutput {
        defer { finished = true }
        if let failure { throw failure }
        let stdin = try anonymousFile()
        let stdout = try anonymousFile()
        let stderr = try anonymousFile()
        try stdin.write(contentsOf: Data(input.utf8))
        try stdin.seek(toOffset: 0)
        process.executableURL = binary
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { child in continuation.resume(returning: child.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        if let failure { throw failure }
        try stdout.seek(toOffset: 0)
        try stderr.seek(toOffset: 0)
        let result = try stdout.read(upToCount: 4_000_000) ?? Data()
        let errors = try stderr.read(upToCount: 4_096) ?? Data()
        return ClaudeOutput(status: status, stdout: result, diagnostic: String(decoding: errors, as: UTF8.self))
    }

    func stop(with error: Error) {
        guard !finished, failure == nil else { return }
        failure = error
        guard process.isRunning else { return }
        kill(process.processIdentifier, SIGTERM)
        Task {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            if !finished, process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    // Anonymous files keep large transcripts out of process arguments and avoid blocking on full pipes.
    private func anonymousFile() throws -> FileHandle {
        guard let stream = tmpfile() else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { fclose(stream) }
        let descriptor = fcntl(fileno(stream), F_DUPFD_CLOEXEC, 0)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }
}
