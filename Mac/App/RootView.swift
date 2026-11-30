import SwiftUI

/// The window: the team rail, then whatever place is open.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { g in
            // The rail is a list of names, so it is fixed: it never grows with the window, because a
            // wider window should give its width to what you are reading, not to the index.
            // 329, and fixed: it no longer grows to 379 on a wide screen, because an index should
            // not take width from what you are reading. It does not shrink either. The header has
            // 210 points of fixed chrome (the app icon, five gaps, three round controls, the
            // spacer), so 329 leaves 119 for the name. At 312 that fell to 102 against a title
            // needing about 100: it still "fitted", but SwiftUI tightened the glyphs until they
            // touched, and the brand test read "Giyph Studio" off the render.
            let rail: CGFloat = model.railOpen ? 329 : 72
            let place = g.size.width - rail - 1
            HStack(spacing: 0) {
            Group { if model.railOpen { TeamRail() } else { FoldedRail() } }
                .frame(width: rail)
            Rectangle().fill(Ink.line).frame(width: 1)
            ZStack {
                Ink.surface
                // With no vault the pane is empty, under the warning. The rail already emptied itself
                // (AppModel.refresh), but the open place kept what it had drawn: the last thread's
                // cards with their buttons, and the chief's header (pictured 2026-11-20). Settings
                // stays, because that is where a vault is chosen.
                if model.problem == nil || model.route == .settings {
                    self.place.id(model.route) // a fresh screen per place, so nothing from the last one lingers
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.column, min(820, place - 56))
            }
        }
        .background(Ink.surface)
        // Control-Command-S folds the sidebar, as in every Mac app with one.
        .background { Button("") { withAnimation(.easeOut(duration: 0.2)) { model.railOpen.toggle() } }.keyboardShortcut("s", modifiers: [.command, .control]).opacity(0) }
        .ignoresSafeArea()
        .foregroundStyle(Ink.text)
        .overlay(alignment: .top) {
            if let p = model.problem {
                Text(p).font(.ui(13)).padding(10).background(Ink.warnSoft, in: Capsule()).foregroundStyle(Ink.warn)
                    .padding(.top, 30) // under the pane's header: at 12 it lay across the header's second line
                    .accessibilityIdentifier("problem")
            }
        }
    }

    @ViewBuilder private var place: some View {
        switch model.route {
        case .chat(let id): ChatScreen(teammateID: id)
        case .team: TeamScreen()
        case .needsYou: NeedsYouScreen()
        case .weekly: WeeklyNoteScreen()
        case .sources(let s): SourcesScreen(open: s)
        case .newTeammate: NewTeammateScreen()
        case .newTeam: TeamEditor(slug: nil)
        case .teams: TeamsScreen()
        case .editTeam(let s): TeamEditor(slug: s)
        case .role(let d): TeammateRoleScreen(domain: d)
        case .watch(let d): WatchWorkScreen(domain: d)
        case .decisions: DecisionsScreen()
        case .tags: TagsScreen()
        case .settings: SettingsScreen()
        }
    }
}
