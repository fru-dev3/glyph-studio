import Foundation

/// A team: a named set of agents that talk as one. Each team is one of the engine's missions (the
/// engine calls them projects): it has a lead (the owner), its members (consulted and informed), and
/// an outcome and a date only when it works toward something. Its chat lives in the mission's own
/// threads, and every member is brought into each turn, so they share one conversation
/// (the owner, 2026-11-26: "create a collection of bots to work on a particular mission ... have the team
/// either chat directly with that team or have the team work on achieving a particular mission").
struct Team: Identifiable, Hashable, Decodable {
    struct Member: Hashable, Decodable { var slug: String; var role: String }
    var slug: String
    var name: String
    var status: String
    var outcome: String?
    var target: String?
    var domains: [Member]
    /// How the team works: its personality, said in your words; goes with every message.
    var notes: String?
    /// Specialists and apps it may use: its tools.
    var specialists: [String] = []
    var apps: [String] = []
    /// Kept on this Mac: only local models, nothing to a cloud model.
    var localOnly = false
    /// When it was made (ISO), so a new team shows in the sidebar before its first chat.
    var created: String?

    var id: String { Teams.prefix + slug }
    /// The lead first, then the rest in the engine's order.
    var members: [String] {
        let lead = domains.first { $0.role == "owner" }?.slug
        return (lead.map { [$0] } ?? []) + domains.map(\.slug).filter { $0 != lead }
    }
    var lead: String? { members.first }

    enum CodingKeys: String, CodingKey { case slug, name, status, outcome, target, domains, notes, specialists, apps, localOnly, created }
    init(slug: String, name: String, status: String = "active", outcome: String? = nil, target: String? = nil, domains: [Member]) {
        self.slug = slug; self.name = name; self.status = status; self.outcome = outcome; self.target = target; self.domains = domains
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        slug = try c.decode(String.self, forKey: .slug)
        name = (try? c.decode(String.self, forKey: .name)) ?? slug
        status = (try? c.decode(String.self, forKey: .status)) ?? "active"
        outcome = (try? c.decode(String.self, forKey: .outcome))?.nonEmpty
        target = (try? c.decode(String.self, forKey: .target))?.nonEmpty
        domains = (try? c.decode([Member].self, forKey: .domains)) ?? []
        notes = (try? c.decode(String.self, forKey: .notes))?.nonEmpty
        specialists = (try? c.decode([String].self, forKey: .specialists)) ?? []
        apps = (try? c.decode([String].self, forKey: .apps)) ?? []
        localOnly = (try? c.decode(Bool.self, forKey: .localOnly)) ?? false
        created = try? c.decode(String.self, forKey: .created)
    }

    /// At work: it has chats, or it is new (two weeks), so old missions stay in Teams only.
    func working(now: Date = AppClock.now, chats: Bool) -> Bool {
        if chats { return true }
        guard let c = created, let d = ISO8601DateFormatter().date(from: c) ?? TeamEditor.date(String(c.prefix(10))) else { return false }
        return now.timeIntervalSince(d) < 14 * 86_400
    }
}

enum Teams {
    static let prefix = "mission/"

    /// "mission/lisbon-trip" -> "lisbon-trip"; nil for an agent that is not a team.
    static func slug(_ id: String) -> String? {
        guard id.hasPrefix(prefix) else { return nil }
        let s = String(id.dropFirst(prefix.count))
        return s.isEmpty || s.contains("/") || s.hasPrefix(".") ? nil : s
    }

    /// The teams still at work, from the engine.
    static func load() async -> [Team] {
        ((try? await Engine.json(["projects", "list", "--status", "active"], as: [Team].self)) ?? []).filter { !$0.members.isEmpty }
    }

    /// The engine's verb for a new team: the first member leads, the rest are consulted. An outcome
    /// and a date make it a team on a mission; without them it is a team you simply talk to.
    static func createArgs(name: String, members: [String], outcome: String = "", target: Date? = nil,
                           specialists: [String] = [], apps: [String] = []) -> [String] {
        var a = ["projects", "create", "--name", name]
        if let lead = members.first { a += ["--owner", lead] }
        for m in members.dropFirst() { a += ["--consult", m] }
        if let o = outcome.nonEmpty { a += ["--outcome", o] }
        for s in specialists { a += ["--specialist", s] }
        for x in apps { a += ["--app", x] }
        if let target {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            a += ["--target", f.string(from: target)]
        }
        return a + ["--json"]
    }

    /// What changes a team: `projects set` for its words, then attach/detach for who and what it uses.
    static func editArgs(from old: Team, name: String, members: [String], outcome: String, target: Date?, notes: String,
                         localOnly: Bool, specialists: [String], apps: [String]) -> [[String]] {
        var set = ["projects", "set", old.slug, "--name", name, "--outcome", outcome, "--notes", notes, "--local-only", localOnly ? "true" : "false"]
        if let target { set += ["--target", ymd(target)] }
        var out = [set + ["--json"]]
        let lead = members.first
        for d in old.members where !members.contains(d) { out.append(["projects", "detach", old.slug, "--domain", d]) }
        for d in members where !old.members.contains(d) || (d == lead) != (d == old.lead) {
            out.append(["projects", "attach", old.slug, "--domain", "\(d):\(d == lead ? "owner" : "consulted")"])
        }
        for s in old.specialists where !specialists.contains(s) { out.append(["projects", "detach", old.slug, "--specialist", s]) }
        for s in specialists where !old.specialists.contains(s) { out.append(["projects", "attach", old.slug, "--specialist", s]) }
        for a in old.apps where !apps.contains(a) { out.append(["projects", "detach", old.slug, "--app", a]) }
        for a in apps where !old.apps.contains(a) { out.append(["projects", "attach", old.slug, "--app", a]) }
        return out
    }

    static func ymd(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }

    /// What a team's chat carries on every turn: its personality, in the words you gave it.
    static func guide(_ t: Team?) -> String? { guide(notes: t?.notes) }
    static func guide(notes: String?) -> String? {
        guard let n = notes?.nonEmpty else { return nil }
        return "How this team works, in the owner's words. Follow it on every reply:\n\(n)"
    }

    /// The team's line under its name: who is on it, then what it is for.
    static func line(_ t: Team, name: (String) -> String) -> String {
        let who = t.members.map(name).joined(separator: ", ")
        guard let o = t.outcome else { return "Team: \(who)" }
        return "Team: \(who) · \(o)"
    }
}

/// `@` in a message: name an agent (or a team) and it is brought into that turn, reading with the
/// one you are talking to (the owner, 2026-11-26: "a single addressable point using the @ symbol").
enum Mentions {
    struct Candidate: Hashable { var handle: String; var name: String; var ids: [String] }

    /// What you type after `@`: the name when it is one word, else the agent's id ("@estate-legacy").
    static func handle(name: String, id: String) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty, !n.contains(where: { $0.isWhitespace || $0 == "@" }) { return n }
        return id.split(separator: "/").last.map(String.init) ?? id
    }

    /// The word being typed after a trailing `@` ("" right after it), or nil when not mentioning.
    static func typing(_ draft: String) -> String? {
        guard let at = draft.lastIndex(of: "@") else { return nil }
        if at > draft.startIndex, !draft[draft.index(before: at)].isWhitespace { return nil }  // an email
        let after = draft[draft.index(after: at)...]
        guard after.count <= 32, !after.contains(where: \.isWhitespace) else { return nil }
        return String(after)
    }

    /// The candidates for what is being typed: handles and names that start with it, then contain it.
    static func suggest(_ typed: String, from all: [Candidate], limit: Int = 6) -> [Candidate] {
        let q = typed.lowercased()
        guard !q.isEmpty else { return Array(all.prefix(limit)) }
        let starts = all.filter { $0.handle.lowercased().hasPrefix(q) || $0.name.lowercased().hasPrefix(q) }
        let has = all.filter { !starts.contains($0) && ($0.handle.lowercased().contains(q) || $0.name.lowercased().contains(q)) }
        return Array((starts + has).prefix(limit))
    }

    /// The draft with the trailing `@word` replaced by the chosen handle and a space.
    static func complete(_ draft: String, with c: Candidate) -> String {
        guard let at = draft.lastIndex(of: "@") else { return draft + "@\(c.handle) " }
        return String(draft[..<at]) + "@\(c.handle) "
    }

    /// Every agent a message names with `@`, in order and once each (a team names all its members).
    static func ids(in text: String, from all: [Candidate]) -> [String] {
        var lookup: [String: Candidate] = [:]
        for c in all {
            var keys = [c.handle.lowercased(), c.name.lowercased().filter { !$0.isWhitespace },
                        c.name.lowercased().filter { $0.isLetter || $0.isNumber }]
            if c.ids.count == 1 { keys += c.ids.map { ($0.split(separator: "/").last.map(String.init) ?? $0).lowercased() } }
            for k in keys where lookup[k] == nil { lookup[k] = c }
        }
        var out: [String] = []
        let words = text.split(whereSeparator: { $0.isWhitespace })
        for w in words where w.hasPrefix("@") {
            let token = w.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)(\"'")).lowercased()
            guard let c = lookup[token] else { continue }
            for id in c.ids where !out.contains(id) { out.append(id) }
        }
        return out
    }
}
