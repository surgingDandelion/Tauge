import Foundation

/// What will be lost if the app quits right now, summarised for the confirmation
/// dialog. Pure data so the policy can be checked without AppKit.
public struct QuitSummary: Equatable, Sendable {
    public var runningCommands: [String]
    public var activeTransfers: Int
    public var unsavedWorkspaces: [String]

    public init(runningCommands: [String] = [], activeTransfers: Int = 0, unsavedWorkspaces: [String] = []) {
        self.runningCommands = runningCommands
        self.activeTransfers = activeTransfers
        self.unsavedWorkspaces = unsavedWorkspaces
    }

    public var isEmpty: Bool {
        runningCommands.isEmpty && activeTransfers <= 0 && unsavedWorkspaces.isEmpty
    }

    public var needsConfirmation: Bool { !isEmpty }
}
