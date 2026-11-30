import GlyphCapture
import SwiftUI

/// The left rail on every screen: the team (Ben first, then whoever spoke last), what needs you,
/// and the boards. Sizes from design/gen.py `rail()`.
struct TeamRail: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var boards = BoardLines()
    @State private var hits: [ChatHit] = []
    @FocusState private var searchFocused: Bool
    private var state: TeamState { TeamState.shared }

    var body: some View {
        @Bindable var model = model
        let asks = state.asks
        let waitingOn = Set(asks.map(\.domain))
        VStack(alignment: .leading, spacing: 0) {
            // The brand block, and it comes first (the owner, 2026-10-31, twice: "which app is this. I've
            // told you the branding on top left should be consistent"). Before this the row opened
            // with a Spacer and three icons pushed right, so the top left corner named no app at all.
            // No tagline: he rejected it as wrapping and redundant. The gear stays a place in the
            // content pane, never a window ("I don't want pop-up config pages").
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                    .frame(width: 30, height: 30)
                // The app's own name, so the sidebar can never disagree with the app that is installed.
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Glyph Bot")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 54)
            // Below the window's own buttons. The title bar is hidden, so the rail starts at the
            // window's top edge and the close, minimise and zoom buttons were drawn over the mark
            // and the first letter of the name: the brand check read "Giyph Bot" off the screen,
            // and the check's pictures, which painted the buttons on by hand, were taken for the
            // fault (found 2026-11-20, in a picture from the window server).
            .padding(.top, 24)
            // The logo and the name only on that line, as in every Glyph Mac app (2026-11-27). Hiding the
            // sidebar is the standard toggle, in the title strip beside the window's buttons (also Control-Command-S).
            .overlay(alignment: .topLeading) {
                Button { withAnimation(.easeOut(duration: 0.2)) { model.railOpen = false } } label: {
                    Image(systemName: "sidebar.left").font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.secondary)
                        .frame(width: 26, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Hide the sidebar").padding(.leading, 76).padding(.top, 3)
                .probe("collapse") { withAnimation(.easeOut(duration: 0.2)) { model.railOpen = false } }
            }
            // The way out of Settings, the same in every Glyph Mac app: named, at the top, Esc too
            // (GlyphSettingsBack; the owner, 2026-11-27: an X "is not very obvious").
            if model.route == .settings { GlyphSettingsBack(app: "Glyph Bot") { model.leaveSettings() }.probe("settings.back") { model.leaveSettings() } }

            // Search is always there, a field of its own (the owner, 2026-11-26), with the tabs under it.
            // New team or agent at the end of the search's row: the header holds only the app's name now.
            HStack(spacing: 8) { searchField; newMenu.padding(.trailing, 16).padding(.top, 4).padding(.bottom, 12) }
            tabs(count: asks.count)

            ScrollView {
                VStack(spacing: 0) {
                    if model.tab == .sources && !model.searching {
                        ForEach(SourceID.allCases) { s in sourceRow(s) }
                        Text("Record").font(.ui(12, .semibold)).foregroundStyle(Ink.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 4)
                        decisionsRow
                        tagsRow
                    } else {
                        let rows = teammates(waitingOn: waitingOn, anyWaiting: !asks.isEmpty)
                        let unread = { (t: Teammate) in t.id == AppModel.chiefID ? !asks.isEmpty : waitingOn.contains(t.id) }
                        if model.tab == .all, !model.searching {
                            // Ben, then what you pinned, then the teams at work, then every agent.
                            let pins = model.pinned.compactMap { model.teammate($0) }.filter { $0.id != AppModel.chiefID }
                            let teams = workingTeams.filter { !model.pinned.contains($0.id) }
                            ForEach(rows.prefix(1)) { row($0, unread: unread($0)) }
                            if !pins.isEmpty { section("Pinned", "pin.fill"); ForEach(pins) { row($0, unread: unread($0)) } }
                            // The Teams heading is the way to every team (it was an icon in the header until 2026-11-27).
                            teamsHeading
                            ForEach(teams) { row($0, unread: false) }
                            section("Agents", "person.fill")
                            ForEach(rows.dropFirst().filter { !model.pinned.contains($0.id) }) { row($0, unread: unread($0)) }
                        } else {
                            ForEach(rows) { row($0, unread: unread($0)) }
                        }
                        if rows.isEmpty && (!model.searching || hits.isEmpty) { empty }
                        if model.searching, !hits.isEmpty { chatHits }
                    }
                }
            }
            .scrollIndicators(.never)
            Spacer(minLength: 0)
            // The family's one foot (GlyphSidebarFoot, the owner 2026-11-27): the gear (an X that says Back in
            // Settings), the vault in two words, the iPhone and the round coffee button, in one row.
            GlyphSidebarFoot(live: Vault.exists, reads: true, app: "Glyph Bot",
                             iphone: ("Glyph Bot", URL(string: "https://glyph.fru.dev/bot")!),
                             settingsOpen: model.route == .settings, back: { model.leaveSettings() }) { model.go(.settings) }
        }
        .background(Ink.surface)
        .task(id: "\(model.team.map(\.id))\(model.tab)") { boards = BoardLines.read() }
        .onChange(of: query) { model.searching = query.nonEmpty != nil }
        .onChange(of: model.searching) { if !model.searching { query = ""; hits = [] } }
        // Words inside past chats, from the engine's index, a moment after you stop typing.
        .task(id: query) {
            guard let q = query.nonEmpty, q.count >= 2 else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            hits = await ChatHit.search(q)
        }
    }

    // MARK: header

    private func tabs(count: Int) -> some View {
        HStack(spacing: 6) {
            tab(.all, "All")
            tab(.needsYou, count > 0 ? "Needs you \(count)" : "Needs you")
            tab(.sources, "Sources")
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
    }

    private func tab(_ t: AppModel.RailTab, _ title: String) -> some View {
        let on = model.tab == t
        let go = {
            model.tab = t
            if t == .needsYou { model.go(.needsYou) }
            if t == .sources, !Self.isSourcePlace(model.route) { model.go(.sources(nil)) }
        }
        return Button(action: go) {
            Text(title).font(.ui(13, on ? .semibold : .medium)).foregroundStyle(on ? Ink.onInk : Ink.text)
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(on ? Ink.text : Ink.chip)).contentShape(Capsule())
        }
        .buttonStyle(.plain).probe("tab:\(t.rawValue)", action: go)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.tertiary)
            TextField("", text: $query, prompt: Text("Search agents and chats").foregroundStyle(Color(hex: 0x9A9F9B)))
                .studioDictatable($query)
                .textFieldStyle(.plain).font(.ui(13.5)).focused($searchFocused)
                .onExitCommand { query = ""; searchFocused = false }
                .probeField("rail-search", text: $query)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Color(hex: 0xB0B4B1))
                }
                .buttonStyle(.plain).help("Clear").probe("close-search") { query = "" }
            }
        }
        .padding(.horizontal, 12).frame(height: 32)
        .contentShape(Capsule()).onTapGesture { searchFocused = true }
        .probe("Search teammates") { searchFocused = true }
        .background(Capsule().fill(Ink.chip))
        .padding(.leading, 16).padding(.top, 4).padding(.bottom, 12)
    }


    // MARK: rows

    /// All: the whole team. Needs you: Ben (who holds every ask) and whoever is waiting.
    /// Searching filters by name or last line.
    private func teammates(waitingOn: Set<String>, anyWaiting: Bool) -> [Teammate] {
        var list = model.team
        if model.searching, let q = query.nonEmpty?.lowercased() {
            return list.filter { $0.name.lowercased().contains(q) || lastLine($0).lowercased().contains(q) }
        }
        if model.tab == .needsYou { list = list.filter { $0.id == AppModel.chiefID ? anyWaiting : waitingOn.contains($0.id) } }
        return list
    }

    /// Teams with chats or made in the last two weeks, newest chat first, as sidebar rows.
    private var workingTeams: [Teammate] {
        model.teams.compactMap { t -> (Teammate, Date)? in
            let last = Threads.all(t.id).first?.at
            guard t.working(chats: last != nil), let mate = model.teammate(t.id) else { return nil }
            return (mate, last ?? .distantPast)
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private func section(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
            Text(title).font(.ui(12.5, .semibold))
        }
        .foregroundStyle(Ink.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 4)
    }

    private var teamsHeading: some View {
        let go = { model.go(.teams) }
        return Button(action: go) {
            HStack(spacing: 6) {
                Image(systemName: "person.3.fill").font(.system(size: 11, weight: .semibold))
                Text("Teams").font(.ui(12.5, .semibold))
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(model.route == .teams ? Ink.text : Ink.tertiary)
            .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Every team").probe("teams", action: go)
    }

    /// What the teammate said last (its own words, not the engine's task title).
    private func lastLine(_ t: Teammate) -> String {
        t.needsYou ? (TeamActivity.latest(for: t.id).0.nonEmpty ?? t.last) : t.last
    }

    private var selected: String? {
        switch model.route {
        case .chat(let id), .role(let id), .watch(let id): return id
        case .needsYou: return state.asks.first?.domain
        // The team screen is Ben's own place, reached from his header, so his row stays lit.
        case .weekly, .newTeammate, .team: return AppModel.chiefID
        // Settings is no one's place: no row stays lit while it is open.
        case .settings: return nil
        case .newTeam, .teams, .editTeam: return "teams"
        case .sources(let s): return "source:\(s ?? "vault")"
        case .decisions: return "decisions"
        case .tags: return "tags"
        }
    }

    static func isSourcePlace(_ r: AppModel.Route) -> Bool {
        if case .sources = r { return true }
        return r == .decisions
    }

    private func row(_ t: Teammate, unread: Bool) -> some View {
        let open = { model.go(.chat(t.id)) }
        let team = model.team(t.id)
        let pinned = model.pinned.contains(t.id)
        return Button(action: open) {
            HStack(spacing: 12) {
                // A team is its members' faces, as a group chat shows who is in it.
                if let team { TeamFaces(ids: team.members, size: 42) }
                else { Avatar(look: t.look, size: 42, mood: unread ? .asking : .rest) }
                // Name and one fact (when it last spoke); the sentence lives in the chat (the owner: "too wordy").
                HStack(alignment: .firstTextBaseline) {
                    Text(t.name).font(.ui(14.5, .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(t.time).font(.ui(12)).monospacedDigit().foregroundStyle(Ink.tertiary)
                }
                Circle().fill(unread ? Ink.green : .clear).frame(width: 9, height: 9)
                    .accessibilityLabel(unread ? "Waiting on you" : "")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected == t.id ? Ink.chip : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(PinOnHover(pinned: pinned, show: t.id != AppModel.chiefID) { model.togglePin(t.id) })
        .contextMenu {
            if t.id != AppModel.chiefID { Button(pinned ? "Unpin" : "Pin to the top") { model.togglePin(t.id) } }
            if let team { Button("Edit team") { model.go(.editTeam(team.slug)) } }
        }
        .padding(.horizontal, 8)
        .probe("row:\(t.id)", action: open)
        .probe("pin:\(t.id)") { model.togglePin(t.id) }
    }

    private func sourceRow(_ src: SourceID) -> some View {
        let st = boards.sources[src]
        let open = { model.go(.sources(src.rawValue)) }
        let live = st?.state == .connected
        return placeRow(id: "source:\(src.rawValue)", title: src.title,
                        line: st.map { $0.state == .connected ? $0.detail : "\(SourcesScreen.word($0.state)) · \($0.detail)" } ?? "", action: open) {
            Image(systemName: src.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(live ? Ink.greenText : Ink.secondary)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(live ? Ink.greenSoft : Ink.chip))
        }
    }

    private var decisionsRow: some View {
        placeRow(id: "decisions", title: "Decisions", line: boards.decisions, action: { model.go(.decisions) }) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.text)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.chip))
        }
    }

    /// Every Glyph app has a Tags place, holding its own subset of the one register
    /// (the owner, 2026-11-18: tags are how he finds things again).
    private var tagsRow: some View {
        placeRow(id: "tags", title: "Tags", line: TagsScreen.note, action: { model.go(.tags) }) {
            Image(systemName: "number").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.text)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.chip))
        }
    }

    private func placeRow<Icon: View>(id: String, title: String, line: String, action: @escaping () -> Void, @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon()
                VStack(alignment: .leading, spacing: -1) {
                    Text(title).font(.ui(14.5, .semibold)).foregroundStyle(Ink.text)
                    Text(line).font(.ui(13)).foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected == id ? Ink.chip : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .probe("board:\(id)", action: action)
    }

    /// + is always there (the owner, 2026-11-26: "how can i create teams, where's the button"): New team
    /// always, New agent where this Mac may write agents into the vault.
    @ViewBuilder private var newMenu: some View {
        let team = { model.go(.newTeam) }, agent = { model.go(.newTeammate) }
        let m = Menu {
            Button { team() } label: { Label("New team", systemImage: "person.3") }
            if Vault.handWritable { Button { agent() } label: { Label("New agent", systemImage: "person.badge.plus") } }
        } label: {
            Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.text)
                .frame(width: 32, height: 32).background(Circle().fill(Ink.chip)).contentShape(Circle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("New team or agent")
        .probe("New team", action: team)
        if Vault.handWritable { m.probe("New teammate", action: agent) } else { m }
    }

    /// What the search found inside past chats: who said it and the words, opening that thread.
    @ViewBuilder private var chatHits: some View {
        Text("In your chats").font(.ui(12, .semibold)).foregroundStyle(Ink.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 4)
        ForEach(hits) { h in
            let open = { model.openThread[h.agent] = h.thread; model.go(.chat(h.agent)) }
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    Avatar(look: model.teammate(h.agent)?.look ?? Teammate.look(for: h.agent), size: 30, mood: .rest)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.name(h.agent)).font(.ui(13, .semibold)).foregroundStyle(Ink.text)
                        Text(h.snippet).font(.ui(12.5)).foregroundStyle(Ink.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 7).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.horizontal, 8).probe("hit:\(h.id)", action: open)
        }
    }

    private var empty: some View {
        Text(model.searching ? "Nothing matches \u{201C}\(query)\u{201D}."
             : model.problem != nil ? "No vault, so no team. Glyph Bot shows nothing it cannot read."
             : model.tab == .needsYou ? "Nobody is waiting on you."
             : model.loaded ? "No teammates yet." : "")
            .font(.ui(12.5)).foregroundStyle(Ink.tertiary).padding(.horizontal, 20).padding(.vertical, 12)
    }
}

/// The Sources tab's one-line summaries: each source's status, and the open decisions.
struct BoardLines: Equatable {
    var sources: [SourceID: SourceStatus] = [:]
    var decisions = ""

    static func read(root: URL = Vault.root, today: Date = AppClock.now) -> BoardLines {
        var out = BoardLines()
        for s in SourceID.allCases { out.sources[s] = Sources.status(s, root: root, now: today) }
        let fm = FileManager.default
        var open: [String] = []
        for slug in Sources.domainSlugs(root) {
            let dir = root.appending(path: "data/domains/\(slug)/memory/decisions")
            for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasSuffix(".md") {
                let m = Frontmatter.read(dir.appending(path: f))
                if (m["status"] ?? "open") == "open" { open.append(m["due"] ?? "") }
            }
        }
        let nearest = open.filter { !$0.isEmpty }.min()
        out.decisions = open.isEmpty ? "None open" : "\(open.count) open" + (nearest.map { ", nearest \(short($0))" } ?? "")
        return out
    }

    /// "2026-11-06" -> "Nov 6".
    static func short(_ ymd: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: ymd) else { return ymd }
        f.dateFormat = "MMM d"; return f.string(from: d)
    }
}

/// One place a search found in past chats (`glyph-bot search <q> --json`).
struct ChatHit: Identifiable, Hashable, Decodable {
    var domain: String
    var session_id: String
    var role: String?
    var content: String
    var id: String { "\(session_id)|\(content.prefix(40))" }
    var thread: String { session_id }

    /// The agent the chat belongs to; the engine keeps a team's threads as `_mission-<slug>`.
    var agent: String { domain.hasPrefix("_mission-") ? Teams.prefix + domain.dropFirst("_mission-".count) : domain }

    /// The words, without Markdown marks or the engine's own links.
    var snippet: String {
        var s = content.replacingOccurrences(of: #"\]\([a-z]+://[^)]*\)"#, with: "]", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[\[\]*_#`]"#, with: "", options: .regularExpression)
        return s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    static func search(_ q: String) async -> [ChatHit] {
        let all = (try? await Engine.json(["search", q, "--limit", "12"], as: [ChatHit].self)) ?? []
        var seen = Set<String>()
        return all.filter { seen.insert($0.session_id).inserted }   // one hit per conversation
    }
}

/// The sidebar folded: a strip of faces under the window's buttons, to open any chat in one click,
/// with the way back out at the top and Settings at the bottom.
struct FoldedRail: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 10) {
            RoundIcon(symbol: "sidebar.left", label: "Show the sidebar", id: "expand") { withAnimation(.easeOut(duration: 0.2)) { model.railOpen = true } }
            RoundIcon(symbol: "person.3.fill", label: "Teams", id: "teams") { model.go(.teams) }
            Rectangle().fill(Ink.line).frame(width: 28, height: 1).padding(.vertical, 2)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.team) { t in
                        let on = model.route == .chat(t.id)
                        Button { model.go(.chat(t.id)) } label: {
                            Avatar(look: t.look, size: 40, mood: t.needsYou ? .asking : .rest)
                                .padding(3)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Ink.chip : .clear))
                        }
                        .buttonStyle(.plain).help(t.name).probe("row:\(t.id)") { model.go(.chat(t.id)) }
                    }
                }
            }
            .scrollIndicators(.never)
            RoundIcon(symbol: "gearshape", label: "Settings") { model.go(.settings) }.padding(.bottom, 14)
        }
        .padding(.top, 40)
        .frame(maxHeight: .infinity)
        .background(Ink.surface)
    }
}

/// A team's faces, packed into one avatar's space: two side by side, three in a triangle, four in a grid.
struct TeamFaces: View {
    @Environment(AppModel.self) private var model
    let ids: [String]
    var size: CGFloat = 42
    var body: some View {
        let shown = Array(ids.prefix(4)), n = shown.count
        let f = n <= 1 ? size : size * (n == 2 ? 0.62 : 0.55)
        ZStack {
            ForEach(Array(shown.enumerated()), id: \.element) { i, id in
                Avatar(look: model.teammate(id)?.look ?? Teammate.look(for: id), size: f, mood: .rest)
                    .overlay(Circle().strokeBorder(Ink.surface, lineWidth: 1.5))
                    .offset(Self.spot(i, n, size, f))
            }
        }
        .frame(width: size, height: size)
    }
    static func spot(_ i: Int, _ n: Int, _ s: CGFloat, _ f: CGFloat) -> CGSize {
        let d = (s - f) / 2
        switch n {
        case 2: return i == 0 ? CGSize(width: -d, height: -d * 0.6) : CGSize(width: d, height: d * 0.6)
        case 3: return [CGSize(width: 0, height: -d), CGSize(width: -d, height: d), CGSize(width: d, height: d)][i]
        case 4: return [CGSize(width: -d, height: -d), CGSize(width: d, height: -d), CGSize(width: -d, height: d), CGSize(width: d, height: d)][i]
        default: return .zero
        }
    }
}

/// A pin that shows only while the pointer is on the row, or always once pinned (progressive reveal).
struct PinOnHover: ViewModifier {
    let pinned: Bool
    let show: Bool
    let toggle: () -> Void
    @State private var over = false
    func body(content: Content) -> some View {
        content
            .onHover { over = $0 }
            .overlay(alignment: .topTrailing) {
                if show, over || pinned {
                    Button(action: toggle) {
                        Image(systemName: pinned ? "pin.fill" : "pin").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(pinned ? Ink.greenText : Ink.tertiary)
                            .frame(width: 22, height: 22).background(Circle().fill(Ink.surface)).contentShape(Circle())
                    }
                    .buttonStyle(.plain).help(pinned ? "Unpin" : "Pin to the top").padding(.top, 2).padding(.trailing, 4)
                }
            }
    }
}
