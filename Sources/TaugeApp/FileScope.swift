import Foundation

/// Which list the rail shows.
enum RailSection: Sendable {
    case sessions
    case files
}

/// One tab's or workspace's file window: the rail to the right of the terminals
/// (session list or file tree) and the file panel beside it.
///
/// Every tab and workspace owns one, so a panel opened in one tab is never shown
/// in another and the two cannot affect each other.
@MainActor
final class FileScope: ObservableObject, Identifiable {
    /// Owner id: the tab id, the workspace id, or the start page's id.
    let id: UUID
    @Published var railVisible: Bool
    @Published var railSection: RailSection = .sessions
    let tree: FileTreeModel
    let viewer: FileViewerModel

    init(id: UUID, railVisible: Bool) {
        self.id = id
        self.railVisible = railVisible
        let tree = FileTreeModel()
        let viewer = FileViewerModel()
        viewer.tree = tree
        self.tree = tree
        self.viewer = viewer
    }

    /// Stable SwiftUI identities for the parts of the row that must reset when
    /// the selected tab or workspace changes (never for the terminals).
    var railKey: String { "rail-\(id.uuidString)" }
    var panelKey: String { "panel-\(id.uuidString)" }
    var lifecycleKey: String { "lifecycle-\(id.uuidString)" }
}
