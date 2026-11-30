import SwiftUI

/// Teams, made and run like a crew (the owner, 2026-11-26: "manage teams thoroughly, from creating, to
/// updating, to giving additional personality and tools and access ... more images or icons").
/// Each team is one of the engine's missions, so every change here is an engine verb
/// (`projects create | set | attach | detach | archive`); Bot never writes the vault itself.

/// Every team as a card: its faces, what it is for, and what it has to work with.
struct TeamsScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "person.3.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.greenText)
                Text("Teams").font(.ui(22, .semibold))
                Text("\(model.teams.count)").font(.ui(15)).foregroundStyle(Ink.tertiary)
                Spacer()
            }
            .padding(.horizontal, 28).frame(height: 72)
            .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 16)], spacing: 16) {
                    newCard
                    ForEach(model.teams) { card($0) }
                }
                .padding(28)
            }
            .scrollIndicators(.hidden)
        }
        .background(Ink.canvas)
        .task { model.teams = await Teams.load() }
    }

    private var newCard: some View {
        Button { model.go(.newTeam) } label: {
            VStack(spacing: 12) {
                Image(systemName: "plus").font(.system(size: 26, weight: .semibold)).foregroundStyle(Ink.greenText)
                    .frame(width: 64, height: 64).background(Circle().fill(Ink.greenSoft))
                Text("New team").font(.ui(15, .semibold)).foregroundStyle(Ink.text)
            }
            .frame(maxWidth: .infinity, minHeight: 190)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ink.border, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func card(_ t: Team) -> some View {
        let open = { model.go(.chat(t.id)) }, edit = { model.go(.editTeam(t.slug)) }
        return Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    Faces(ids: t.members, size: 46)
                    Spacer()
                    RoundIcon(symbol: "slider.horizontal.3", label: "Edit \(t.name)", id: "edit-team:\(t.slug)", action: edit)
                }
                Text(t.name).font(.ui(16, .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                Text(t.outcome ?? "Talk to them together").font(.ui(13)).foregroundStyle(Ink.secondary)
                    .lineLimit(2, reservesSpace: true)
                HStack(spacing: 14) {
                    stat("person.2", "\(t.members.count)")
                    if let d = t.target { stat("calendar", BoardLines.short(d)) }
                    if !(t.specialists + t.apps).isEmpty { stat("wrench.and.screwdriver", "\((t.specialists + t.apps).count)") }
                    if t.notes != nil { stat("theatermasks", "") }
                    if t.localOnly { stat("lock", "") }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Ink.surface))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Ink.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).probe("team:\(t.slug)", action: open)
    }

    private func stat(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            if !text.isEmpty { Text(text).font(.ui(12.5)) }
        }
        .foregroundStyle(Ink.tertiary)
    }
}

/// Overlapping faces, the lead first with a small crown.
struct Faces: View {
    @Environment(AppModel.self) private var model
    let ids: [String]
    var size: CGFloat = 40
    var limit = 5
    var body: some View {
        HStack(spacing: -size * 0.28) {
            ForEach(Array(ids.prefix(limit).enumerated()), id: \.element) { i, id in
                Avatar(look: model.teammate(id)?.look ?? Teammate.look(for: id), size: size, mood: .rest)
                    .overlay(Circle().strokeBorder(Ink.surface, lineWidth: 2.5))
                    .overlay(alignment: .top) {
                        if i == 0, ids.count > 1 {
                            Image(systemName: "crown.fill").font(.system(size: size * 0.26)).foregroundStyle(Color(hex: 0x008000))
                                .offset(y: -size * 0.2)
                        }
                    }
                    .zIndex(Double(limit - i))
            }
            if ids.count > limit {
                Text("+\(ids.count - limit)").font(.ui(size * 0.3, .semibold)).foregroundStyle(Ink.secondary)
                    .frame(width: size, height: size).background(Circle().fill(Ink.chip))
                    .overlay(Circle().strokeBorder(Ink.surface, lineWidth: 2.5))
            }
        }
    }
}

/// A team's crew, personality, tools and access, in one page: the crew on the left as it will look,
/// what to pick from on the right, as faces and icons rather than lists of words.
struct TeamEditor: View {
    @Environment(AppModel.self) private var model
    /// The team being changed, or nil for a new one.
    let slug: String?

    @State private var name = ""
    @State private var picked: [String] = []
    @State private var outcome = ""
    @State private var hasDate = false
    @State private var target = Calendar.current.date(byAdding: .month, value: 1, to: AppClock.now) ?? AppClock.now
    @State private var notes = ""
    @State private var localOnly = false
    @State private var tools: [String] = []
    @State private var apps: [String] = []
    @State private var find = ""
    @State private var specialists: [Specialist] = []
    @State private var connected: [EngineApp] = []
    @State private var problem: String?
    @State private var busy = false
    @State private var loaded = false

    private var old: Team? { slug.flatMap { s in model.teams.first { $0.slug == s } } }

    var body: some View {
        VStack(spacing: 0) {
            bar
            HStack(alignment: .top, spacing: 0) {
                ScrollView { crew.padding(24) }.scrollIndicators(.hidden).frame(width: 380)
                Rectangle().fill(Ink.line).frame(width: 1)
                ScrollView { pickers.padding(24) }.scrollIndicators(.hidden)
            }
        }
        .background(Ink.canvas)
        .onChange(of: name) { problem = nil }
        .onChange(of: picked) { problem = nil }
        .task {
            if let t = old, !loaded {
                name = t.name; picked = t.members; outcome = t.outcome ?? ""; notes = t.notes ?? ""
                localOnly = t.localOnly; tools = t.specialists; apps = t.apps
                if let d = t.target.flatMap(Self.date) { hasDate = true; target = d }
            }
            loaded = true
            specialists = ((try? await Engine.json(["specialists", "list"], as: [Specialist].self)) ?? []).filter { $0.on ?? true }
            connected = ((try? await Engine.json(["apps", "list"], as: EngineApps.self))?.apps ?? []).filter { $0.status == "connected" }
        }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            RoundIcon(symbol: "chevron.left", label: "Back", id: "Cancel", action: cancel).keyboardShortcut(.cancelAction)
            Text(old == nil ? "New team" : name.nonEmpty ?? "Team").font(.ui(20, .semibold)).lineLimit(1)
            Spacer()
            if let problem { Text(problem).font(.ui(13)).foregroundStyle(Ink.warn).probe("problem-team") }
            if old != nil {
                RoundIcon(symbol: "archivebox", label: "Archive this team", id: "archive-team", action: archive)
            }
            PillButton(title: busy ? "Saving" : (old == nil ? "Create team" : "Save"), primary: true,
                       id: old == nil ? "create-team" : "save-team", action: save).disabled(busy)
        }
        .padding(.horizontal, 24).frame(height: 72)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    // MARK: the crew, as it will look

    private var crew: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Ink.greenSoft)
                if picked.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "person.3").font(.system(size: 30, weight: .semibold)).foregroundStyle(Ink.greenText)
                        Text("Pick agents on the right").font(.ui(13)).foregroundStyle(Ink.secondary)
                    }
                } else {
                    Faces(ids: picked, size: 64, limit: 6)
                }
            }
            .frame(height: 150)

            TextField("", text: $name, prompt: Text("Team name").foregroundStyle(Ink.tertiary))
                .textFieldStyle(.plain).font(.ui(22, .semibold))
                .probeField("team-name", text: $name)

            field("scope", "Goal") {
                TextField("", text: $outcome, prompt: Text("Optional. Empty means you just talk to them").foregroundStyle(Ink.tertiary), axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.plain).font(.ui(14.5))
                    .probeField("team-outcome", text: $outcome)
            }
            field("calendar", "By") {
                HStack {
                    Toggle38(isOn: $hasDate, label: "By a date")
                    if hasDate { DatePicker("", selection: $target, displayedComponents: .date).labelsHidden().datePickerStyle(.field).frame(width: 120) }
                    Spacer()
                }
            }
            // The team's own system prompt (the owner, 2026-11-26: "where do I put additional custom system
            // prompts"): sent with every message to the team, as many lines as you like.
            field("text.quote", "Instructions") {
                InstructionsEditor(notes: $notes, goal: outcome.nonEmpty, by: hasDate ? Teams.ymd(target) : nil, members: picked)
            }
            field("lock", "Access") {
                HStack(spacing: 10) {
                    // On means the cloud may answer, so the green reads as "allowed" (it read off before).
                    Toggle38(isOn: Binding(get: { !localOnly }, set: { localOnly = !$0 }), label: "Cloud models")
                    Text(localOnly ? "Only models on this Mac" : "Cloud models allowed").font(.ui(13.5)).foregroundStyle(Ink.secondary)
                    Spacer()
                }
                .probe("local-only") { localOnly.toggle() }
            }
        }
    }

    private func field<C: View>(_ symbol: String, _ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.greenText)
                .frame(width: 32, height: 32).background(Circle().fill(Ink.chip)).help(title)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.ui(12, .semibold)).foregroundStyle(Ink.tertiary)
                content()
            }
        }
    }

    // MARK: what to pick from

    private var pickers: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    heading("person.2.fill", "Crew", picked.isEmpty ? "The first you pick leads" : "\(model.name(picked[0])) leads")
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.tertiary)
                        TextField("", text: $find, prompt: Text("Find an agent").foregroundStyle(Ink.tertiary)).textFieldStyle(.plain).font(.ui(13))
                    }
                    .padding(.horizontal, 12).frame(width: 200, height: 30).background(Capsule().fill(Ink.chip))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 14) {
                    ForEach(agents) { member($0) }
                }
            }
            if !specialists.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    heading("wrench.and.screwdriver.fill", "Specialists", "Called in for jobs: research, plans, drafts")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 14) {
                        ForEach(specialists) { s in tile(Self.symbol(s.icon), s.name, on: tools.contains(s.id), id: "tool:\(s.id)") { flip(&tools, s.id) } }
                    }
                }
            }
            if !connected.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    heading("square.grid.2x2.fill", "Apps", "What it may reach")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 14) {
                        ForEach(connected) { a in tile("app.connected.to.app.below.fill", a.name, on: apps.contains(a.id), id: "app:\(a.id)") { flip(&apps, a.id) } }
                    }
                }
            }
        }
    }

    private func heading(_ symbol: String, _ title: String, _ hint: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.greenText)
            Text(title).font(.ui(16, .semibold))
            Text(hint).font(.ui(12.5)).foregroundStyle(Ink.tertiary)
        }
    }

    private var agents: [Teammate] {
        guard let q = find.nonEmpty?.lowercased() else { return model.team }
        return model.team.filter { $0.name.lowercased().contains(q) || $0.id.contains(q) }
    }

    private func member(_ t: Teammate) -> some View {
        let at = picked.firstIndex(of: t.id)
        let flip = { if let at { picked.remove(at: at) } else { picked.append(t.id) } }
        return Button(action: flip) {
            VStack(spacing: 6) {
                Avatar(look: t.look, size: 52, mood: at != nil ? .happy : .rest)
                    .overlay(Circle().strokeBorder(at != nil ? Ink.green : .clear, lineWidth: 3).padding(-4))
                    .overlay(alignment: .topTrailing) {
                        if let at {
                            Image(systemName: at == 0 ? "crown.fill" : "checkmark")
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 20, height: 20).background(Circle().fill(Ink.green)).offset(x: 6, y: -6)
                        }
                    }
                Text(t.name).font(.ui(12.5, at != nil ? .semibold : .regular)).foregroundStyle(at != nil ? Ink.text : Ink.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(t.name).probe("member:\(t.id)", action: flip)
    }

    private func tile(_ symbol: String, _ title: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(on ? .white : Ink.text)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(on ? Ink.green : Ink.chip))
                Text(title).font(.ui(12.5, on ? .semibold : .regular)).foregroundStyle(on ? Ink.text : Ink.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).probe(id, action: action)
    }

    private func flip(_ list: inout [String], _ id: String) {
        if let i = list.firstIndex(of: id) { list.remove(at: i) } else { list.append(id) }
    }

    /// The engine names specialists' icons the Lucide way; these are the same pictures in SF Symbols.
    static func symbol(_ lucide: String?) -> String {
        [
            "search": "magnifyingglass", "compass": "safari", "list-ordered": "list.number", "scale": "scalemass",
            "file-text": "doc.text", "pen-line": "pencil.line", "chart-column": "chart.bar", "history": "clock.arrow.circlepath",
            "radar": "dot.radiowaves.left.and.right", "badge-check": "checkmark.seal", "hammer": "hammer",
            "folder-input": "folder.badge.plus", "hand": "hand.raised", "sprout": "leaf", "shield-question": "questionmark.diamond",
            "messages-square": "bubble.left.and.bubble.right", "wrench": "wrench.adjustable", "heart-handshake": "heart",
            "graduation-cap": "graduationcap", "moon-star": "moon.stars",
        ][lucide ?? ""] ?? "sparkles"
    }

    static func date(_ ymd: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.date(from: ymd)
    }

    // MARK: actions

    private func cancel() { model.go(model.previous ?? .teams) }

    private func save() {
        guard let n = name.nonEmpty else { problem = "Give the team a name."; return }
        guard picked.count >= 2 else { problem = "A team needs two agents or more."; return }
        busy = true
        Task {
            defer { busy = false }
            do {
                var made = old?.slug
                if let t = old {
                    for args in Teams.editArgs(from: t, name: n, members: picked, outcome: outcome, target: hasDate ? target : nil,
                                               notes: notes, localOnly: localOnly, specialists: tools, apps: apps) {
                        _ = try await Engine.run(args)
                    }
                } else {
                    _ = try await Engine.run(Teams.createArgs(name: n, members: picked, outcome: outcome, target: hasDate ? target : nil,
                                                              specialists: tools, apps: apps))
                    model.teams = await Teams.load()
                    made = model.teams.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.slug
                    if let s = made, notes.nonEmpty != nil || localOnly {
                        _ = try await Engine.run(["projects", "set", s, "--notes", notes, "--local-only", localOnly ? "true" : "false", "--json"])
                    }
                }
                model.teams = await Teams.load()
                model.go(made.map { .chat(Teams.prefix + $0) } ?? .teams)
            } catch {
                problem = "The engine didn't save the team: \(error.localizedDescription)"
            }
        }
    }

    private func archive() {
        guard let s = old?.slug else { return }
        Task {
            _ = try? await Engine.run(["projects", "archive", s, "--json"])
            model.teams = await Teams.load()
            model.go(.teams)
        }
    }
}

struct Specialist: Decodable, Identifiable { var id: String; var name: String; var icon: String?; var on: Bool? }
struct EngineApp: Decodable, Identifiable { var id: String; var name: String; var status: String? }
struct EngineApps: Decodable { var apps: [EngineApp] }


/// A team's instructions, made the way ChatGPT's "Customize" and Grok's custom instructions do it
/// (the owner, 2026-11-26: "not sophisticated enough, or interactive ... goals tie into those"): pick a
/// style, switch on the habits you always want, tie it to the goal, write anything else, and see the
/// words the team will get. It all stays one plain text (the team's notes), a line per choice, so
/// nothing new is stored and what you typed before reads back as "Anything else".
struct InstructionsEditor: View {
    @Binding var notes: String
    var goal: String?
    var by: String?
    var members: [String]
    @State private var preview = false

    // The picks and how they become lines live in Shared/Instructions.swift, the iPhone's too.
    static var styles: [Instructions.Pick] { Instructions.styles }
    static var habits: [Instructions.Pick] { Instructions.habits }

    private func has(_ line: String) -> Bool { Instructions.lines(notes).contains(line) }
    private var tiedToGoal: Bool { Instructions.tied(notes) }

    /// What is left once the picks are taken out: your own words.
    private var extra: Binding<String> {
        Binding(get: { Instructions.extra(notes) }, set: { compose(extra: $0) })
    }

    private func compose(style: String?? = nil, habits: [String]? = nil, goal tie: Bool? = nil, extra: String? = nil) {
        notes = Instructions.compose(notes, style: style, habits: habits, tie: tie, goal: goal, by: by, extra: extra)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sent with every message to this team. Pick, tap, or write your own.")
                .font(.ui(12.5)).foregroundStyle(Ink.tertiary)

            section("Style") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(Self.styles, id: \.name) { s in
                        let on = has(s.line)
                        Button { compose(style: .some(on ? nil : s.line)) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: s.icon).font(.system(size: 18, weight: .semibold)).frame(height: 22)
                                Text(s.name).font(.ui(13, .medium))
                            }
                            .foregroundStyle(on ? Color.white : Ink.text)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Ink.green : Ink.chip))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(s.line).probe("style:\(s.name)") { compose(style: .some(on ? nil : s.line)) }
                    }
                }
            }

            section("Always") {
                FlowLayout(spacing: 8) {
                    ForEach(Self.habits, id: \.name) { h in
                        let on = has(h.line)
                        let flip = { compose(habits: Instructions.flip(notes, habit: h.line)) }
                        Button(action: flip) {
                            HStack(spacing: 6) {
                                Image(systemName: on ? "checkmark" : h.icon).font(.system(size: 11, weight: .bold))
                                Text(h.name).font(.ui(13, .medium))
                            }
                            .foregroundStyle(on ? Ink.greenText : Ink.text)
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(Capsule().fill(on ? Ink.greenSoft : Ink.chip))
                            .overlay(Capsule().strokeBorder(on ? Ink.green.opacity(0.5) : .clear))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain).help(h.line).probe("habit:\(h.name)", action: flip)
                    }
                }
            }

            if let goal {
                // The goal, as the thing every answer serves.
                Button { compose(goal: !tiedToGoal) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "scope").font(.system(size: 16, weight: .semibold)).foregroundStyle(tiedToGoal ? .white : Ink.greenText)
                            .frame(width: 34, height: 34).background(Circle().fill(tiedToGoal ? Ink.green : Ink.greenSoft))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tie every answer to the goal").font(.ui(13.5, .semibold)).foregroundStyle(Ink.text)
                            Text(goal + (by.map { " · by \($0)" } ?? "")).font(.ui(12.5)).foregroundStyle(Ink.secondary).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: tiedToGoal ? "checkmark.circle.fill" : "circle").font(.system(size: 18)).foregroundStyle(tiedToGoal ? Ink.green : Ink.tertiary)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.chip))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).probe("tie-goal") { compose(goal: !tiedToGoal) }
            }

            section("Anything else") {
                ZStack(alignment: .topLeading) {
                    if extra.wrappedValue.isEmpty {
                        Text("For example: I'm saving for early retirement at 45. Treat the house as untouchable.")
                            .font(.ui(14)).italic().foregroundStyle(Ink.tertiary.opacity(0.8)).padding(.top, 9).padding(.leading, 10).allowsHitTesting(false)
                    }
                    TextEditor(text: extra).font(.ui(14)).scrollContentBackground(.hidden).scrollIndicators(.never)
                        .padding(.horizontal, 5).padding(.vertical, 8).frame(minHeight: 110)
                        .probeField("team-notes", text: extra)
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.chip))
            }

            // What the team will actually read, so nothing is hidden.
            VStack(alignment: .leading, spacing: 10) {
                Button { withAnimation(.easeOut(duration: 0.2)) { preview.toggle() } } label: {
                    HStack(spacing: 8) {
                        Faces(ids: members, size: 22, limit: 4)
                        Text("What the team hears").font(.ui(13, .semibold)).foregroundStyle(Ink.text)
                        Text(notes.isEmpty ? "nothing extra yet" : "\(notes.split(separator: "\n").count) lines").font(.ui(12.5)).foregroundStyle(Ink.tertiary)
                        Spacer()
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.tertiary)
                            .rotationEffect(.degrees(preview ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).probe("instructions-preview") { preview.toggle() }
                if preview {
                    Text(Teams.guide(notes: notes) ?? "Nothing extra: the team answers in its own way.")
                        .font(.system(size: 12.5, design: .monospaced)).foregroundStyle(Ink.secondary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("instructions-text")
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Ink.border))
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.ui(12, .semibold)).foregroundStyle(Ink.tertiary)
            content()
        }
    }
}
