public import CmuxTrace
import CmuxFoundation
public import SwiftUI

/// The team's Details page, over the terminals: every member with its place in the hierarchy,
/// its role, its model, whom it reports to and what it is doing, and the shared brief.
///
/// The app mounts it over the terminal area while ``TraceSidebarModel/hubDetailsLinkID`` names
/// its team; the hub stays beside it.
public struct HubDetailsPage: View {
    private let controller: HubDetailsController
    /// The host's first-click marker for the page's Back to terminals, nil for none.
    private let firstClickMarker: AnyView?

    /// Builds the roster from saved members, hook facts and terminal availability.
    public init(
        model: TraceSidebarModel, linkID: UUID, focusTerminal: @escaping (UUID) -> Void, deliverNow: @escaping () -> Void = {},
        memberActivity: @escaping @MainActor (UUID) -> HubMemberActivity? = { _ in nil },
        recover: (@MainActor (_ action: HubRecoveryAction, _ panelID: UUID, _ linkID: UUID) -> String?)? = nil,
        modelName: @escaping @MainActor (SessionProvider, String) -> String? = { _, _ in nil },
        firstClickMarker: AnyView? = nil
    ) {
        self.firstClickMarker = firstClickMarker
        controller = HubDetailsController(
            model: model, linkID: linkID, focusTerminal: focusTerminal, deliverNow: deliverNow,
            live: HubLive(
                activity: memberActivity, recover: recover
            ),
            modelName: modelName
        )
    }

    public var body: some View {
        let model = controller.model
        Group {
            if let link = model.links.link(controller.linkID) {
                HubDetailsContent(
                    title: controller.title(of: link),
                    subtitle: HubDetailsHeading.subtitle(project: link.projectName, memberCount: HubRoster.members(in: link).count, startedAt: link.createdAt, now: Date()),
                    link: link,
                    waits: model.links.waits,
                    team: HubDetailsTeam(
                        link: link, waits: model.links.waits, activity: controller.live.activity,
                        modelName: controller.modelName
                    ) { member in
                        model.sessions.session(onSurface: member.panelID)?.model
                    },
                    back: controller.close,
                    actions: controller.actions,
                    setHirePermissions: controller.setHirePermissions,
                    clearFailedHire: controller.clearFailedHire
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.traceCanvas)
        // The page has the keyboard each time it shows, and takes it back from a terminal it
        // covers and from nobody: Escape always leaves it, and nothing typed reaches a
        // terminal under it. The hub beside it keeps the keyboard the person gives it.
        .background(HubKeyboardHolder(holds: true, takesBack: true, escape: controller.close))
        // Escape also leaves it from one of its own controls reached with the keyboard.
        .onExitCommand(perform: controller.close)
        .cmuxFontMagnificationEnvironment()
        .environment(\.hubLive, controller.live)
        .environment(\.hubFirstClickMarker, firstClickMarker)
    }
}

/// What the Details page does to the window's state, apart from its view so that each choice
/// is a plain call.
@MainActor
struct HubDetailsController {
    let model: TraceSidebarModel
    let linkID: UUID
    /// Brings a member's terminal forward.
    let focusTerminal: (UUID) -> Void
    /// Starts delivering what was just queued.
    let deliverNow: () -> Void
    /// Removes a member from the team and says why it could not, nil when it did: the app's
    /// part, since a hire's terminal closes with it. Nil when the app gave no way to.
    /// What the app tells the hub live about the team's members.
    var live = HubLive()
    /// The name the app knows for a model, by provider and id; nil for none.
    var modelName: @MainActor (SessionProvider, String) -> String? = { _, _ in nil }

    /// Back to the terminals. A page that is no longer the one shown changes nothing.
    func close() {
        if model.hubDetailsLinkID == linkID { model.hubDetailsLinkID = nil }
    }

    /// Leaves the page, then brings a member's terminal forward: the terminal is in sight
    /// before it takes the keyboard.
    func openTerminal(_ panelID: UUID) {
        close()
        focusTerminal(panelID)
    }

    /// Changes what the team's hires may do without asking.
    func setHirePermissions(_ permissions: HubHirePermissions) {
        model.links.hubSetHirePermissions(permissions, in: linkID)
    }

    /// Lets a member go or brings it back, at once: no approval round for him (L15). The app
    /// then stops or resumes its process.
    func staff(_ act: HubStaffLabel.Act, panelID: UUID) -> String? {
        let refusal = HubMemberOperations.perform(act, on: panelID, in: linkID, model: model.links, recover: live.recover(panelID, in: linkID)
        )
        if refusal == nil { deliverNow() }
        return refusal
    }

    /// Takes a hire whose start failed off the page.
    func clearFailedHire(_ requestID: String) {
        model.links.hubClearFailedHire(requestID, in: linkID)
    }

    /// What a member's row does.
    func actions(for member: SessionLinkMember) -> HubDetailsRowActions {
        let panelID = member.panelID
        return HubDetailsRowActions(
            openTerminal: { openTerminal(panelID) },
            staff: { staff($0, panelID: panelID) }
        )
    }

    /// The team's title as the hub's header shows it: the workspace's name, or the members'
    /// names where a workspace holds several teams.
    func title(of link: SessionLink) -> String {
        Self.title(of: link, in: model)
    }

    /// The team's title in a window's model: also the plan window's.
    static func title(of link: SessionLink, in model: TraceSidebarModel) -> String {
        if let name = link.projectName, !name.isEmpty { return name }
        if model.links.activeLinks(inWorkspace: link.workspaceID).count > 1 {
            return LinkPanelTitle.name(of: link)
        }
        let workspace = model.workspaces.first { $0.id == link.workspaceID }?.title ?? ""
        return workspace.isEmpty ? String(localized: "trace.link.header", defaultValue: "Team", bundle: .module) : workspace
    }
}

/// The page drawn from plain values: the header, then the brief and the table, which scroll
/// together under it while the table's header row stays in sight.
struct HubDetailsContent: View {
    let title: String
    let subtitle: String
    let link: SessionLink
    let waits: [UUID: SessionLinkWait]
    let team: HubDetailsTeam
    let back: () -> Void
    let actions: (SessionLinkMember) -> HubDetailsRowActions
    /// Changes what the team's hires may do without asking.
    var setHirePermissions: (HubHirePermissions) -> Void = { _ in }
    /// Takes a hire whose start failed off the page, by its request.
    var clearFailedHire: (String) -> Void = { _ in }

    @Environment(\.cmuxGlobalFontMagnificationPercent) private var magnificationPercent
    /// The member the person asked to remove, while the page asks them to confirm.
    /// Why the last removal did not happen, until the person read it.

    /// Room kept between the header and what scrolls under it; the rest of the section's
    /// spacing scrolls away with the brief.
    private static let headerClearance: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            let scale = CGFloat(magnificationPercent) / 100
            let layout = HubDetailsColumns.layout(
                pageWidth: proxy.size.width, needs: needs(scale: scale), growth: HubDetailsMetrics.growth(percent: magnificationPercent)
            )
            VStack(spacing: 0) {
                HubDetailsHeader(title: title, subtitle: subtitle, back: back)
                    .padding(.horizontal, layout.margin)
                    .padding(.top, HubDetailsMetrics.verticalMargin)
                    .padding(.bottom, Self.headerClearance)
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        HubDetailsBriefCard(brief: link.brief, width: max(0, proxy.size.width - 2 * layout.margin), scale: scale)
                            .padding(.top, HubDetailsMetrics.sectionSpacing - Self.headerClearance)
                            .padding(.bottom, HubDetailsMetrics.sectionSpacing)
                        Section {
                            ForEach(team.entries) { entry in
                                let showsSeparator = entry.id != team.entries.last?.id
                                switch entry {
                                case let .member(row):
                                    let rowActions = actions(row.member.member)
                                    HubDetailsRowView(
                                        row: row, columns: layout.columns, link: link, waits: waits,
                                        showsSeparator: showsSeparator,
                                        actions: rowActions
                                    )
                                case let .pending(row):
                                    HubDetailsPendingRowView(row: row, columns: layout.columns, showsSeparator: showsSeparator) {
                                        clearFailedHire(row.id)
                                    }
                                }
                            }
                        } header: {
                            HubDetailsHeaderRow(columns: layout.columns)
                        }
                        if link.state != .ended {
                            HubDetailsHiresCard(selection: HubHirePermissions(of: link), choose: setHirePermissions)
                                .padding(.top, HubDetailsMetrics.sectionSpacing)
                        }
                    }
                    .padding(.horizontal, layout.margin)
                    .padding(.bottom, HubDetailsMetrics.verticalMargin)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }

    }

    /// The room the team's words need, measured in the fonts the table draws.
    /// - Parameter scale: The app's font magnification.
    private func needs(scale: CGFloat) -> HubDetailsNeeds {
        HubDetailsNeeds(
            rows: team.rows,
            pending: team.pending,
            titles: (
                model: HubDetailsHeaderRow.title(.model),
                reportsTo: HubDetailsHeaderRow.title(.reportsTo),
                action: String(localized: "trace.link.openTerminal", defaultValue: "Open terminal", bundle: .module)
            ),
            scale: scale
        )
    }
}
