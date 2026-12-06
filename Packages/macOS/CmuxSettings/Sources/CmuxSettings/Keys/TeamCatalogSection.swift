import Foundation

/// Settings under the dotted-id prefix `team.*`: Vmux team management.
public struct TeamCatalogSection: SettingCatalogSection {
    /// Which Claude and Codex launches get the team tools (`cmux team mcp`, seven `team_*`
    /// tools). Exported into every new terminal as `CMUX_TEAM_MCP`, which the agent wrappers
    /// read at launch: `team` (default) attaches them only in a pane that belongs to a team
    /// (a seat a team opened, or a lead's pane), `all` in every agent launch, `off` in none.
    /// A launch with `--strict-mcp-config` or under a managed no-sideload policy never gets
    /// them. Read at each spawn: a change applies to the next terminal.
    public let mcp = JSONKey<String>(
        id: "team.mcp",
        defaultValue: "team"
    )

    /// Creates the team settings section with its default keys.
    public init() {}
}
