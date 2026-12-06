/// The one switch for team mode (CEO, CTO, leads, workers; `tell`, `hire`, seat guards).
///
/// Team mode is removed from Vmux (13 Nov 2026): with `isEnabled` false no team is
/// read or started, no terminal is a team seat, no caller is restricted and the interface
/// offers no team. Agents still open panes (Claude or Codex), write to them and read them
/// with the ordinary pane commands. The `cmux` tool has its own copy of this value
/// (`CMUXCLI.teamsEnabled`); keep both equal.
public enum TraceTeamMode {
    public static let isEnabled = false
}
