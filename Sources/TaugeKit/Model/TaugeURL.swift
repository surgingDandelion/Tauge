import Foundation

/// Deep links handled by Tauge (`tauge://…`).
///
/// Only navigation and clipboard-style actions are supported: a URL never runs a
/// command on its own.
public struct TaugeURL: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case connect(host: String, sftp: Bool)
        case workspace(name: String)
        /// Import a workspace template file (path on this Mac).
        case workspaceTemplate(path: String)
        case quickCommand(nameOrID: String)
    }

    public let action: Action

    public static func parse(_ url: URL) -> TaugeURL? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "tauge" else { return nil }
        let hostPart = components.host?.lowercased() ?? ""
        let pathParts = components.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let queryItems = components.queryItems ?? []
        func value(_ name: String) -> String? {
            queryItems.first { $0.name.lowercased() == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        switch hostPart {
        case "connect", "sftp", "ssh":
            let target = value("host") ?? value("name") ?? pathParts.first ?? ""
            guard !target.isEmpty else { return nil }
            let sftp = hostPart == "sftp" || value("sftp").map { ["1", "true", "yes"].contains($0.lowercased()) } == true
            return TaugeURL(action: .connect(host: target, sftp: sftp))
        case "workspace", "workspaces":
            if let path = value("template") ?? value("path"), !path.isEmpty {
                return TaugeURL(action: .workspaceTemplate(path: path))
            }
            if let name = value("name") ?? pathParts.first, !name.isEmpty {
                return TaugeURL(action: .workspace(name: name))
            }
            return nil
        case "template":
            if let path = value("path") ?? value("template") ?? pathParts.first, !path.isEmpty {
                return TaugeURL(action: .workspaceTemplate(path: path))
            }
            return nil
        case "quick-command", "quick-commands", "quick":
            if let name = value("name") ?? value("id") ?? pathParts.first, !name.isEmpty {
                return TaugeURL(action: .quickCommand(nameOrID: name))
            }
            return nil
        default:
            return nil
        }
    }
}
