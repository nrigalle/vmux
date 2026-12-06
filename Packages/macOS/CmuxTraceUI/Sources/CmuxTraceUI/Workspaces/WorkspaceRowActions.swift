/// What a workspace row can do, bound to one workspace by the list.
struct WorkspaceRowActions {
    let select: () -> Void
    let newSession: () -> Void
    let showDetails: () -> Void
    /// Opens the window that links sessions of the workspace.
    let linkSessions: () -> Void
    /// Shows the workspace's link beside the terminals.
    let showLink: () -> Void
    /// Closes the workspace and its sessions, asking first when something still runs.
    let close: () -> Void
    /// Gives the workspace a new name; an empty one returns to the automatic name.
    let rename: (String) -> Void
}
