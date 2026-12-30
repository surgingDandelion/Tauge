import Foundation
import TaugeKit

enum MCP {
    static let instructions = """
    Call tauge_exec directly for a known machine, e.g. {"target":"web-01","command":"uptime; df -h"}.
    For partial names use tauge_find with {"query":"web"}, then pass the chosen machine id as target.
    """

    static let tools: [JSON] = {
        let target = ["type": "string", "description": "Exact saved name, hostname, IP or UUID."]
        let string = ["type": "string"]
        let boolean = ["type": "boolean"]
        let integer = ["type": "integer"]
        let machine: JSON = ["type": "object", "properties": ["id": string, "name": string, "host": string,
                                                              "port": integer, "group": string]]
        func tool(_ name: String, _ description: String, _ inputs: JSON, _ required: [String], _ outputs: JSON) -> JSON {
            var properties = outputs
            properties["ok"] = boolean
            properties["error"] = ["type": "object", "properties": ["code": string, "message": string, "hint": string,
                                                                    "candidates": ["type": "array", "items": machine]]] as JSON
            let input: JSON = ["type": "object", "properties": inputs, "required": required, "additionalProperties": false]
            let output: JSON = ["type": "object", "properties": properties, "required": ["ok"]]
            return ["name": name, "description": description, "inputSchema": input, "outputSchema": output]
        }
        let execInputs: JSON = [
            "target": target,
            "command": ["type": "string", "description": "Remote shell script, e.g. uptime; df -h"],
            "timeoutSeconds": ["type": "number", "minimum": 1, "maximum": Agent.maxSeconds, "default": 30] as JSON,
            "maxBytes": ["type": "integer", "minimum": 1, "maximum": Agent.maxBytes, "default": Agent.defaultBytes,
                         "description": "Shared stdout/stderr byte budget. If truncated, only the head and tail are retained."] as JSON
        ]
        let execOutputs: JSON = [
            "target": string, "stdout": string, "stderr": string, "exitCode": ["type": ["integer", "null"]],
            "durationMs": integer, "timedOut": boolean, "truncated": boolean, "totalBytes": integer, "returnedBytes": integer
        ]
        return [
            tool("tauge_exec", "Run a remote SSH command. " + Agent.guide + "\nFor partial names use tauge_find.",
                 execInputs, ["target", "command"], execOutputs),
            tool("tauge_find", "Search saved machines by name, host, group, tag or note. Use the returned id for ambiguous names.",
                 ["query": string, "limit": ["type": "integer", "minimum": 1, "maximum": 100, "default": 10] as JSON],
                 ["query"], ["count": integer, "machines": ["type": "array", "items": machine] as JSON, "truncated": boolean]),
            tool("tauge_info", "Inspect a single saved machine without connecting. Optional.", ["target": target],
                 ["target"], ["machine": machine]),
            ["name": "tauge_targets", "description": "Full catalog only. Prefer tauge_find for search or tauge_exec for known targets.",
             "inputSchema": ["type": "object", "properties": JSON(), "additionalProperties": false] as JSON]
        ]
    }()

    static func call(name: String, arguments: JSON, service: RemoteCommandService) async throws -> JSON {
        func required(_ key: String) throws -> String {
            guard let value = arguments[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw CLIError.usage("Missing or empty string: " + key) }
            return value
        }
        func number(_ key: String, _ fallback: Int, _ maximum: Int) throws -> Double {
            guard let value = arguments[key] else { return Double(fallback) }
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  (1...Double(maximum)).contains(n.doubleValue),
                  key == "timeoutSeconds" || n.doubleValue.rounded() == n.doubleValue
            else { throw CLIError.usage("Invalid " + key + ". See tool schema.") }
            return n.doubleValue
        }
        let result: JSON
        do {
            guard let tool = tools.first(where: { $0["name"] as? String == name }),
                  let input = tool["inputSchema"] as? JSON, let props = input["properties"] as? JSON,
                  arguments.keys.allSatisfy({ props[$0] != nil }) else {
                throw CLIError.usage("Unknown tool or argument. See tools/list.")
            }
            switch name {
            case "tauge_targets":
                let text = try Agent.string(Agent.object(service.targets()))
                return ["content": [["type": "text", "text": text]]]
            case "tauge_find":
                result = try Agent.find(service, query: required("query"), limit: Int(number("limit", 10, 100)))
            case "tauge_info":
                result = ["ok": true, "machine": try Agent.object(service.info(required("target")))]
            case "tauge_exec":
                result = try await Agent.execute(service, target: required("target"), command: required("command"),
                                                 timeout: number("timeoutSeconds", 30, Agent.maxSeconds),
                                                 bytes: Int(number("maxBytes", Agent.defaultBytes, Agent.maxBytes)))
            default: throw CLIError.usage("Unknown tool: " + name)
            }
        } catch { result = Agent.failure(error) }
        return ["isError": result["ok"] as? Bool != true, "structuredContent": result,
                "content": [["type": "text", "text": try Agent.string(result)]]]
    }
}
