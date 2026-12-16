import Foundation

/// Parsed events from operating-system command (OSC) sequences that Tauge acts on.
///
/// SwiftTerm already handles the terminal semantics of OSC 133 (semantic prompts)
/// and OSC 777 (notifications), but the app layer still needs to know when a
/// command starts and finishes so it can show status, send notifications and
/// keep the sticky command header up to date. Scanning the stream ourselves keeps
/// that logic testable and works identically for both the built-in SSH stack and
/// the system ssh transport.
public enum TerminalOSCEvent: Equatable, Sendable {
    /// OSC 133 ; A — a new shell prompt is about to be drawn.
    case promptStarted
    /// OSC 133 ; C — the shell is about to execute a command (output begins).
    case commandStarted(command: String?)
    /// OSC 133 ; D ; <exit-code> — the command finished.
    case commandFinished(exitCode: Int?)
    /// OSC 9 / OSC 777 — an explicit notification request from a remote program.
    case notification(title: String, body: String)
}

/// Incremental scanner for OSC sequences carried in the terminal byte stream.
///
/// The scanner never modifies the bytes: callers still feed the same data to
/// SwiftTerm. It keeps enough state to recognise sequences split across reads.
public struct TerminalOSCScanner {
    private enum State {
        case ground
        case escape
        case oscCode
        case oscPayload
        case oscPayloadEscape
    }

    private static let maxPayloadBytes = 16 * 1024

    private var state: State = .ground
    private var codeBytes: [UInt8] = []
    private var payload: [UInt8] = []

    public init() {}

    /// Consumes a chunk of terminal output and returns any completed events.
    public mutating func feed(_ data: Data) -> [TerminalOSCEvent] {
        var events: [TerminalOSCEvent] = []
        for byte in data {
            switch state {
            case .ground:
                if byte == 0x1B { state = .escape }
            case .escape:
                if byte == 0x5D { // ESC ] starts an OSC
                    state = .oscCode
                    codeBytes.removeAll(keepingCapacity: true)
                    payload.removeAll(keepingCapacity: true)
                } else if byte == 0x1B {
                    state = .escape
                } else {
                    state = .ground
                }
            case .oscCode:
                if byte >= 0x30 && byte <= 0x39 {
                    if codeBytes.count < 8 { codeBytes.append(byte) }
                } else if byte == 0x3B { // ;
                    state = .oscPayload
                } else if byte == 0x07 { // BEL — empty OSC, ignore
                    state = .ground
                } else if byte == 0x1B {
                    state = .escape
                } else {
                    state = .ground
                }
            case .oscPayload:
                if byte == 0x07 { // BEL terminator
                    if let event = finish() { events.append(event) }
                    state = .ground
                } else if byte == 0x1B {
                    state = .oscPayloadEscape
                } else if payload.count < Self.maxPayloadBytes {
                    payload.append(byte)
                }
            case .oscPayloadEscape:
                if byte == 0x5C { // ESC \ — ST terminator
                    if let event = finish() { events.append(event) }
                    state = .ground
                } else if byte == 0x1B {
                    state = .oscPayloadEscape
                } else {
                    // Not a string terminator: drop the malformed sequence and
                    // resume scanning the stream from this byte.
                    codeBytes.removeAll(keepingCapacity: true)
                    payload.removeAll(keepingCapacity: true)
                    state = byte == 0x5D ? .oscCode : .ground
                }
            }
        }
        return events
    }

    private mutating func finish() -> TerminalOSCEvent? {
        defer {
            codeBytes.removeAll(keepingCapacity: true)
            payload.removeAll(keepingCapacity: true)
        }
        guard let code = Int(String(decoding: codeBytes, as: UTF8.self)) else { return nil }
        let text = String(decoding: payload, as: UTF8.self)
        switch code {
        case 133:
            return Self.parseSemanticPrompt(text)
        case 777:
            return Self.parseNotification(text)
        case 9:
            return Self.parseOSC9(text)
        default:
            return nil
        }
    }

    private static func parseSemanticPrompt(_ text: String) -> TerminalOSCEvent? {
        let fields = text.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard let action = fields.first?.first else { return nil }
        switch action {
        case "A", "N":
            return .promptStarted
        case "C":
            var command: String?
            for field in fields.dropFirst() where field.hasPrefix("cmd=") {
                let encoded = String(field.dropFirst(4))
                if let data = Data(base64Encoded: encoded),
                   let decoded = String(data: data, encoding: .utf8) {
                    command = decoded
                }
            }
            return .commandStarted(command: command)
        case "D":
            let raw = fields.count > 1 ? fields[1].trimmingCharacters(in: .whitespaces) : ""
            if raw.isEmpty { return .commandFinished(exitCode: nil) }
            // A malformed exit code is not a finished command: the next prompt
            // reports again, so ignore this marker instead of guessing.
            guard let code = Int(raw) else { return nil }
            return .commandFinished(exitCode: code)
        default:
            return nil
        }
    }

    private static func parseNotification(_ text: String) -> TerminalOSCEvent? {
        let parts = text.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, parts[0] == "notify" else { return nil }
        let body = parts[2...].joined(separator: ";")
        return .notification(title: parts[1], body: body)
    }

    private static func parseOSC9(_ text: String) -> TerminalOSCEvent? {
        // OSC 9;4 is a progress report (handled by SwiftTerm), not a notification.
        if text.hasPrefix("4;") { return nil }
        guard !text.isEmpty else { return nil }
        return .notification(title: "", body: text)
    }
}
