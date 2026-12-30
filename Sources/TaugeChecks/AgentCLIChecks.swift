import Crypto
import Foundation
import TaugeKit

/// Uses only the temporary fixture catalog and a loopback SSH server that
/// returns canned bytes. No user commands are evaluated by a shell.
@MainActor
func checkAgentCLI(_ executable: String, store: HostStore, root: URL) throws {
    typealias Object = [String: Any]
    let server = MockSSHServer()
    try server.start()
    defer { server.stop() }
    let parts = server.publicKey.components(separatedBy: " ")
    guard let blob = Data(base64Encoded: parts[1]) else { throw CheckError.message("bad fixture key") }
    let sha = Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    try store.save(hostKey: KnownHostEntry(hostPort: "127.0.0.1:" + String(server.port), keyType: parts[0],
                                           fingerprintSHA256: "SHA256:" + sha, publicKeyBase64: parts[1]))
    let identity = root.appendingPathComponent("loopback-key")
    let keygen = Process()
    keygen.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
    keygen.arguments = ["-q", "-t", "ed25519", "-N", "", "-f", identity.path]
    try keygen.run()
    keygen.waitUntilExit()
    guard keygen.terminationStatus == 0 else { throw CheckError.message("fixture key generation failed") }
    let host = SSHHost(name: "fixture-web-01", hostname: "127.0.0.1", port: server.port, username: "fixture",
                       authMethod: .privateKey, identityFilePath: identity.path, transport: .builtin)
    try store.save(host: host)
    var settings = try store.settings()
    settings.mcpEnabled = true
    try store.save(settings: settings)
    let script = "uptime\nprintf '%s' 'hello world'\n"
    server.stubExec(command: script, output: "ready\n")
    server.stubExec(command: "'echo' 'two words' '--json'", output: "argv")
    server.stubExec(command: "uptime", output: "up")
    server.stubExec(command: "fail", output: "out", stderr: "err", status: 7)
    server.stubExec(command: "slow", output: "partial", holdOpen: true)
    server.stubExec(command: "unknown", output: "partial", status: nil)
    server.stubExec(command: "large", output: "abc" + String(repeating: "x", count: 9000) + "xyz", stderr: "!!")

    func invoke(_ args: [String], _ input: String = "", status: Int32 = 0) throws -> [Object] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.environment = ["TAUGE_CATALOG_PATH": root.appendingPathComponent("catalog.sqlite").path]
        let source = Pipe(), sink = Pipe()
        process.standardInput = source
        process.standardOutput = sink
        try process.run()
        source.fileHandleForWriting.write(Data(input.utf8))
        source.fileHandleForWriting.closeFile()
        let data = sink.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus != status { print("unexpected CLI response", String(decoding: data.prefix(600), as: UTF8.self)) }
        expectEqual(process.terminationStatus, status, args.first ?? "CLI")
        return try data.split(separator: 10).map {
            guard let row = try JSONSerialization.jsonObject(with: Data($0)) as? Object else {
                throw CheckError.message("Expected JSON object")
            }
            return row
        }
    }
    func cli(_ args: [String], _ input: String = "", status: Int32 = 0) throws -> Object {
        let rows = try invoke(args, input, status: status)
        guard let row = rows.first else { throw CheckError.message("Empty CLI output") }
        return row
    }
    let direct = try cli(["exec", host.name, "--json", "--", "uptime"])
    expectEqual(direct["stdout"] as? String, "up", "name executes directly")
    expectEqual(direct["exitCode"] as? Int, 0, "successful status")
    let stdin = try cli(["exec", host.hostname, "--json", "--stdin"], script)
    expectEqual(stdin["stdout"] as? String, "ready\n", "stdin preserved")
    let argv = try cli(["exec", "--machine", host.name, "--json", "--", "echo", "two words", "--json"])
    expectEqual(argv["output"] as? String, "argv", "legacy fields and literal argv")
    let failed = try cli(["exec", host.name, "--json", "--", "fail"], status: 7)
    expectEqual(failed["stderr"] as? String, "err", "separate stderr")
    expectEqual(failed["stdout"] as? String, "out", "separate stdout")
    let refused = try cli(["exec", host.name, "--json", "--timeout", "2", "--", "refused"], status: 1)
    expectEqual((refused["error"] as? Object)?["code"] as? String, "EXEC_REJECTED", "rejection is not a timeout")
    let timeout = try cli(["exec", host.name, "--json", "--timeout", "1", "--", "slow"], status: 124)
    expect(timeout["exitCode"] is NSNull && timeout["timedOut"] as? Bool == true, "timeout has no exit status")
    expectEqual(timeout["stdout"] as? String, "partial", "timeout partial output")
    let unknown = try cli(["exec", host.name, "--json", "--", "unknown"], status: 1)
    expect(unknown["exitCode"] is NSNull && unknown["ok"] as? Bool == false, "missing status is not success")
    let limited = try cli(["exec", host.name, "--json", "--max-bytes", "8", "--", "large"])
    expectEqual(limited["stdout"] as? String, "abcxyz", "bounded prefix and suffix")
    expectEqual(limited["stderr"] as? String, "!!", "preserve stderr under shared limit")
    expectEqual(limited["totalBytes"] as? Int, 9008, "total bytes")
    let found = try cli(["find", "web01", "--json"])
    expectEqual(found["count"] as? Int, 1, "punctuation-insensitive search")
    let miss = try cli(["exec", "web01", "--json", "--", "uptime"], status: 1)
    expectEqual(((miss["error"] as? Object)?["candidates"] as? [Object])?.count, 1, "suggest only")
    try store.save(host: SSHHost(name: host.name, hostname: "duplicate.invalid"))
    let ambiguous = try cli(["exec", host.name, "--json", "--", "uptime"], status: 1)
    expectEqual((ambiguous["error"] as? Object)?["code"] as? String, "TARGET_AMBIGUOUS", "reject duplicate")
    let requests: [Object] = [
        ["name": "tauge_exec", "arguments": ["target": host.id.uuidString, "command": "uptime"]],
        ["name": "tauge_exec", "arguments": ["target": host.name, "command": "uptime"]],
        ["name": "tauge_exec", "arguments": ["target": host.id.uuidString, "command": "fail"]],
        ["name": "tauge_find", "arguments": ["query": "web01", "limit": 1] as Object],
        ["name": "tauge_exec", "arguments": ["target": host.id.uuidString, "command": "uptime", "timeoutSeconds": true] as Object]
    ]
    let lines = try requests.enumerated().map { index, params in
        let request: Object = ["jsonrpc": "2.0", "id": index, "method": "tools/call", "params": params]
        return String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self) + "\n"
    }.joined()
    let rows = try invoke(["mcp"], lines)
    guard rows.count == requests.count else { throw CheckError.message("MCP response count") }
    for (i, row) in rows.enumerated() {
        let result = row["result"] as? Object
        let body = result?["structuredContent"] as? Object
        expectEqual(result?["isError"] as? Bool, [1,2,4].contains(i), "MCP error flag")
        expect(body != nil, "MCP structured content")
        if i == 0 { expectEqual(body?["stdout"] as? String, "up", "MCP direct exec via UUID") }
        if i == 2 { expectEqual(body?["exitCode"] as? Int, 7, "MCP exit code") }
        if i == 3 { expectEqual(body?["truncated"] as? Bool, true, "MCP search limit") }
    }
}
