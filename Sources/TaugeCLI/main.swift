import Foundation
import Logging
import NIOPosix
import TaugeKit

@main
enum TaugeCLI {
    static let usage = """
    tauge exec <target> [--json] [--timeout seconds] [--max-bytes n] -- 'shell command'
    tauge exec <target> [--json] --stdin < script.sh
    tauge find <keyword> [--limit n] [--json]
    tauge info <target> [--json]
    tauge machine list [--json]
    tauge cp [-r] machineA:/source machineB:/destination [--json]
    tauge doctor [--json] | tauge help [--json] | tauge mcp

    Known target: tauge exec web-01 --json -- 'uptime; df -h'
    Partial name: tauge find web --json
    \(Agent.guide)
    One command string is raw shell syntax. Multiple arguments after -- are literal argv.
    Timeout defaults to 30s. JSON exec keeps 32768 bytes (head and tail).
    Legacy --machine <target> keeps old fields and unlimited output unless --max-bytes is set.
    Read JSON even on nonzero exit. Check exitCode, stdout, stderr and error.code.
    If truncated, narrow the query or increase --max-bytes for safe reads.
    """

    static func main() async {
        // Keep SSH library logs off stdout, which carries JSON or MCP frames.
        LoggingSystem.bootstrap { _ in SwiftLogNoOpLogHandler() }
        let args = Array(CommandLine.arguments.dropFirst())
        let flags = args.prefix { $0 != "--" }
        let json = flags.contains("--json")
        if args.isEmpty || args.first == "help" || flags.contains("--help") || flags.contains("-h") {
            if json {
                let help: JSON = ["ok": true, "usage": usage, "tools": MCP.tools]
                print((try? Agent.string(help)) ?? "{}")
            } else { print(usage) }
            return
        }
        var status: Int32 = 0
        do {
            let verb = args[0]
            let rest = Array(args.dropFirst())
            let exec = verb == "exec" ? try ExecOptions(rest, json: json) : nil
            var values = rest.filter { $0 != "--json" }
            try await withContext { service, mcpEnabled in
                switch verb {
                case "machine", "machines":
                    guard values.isEmpty || values == ["list"] else {
                        throw CLIError.usage("Use tauge find <keyword> or tauge machine list")
                    }
                    try listMachines(service: service, arguments: rest)
                case "find", "info":
                    var limit = 10
                    if verb == "find", let i = values.firstIndex(of: "--limit") {
                        guard i + 1 < values.count, let n = Int(values[i+1]), (1...100).contains(n) else {
                            throw CLIError.usage("--limit requires 1...100")
                        }
                        limit = n
                        values.removeSubrange(i...i+1)
                    }
                    guard values.count == 1, !values[0].isEmpty else { throw CLIError.usage("Supply one name, hostname, IP or UUID") }
                    let result: JSON = verb == "find"
                        ? try Agent.find(service, query: values[0], limit: limit)
                        : ["ok": true, "machine": try Agent.object(service.info(values[0]))]
                    if json { print(try Agent.string(result)) }
                    else {
                        let rows = result["machines"] as? [JSON] ?? [result["machine"] as? JSON ?? [:]]
                        for row in rows {
                            print(["id","name","host","port","group"].map { String(describing: row[$0] ?? "") }.joined(separator: "\t"))
                        }
                        if result["truncated"] as? Bool == true { print("More matches available. Narrow the query or use --limit.") }
                    }
                case "doctor":
                    let count = try service.targets().count
                    if json { print(try Agent.string(["ok": true, "machineCount": count, "mcpEnabled": mcpEnabled])) }
                    else { print("Catalog readable, \(count) machines, MCP enabled: \(mcpEnabled)") }
                case "exec":
                    guard let exec else { return }
                    let result = try await Agent.execute(service, target: exec.target, command: exec.command,
                                                         timeout: exec.timeout, bytes: exec.bytes, legacy: exec.legacy)
                    if json { print(try Agent.string(result)) }
                    else {
                        print(result["stdout"] as? String ?? "", terminator: "")
                        diagnostic(result["stderr"] as? String ?? "")
                        if let error = result["error"] as? JSON { diagnostic(error["message"] as? String ?? "") }
                        if let hint = result["hint"] as? String { diagnostic(hint) }
                    }
                    if result["ok"] as? Bool != true {
                        let code = result["exitCode"] as? Int ?? (result["timedOut"] as? Bool == true ? 124 : 1)
                        status = Int32(clamping: (1...255).contains(code) ? code : 1)
                    }
                case "cp":
                    try await copy(service: service, arguments: rest)
                case "mcp":
                    guard mcpEnabled else { throw CLIError.message("MCP 通道未启用，请在 Tauge 设置的通用区打开 MCP 开关。") }
                    try await runMCP(service: service)
                default: throw CLIError.usage("Unknown command: " + verb + ". See tauge help.")
                }
            }
        } catch {
            if json, let line = try? Agent.string(Agent.failure(error)) { print(line) }
            else { diagnostic("tauge: " + error.localizedDescription) }
            status = 1
        }
        if status != 0 { Foundation.exit(status) }
    }

    static func diagnostic(_ text: String) {
        guard !text.isEmpty else { return }
        FileHandle.standardError.write(Data((text.hasSuffix("\n") ? text : text + "\n").utf8))
    }

    private static func listMachines(service: RemoteCommandService,
                                     arguments: [String]) throws {
        let machines = try service.targets()
        if arguments.contains("--json") {
            let data = try JSONEncoder().encode(machines)
            print(String(decoding: data, as: UTF8.self))
            return
        }
        for machine in machines {
            let line = machine.id.uuidString + "\t" + machine.name + "\t" + machine.address
            print(line)
        }
    }

    private static func copy(service: RemoteCommandService, arguments: [String]) async throws {
        var values = arguments
        let recursive = values.contains { $0 == "-r" || $0 == "--recursive" }
        values.removeAll { $0 == "-r" || $0 == "--recursive" }
        let json = values.contains("--json")
        values.removeAll { $0 == "--json" }
        guard values.count == 2 else {
            throw CLIError.usage("cp 用法：tauge cp [-r] machineA:/source machineB:/destination")
        }
        let source = try parseRemotePath(values[0])
        let destination = try parseRemotePath(values[1])
        let result = try await service.copy(sourceTarget: source.target,
                                            sourcePath: source.path,
                                            destinationTarget: destination.target,
                                            destinationPath: destination.path,
                                            recursive: recursive)
        if json {
            let data = try JSONEncoder().encode(result)
            print(String(decoding: data, as: UTF8.self))
        } else {
            print("copied \(result.files) file(s), \(result.bytes) bytes in \(result.durationMilliseconds) ms")
        }
    }

    private static func parseRemotePath(_ value: String) throws -> (target: String, path: String) {
        guard let separator = value.firstIndex(of: ":") else {
            throw CLIError.usage("远程路径必须使用 machine:/path 格式：" + value)
        }
        let target = String(value[..<separator])
        let path = String(value[value.index(after: separator)...])
        guard !target.isEmpty, !path.isEmpty else {
            throw CLIError.usage("远程路径必须使用 machine:/path 格式：" + value)
        }
        return (target, path.hasPrefix("/") ? path : "/" + path)
    }

    private static func withContext(_ operation: (RemoteCommandService, Bool) async throws -> Void) async throws {
        let url = catalogURL()
        if url.standardizedFileURL == HostStore.defaultDatabaseURL().standardizedFileURL {
            _ = try? HostStore.migrateLegacyDatabaseIfNeeded(to: url)
            _ = try? LocalVaultStore.migrateLegacyDirectoryIfNeeded(to: url.deletingLastPathComponent())
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CLIError.message("找不到 Tauge 配置数据库：" + url.path)
        }
        let database = try SQLiteDatabase.openForReading(path: url.path)
        let store = try HostStore(database: database, createSchema: false)
        let mcpEnabled = try store.settings().mcpEnabled
        let vault = LocalVaultStore(directory: url.deletingLastPathComponent())
        let secrets = CachingSecretStore(upstream: MigratingSecretStore(local: vault))
        let eventLoopGroup = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let service = RemoteCommandService(store: store, secrets: secrets, eventLoopGroup: eventLoopGroup)
        do {
            try await operation(service, mcpEnabled)
        } catch {
            try? await eventLoopGroup.shutdownGracefully()
            throw error
        }
        try? await eventLoopGroup.shutdownGracefully()
    }

    private static func catalogURL() -> URL {
        if let raw = ProcessInfo.processInfo.environment["TAUGE_CATALOG_PATH"], !raw.isEmpty {
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        }
        if let raw = UserDefaults.standard.string(forKey: "TaugeCatalogPath"), !raw.isEmpty {
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        }
        if let raw = ProcessInfo.processInfo.environment["SHELLX_CATALOG_PATH"], !raw.isEmpty {
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        }
        if let raw = UserDefaults.standard.string(forKey: "ShellXCatalogPath"), !raw.isEmpty {
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        }
        return HostStore.defaultDatabaseURL()
    }

    private static func runMCP(service: RemoteCommandService) async throws {
        while let line = readLine() {
            guard let data = line.data(using: .utf8),
                  let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let id = request["id"]
            let method = request["method"] as? String ?? ""
            let params = request["params"] as? [String: Any] ?? [:]
            if method.hasPrefix("notifications/") { continue }
            let response: [String: Any]
            do {
                response = try await handleMCP(method: method, id: id, params: params, service: service)
            } catch {
                response = ["jsonrpc": "2.0", "id": id ?? NSNull(),
                            "error": ["code": -32000, "message": error.localizedDescription]]
            }
            let output = try JSONSerialization.data(withJSONObject: response, options: [.sortedKeys])
            FileHandle.standardOutput.write(output)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
    }

    private static func handleMCP(method: String,
                                  id: Any?,
                                  params: [String: Any],
                                  service: RemoteCommandService) async throws -> [String: Any] {
        switch method {
        case "initialize":
            return ["jsonrpc": "2.0", "id": id ?? NSNull(),
                    "result": ["protocolVersion": "2025-06-18",
                                "instructions": MCP.instructions,
                                "capabilities": ["tools": [:]],
                                "serverInfo": ["name": "tauge", "version": TaugeAppInfo.version]]]
        case "notifications/initialized":
            return ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": [:]]
        case "ping":
            return ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": [:]]
        case "tools/list":
            return ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": ["tools": MCP.tools]]
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let result = try await MCP.call(name: name, arguments: arguments, service: service)
            return ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]
        default:
            return ["jsonrpc": "2.0", "id": id ?? NSNull(),
                    "error": ["code": -32601, "message": "Method not found"]]
        }
    }
}
