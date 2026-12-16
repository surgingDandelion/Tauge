import Foundation

/// Portable, credential-free description of a workspace.
///
/// Hosts are referenced by their visible attributes (name, address, user, group
/// path), never by credentials or secrets. Import matches them against the local
/// catalog and reports anything that could not be resolved.
public struct WorkspaceTemplate: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public struct HostRef: Codable, Sendable, Equatable {
        public var name: String
        public var hostname: String
        public var port: Int
        public var username: String
        public var groupPath: String?

        public init(name: String, hostname: String, port: Int, username: String, groupPath: String?) {
            self.name = name
            self.hostname = hostname
            self.port = port
            self.username = username
            self.groupPath = groupPath
        }
    }

    public struct Pane: Codable, Sendable, Equatable {
        public var id: UUID
        public var host: HostRef
        public var showsSFTP: Bool
        public var terminalDirectory: String?
        public var lastRemoteDirectory: String?
        /// The source host's startup command at export time. Informational:
        /// importing never changes what a local host runs on connect.
        public var startupCommand: String?

        public init(id: UUID, host: HostRef, showsSFTP: Bool = false,
                    terminalDirectory: String? = nil, lastRemoteDirectory: String? = nil,
                    startupCommand: String? = nil) {
            self.id = id
            self.host = host
            self.showsSFTP = showsSFTP
            self.terminalDirectory = terminalDirectory
            self.lastRemoteDirectory = lastRemoteDirectory
            self.startupCommand = startupCommand
        }
    }

    public var schemaVersion: Int
    public var name: String
    public var colorHex: String?
    public var layout: String
    public var tree: BoardSplitNode?
    public var focusedPaneID: UUID?
    public var panes: [Pane]

    public init(schemaVersion: Int = WorkspaceTemplate.currentSchemaVersion,
                name: String,
                colorHex: String? = nil,
                layout: String = "list",
                tree: BoardSplitNode? = nil,
                focusedPaneID: UUID? = nil,
                panes: [Pane] = []) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.colorHex = colorHex
        self.layout = layout
        self.tree = tree
        self.focusedPaneID = focusedPaneID
        self.panes = panes
    }

    public static func make(board: BoardDefinition,
                            hostsByID: [UUID: SSHHost],
                            groupPath: (UUID?) -> String?) -> WorkspaceTemplate? {
        var panes: [Pane] = []
        for pane in board.panes {
            guard let host = hostsByID[pane.hostID] else { return nil }
            panes.append(Pane(id: pane.id,
                              host: HostRef(name: host.name,
                                            hostname: host.hostname,
                                            port: host.port,
                                            username: host.username,
                                            groupPath: groupPath(host.groupID)),
                              showsSFTP: pane.showsSFTP,
                              terminalDirectory: pane.terminalDirectory,
                              lastRemoteDirectory: pane.lastRemoteDirectory,
                              startupCommand: host.startupCommand))
        }
        return WorkspaceTemplate(name: board.name,
                                 colorHex: board.colorHex,
                                 layout: board.layout,
                                 tree: board.tree,
                                 focusedPaneID: board.focusedPaneID,
                                 panes: panes)
    }

    /// Host resolution result for importing a template on this machine.
    public struct Resolution: Equatable, Sendable {
        public var hostForPane: [UUID: UUID]
        public var missing: [Pane]
    }

    /// Matches template hosts by address + port first, then by unique name, then
    /// by group path + name. Ties are rejected so a wrong machine is never picked.
    public func resolveHosts(hosts: [SSHHost], groupPaths: [UUID: String]) -> Resolution {
        var resolved: [UUID: UUID] = [:]
        var missing: [Pane] = []
        for pane in panes {
            if let id = Self.match(pane.host, hosts: hosts, groupPaths: groupPaths) {
                resolved[pane.id] = id
            } else {
                missing.append(pane)
            }
        }
        return Resolution(hostForPane: resolved, missing: missing)
    }

    private static func match(_ ref: HostRef, hosts: [SSHHost], groupPaths: [UUID: String]) -> UUID? {
        let address = ref.hostname.lowercased()
        if !address.isEmpty {
            let byAddress = hosts.filter {
                $0.hostname.lowercased() == address && $0.port == ref.port
                    && (ref.username.isEmpty || $0.username == ref.username)
            }
            if byAddress.count == 1 { return byAddress[0].id }
            if byAddress.count > 1 {
                let narrowed = byAddress.filter { $0.name == ref.name }
                if narrowed.count == 1 { return narrowed[0].id }
            }
        }
        let byName = hosts.filter { $0.name == ref.name && $0.port == ref.port }
        if byName.count == 1 { return byName[0].id }
        if let path = ref.groupPath, !path.isEmpty {
            let keyed = byName.filter { host in
                guard let groupID = host.groupID else { return false }
                return groupPaths[groupID] == path
            }
            if keyed.count == 1 { return keyed[0].id }
        }
        return nil
    }

    /// Builds a fresh workspace from the resolved panes. Pane IDs are regenerated
    /// so importing the same template twice never collides. Missing hosts are
    /// skipped (their leaves are pruned from the split tree).
    public func instantiate(resolution: Resolution, existingBoardIDs: Set<UUID> = []) -> BoardDefinition? {
        let resolvedPanes = panes.filter { resolution.hostForPane[$0.id] != nil }
        guard !resolvedPanes.isEmpty else { return nil }
        var idMap: [UUID: UUID] = [:]
        var newPanes: [BoardPaneDefinition] = []
        for pane in resolvedPanes {
            guard let hostID = resolution.hostForPane[pane.id] else { continue }
            let newID = UUID()
            idMap[pane.id] = newID
            newPanes.append(BoardPaneDefinition(id: newID,
                                                hostID: hostID,
                                                showsSFTP: pane.showsSFTP,
                                                terminalDirectory: pane.terminalDirectory,
                                                lastRemoteDirectory: pane.lastRemoteDirectory))
        }
        func remap(_ node: BoardSplitNode) -> BoardSplitNode? {
            switch node {
            case .pane(let id):
                guard let mapped = idMap[id] else { return nil }
                return .pane(mapped)
            case .split(let axis, let fraction, let first, let second):
                let a = remap(first)
                let b = remap(second)
                if let a, let b { return .split(axis: axis, fraction: fraction, first: a, second: b) }
                return a ?? b
            }
        }
        let mappedTree = tree.flatMap { remap($0) }
        let focused = focusedPaneID.flatMap { idMap[$0] } ?? newPanes.first?.id
        var board = BoardDefinition(name: name,
                                    colorHex: colorHex,
                                    panes: newPanes,
                                    layout: layout,
                                    tree: mappedTree,
                                    focusedPaneID: focused)
        if existingBoardIDs.contains(board.id) { board = BoardDefinition(name: name, colorHex: colorHex, panes: newPanes, layout: layout, tree: mappedTree, focusedPaneID: focused) }
        return board
    }

    /// Validates and decodes JSON produced by export.
    public static func decode(_ data: Data) throws -> WorkspaceTemplate {
        let template = try JSONDecoder().decode(WorkspaceTemplate.self, from: data)
        guard template.schemaVersion >= 1, template.schemaVersion <= currentSchemaVersion else {
            throw TemplateError.unsupportedVersion(template.schemaVersion)
        }
        guard !template.panes.isEmpty else { throw TemplateError.empty }
        return template
    }

    public enum TemplateError: LocalizedError, Equatable {
        case unsupportedVersion(Int)
        case empty

        public var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let version): return "Unsupported workspace template version: \(version)"
            case .empty: return "Workspace template contains no panes"
            }
        }
    }
}
