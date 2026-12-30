import Foundation
import TaugeKit

typealias JSON = [String: Any]

enum Agent {
    static let defaultBytes = 32768
    static let maxBytes = 16 * 1024 * 1024
    static let maxSeconds = 86400
    static let guide = """
    For a known saved name, hostname, IP or UUID, execute directly. No list or connection step.
    Tauge uses saved credentials and jump hosts. Each call starts a fresh non-interactive shell.
    Pass a raw command, including pipes or newlines, without wrapping it in ssh.
    Check error.candidates before searching again. Use the matching id as target.
    A timeout or missing exit status leaves the outcome unknown. Check before retrying.
    """

    static func object(_ value: some Encodable) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }

    static func string(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    static func find(_ service: RemoteCommandService, query: String, limit: Int) throws -> JSON {
        let matches = try service.find(query)
        return ["ok": true, "count": matches.count, "truncated": matches.count > limit,
                "machines": try object(Array(matches.prefix(limit)))]
    }

    static func execute(_ service: RemoteCommandService, target: String, command: String,
                        timeout: Double, bytes: Int, legacy: Bool = false) async throws -> JSON {
        guard !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !command.utf8.contains(0), !target.utf8.contains(0) else {
            throw CLIError.usage("Provide a nonempty target and command without NUL bytes.")
        }
        let r = try await service.execute(target: target, command: command,
                                          timeout: .milliseconds(Int64(timeout * 1000)), maxBytes: bytes)
        var result: JSON = ["ok": r.ok, "target": r.target, "exitCode": r.exitCode as Any? ?? NSNull(),
                            "stdout": r.output, "stderr": r.stderr, "durationMs": r.durationMilliseconds,
                            "timedOut": r.timedOut, "truncated": r.truncated]
        if r.truncated {
            result["totalBytes"] = r.totalBytes
            result["returnedBytes"] = r.returnedBytes
            result["hint"] = "Only stream prefixes and suffixes retained. Narrow the command or raise maxBytes."
        }
        if r.timedOut {
            result["error"] = ["code": "COMMAND_TIMEOUT", "message": "Remote command may still be running. Check before retrying."]
        } else if r.exitCode == nil {
            result["error"] = ["code": "EXIT_STATUS_UNKNOWN", "message": "SSH closed without an exit status. Check before retrying."]
        }
        if legacy {
            result["targetID"] = r.targetID.uuidString
            result["command"] = command
            result["output"] = r.output
            result["durationMilliseconds"] = r.durationMilliseconds
        }
        return result
    }

    static func failure(_ error: Error) -> JSON {
        var details: JSON = ["message": error.localizedDescription]
        let code: String
        switch error {
        case CLIError.usage:
            code = "INVALID_ARGUMENT"
        case RemoteCommandServiceError.lookupFailed(_, let ambiguous, let candidates):
            code = ambiguous ? "TARGET_AMBIGUOUS" : "TARGET_NOT_FOUND"
            details["candidates"] = try? object(candidates)
            details["hint"] = "Use the intended candidate id as target. Search only if the match is unclear."
        case RemoteCommandServiceError.credentialUnavailable, RemoteCommandServiceError.privateKeyUnavailable:
            code = "CREDENTIAL_UNAVAILABLE"
        case RemoteCommandServiceError.execRejected:
            code = "EXEC_REJECTED"
        case RemoteCommandServiceError.unsupportedAuthentication:
            code = "UNSUPPORTED_AUTHENTICATION"
        case RemoteCommandServiceError.recursiveRequired:
            code = "RECURSIVE_REQUIRED"
        case let connection as SSHConnectionError:
            details["stage"] = connection.stage.rawValue
            details["hint"] = connection.recoverySuggestion
            switch connection.stage {
            case .authentication: code = "AUTH_FAILED"
            case .hostKey: code = "HOST_KEY_VERIFICATION_FAILED"
            case .proxy: code = "PROXY_FAILED"
            case .channel: code = "CHANNEL_FAILED"
            default: code = "CONNECTION_FAILED"
            }
        default: code = "TAUGE_ERROR"
        }
        details["code"] = code
        return ["ok": false, "error": details]
    }
}

enum CLIError: Error, LocalizedError {
    case usage(String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case .usage(let message), .message(let message): return message
        }
    }
}

struct ExecOptions {
    var target: String
    var command: String
    var timeout: Double = 30
    var bytes = Agent.defaultBytes
    var legacy = false

    init(_ arguments: [String], json: Bool) throws {
        let split = arguments.firstIndex(of: "--") ?? arguments.count
        var options = arguments[..<split].makeIterator()
        var machine: String?
        var stdin = false
        var explicitBudget = false
        while let arg = options.next() {
            switch arg {
            case "--machine" where machine == nil:
                guard let value = options.next(), !value.hasPrefix("-") else {
                    throw CLIError.usage("--machine requires a target")
                }
                legacy = true
                machine = value
            case "--json": continue
            case "--stdin": stdin = true
            case "--timeout":
                guard let value = options.next().flatMap(Double.init), (1...Double(Agent.maxSeconds)).contains(value) else {
                    throw CLIError.usage("--timeout requires 1...86400 seconds")
                }
                timeout = value
            case "--max-bytes":
                guard let value = options.next().flatMap(Int.init), (1...Agent.maxBytes).contains(value) else {
                    throw CLIError.usage("--max-bytes requires 1...16777216")
                }
                explicitBudget = true
                bytes = value
            default:
                guard !arg.hasPrefix("-"), machine == nil else { throw CLIError.usage("Unexpected exec option: " + arg) }
                machine = arg
            }
        }
        guard let machine else { throw CLIError.usage("Usage: tauge exec <target> --json -- 'command'") }
        target = machine
        if !explicitBudget && (legacy || !json) { bytes = Int.max }
        let words = arguments.dropFirst(split + 1)
        if stdin {
            guard split == arguments.count,
                  let script = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)
            else { throw CLIError.usage("Use --stdin with UTF-8 input and no -- command") }
            command = script
        } else {
            guard let first = words.first else { throw CLIError.usage("Supply -- 'command' or --stdin") }
            // One string is shell syntax. Multiple words are literal argv.
            command = words.count == 1 ? first : words.map(GitCommands.quote).joined(separator: " ")
        }
    }
}
