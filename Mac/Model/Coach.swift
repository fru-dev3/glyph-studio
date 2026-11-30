import AppKit
import Foundation

/// Setting a goal by talking, the way Meta's Muse does it (the owner, 2026-11-26, after trying it): pick a
/// part of life, a new chat opens with the agent for it, it asks one short question at a time with
/// answers you tap, says so plainly when a target is unsafe or unrealistic, and ends with the goal
/// written out. Omega owns goals, so the goal goes to Glyph Omega's Talk, where you accept it; Glyph
/// Bot never writes a goal itself.
enum GoalIntake {
    struct Category: Hashable, Identifiable {
        var title: String
        var symbol: String
        /// The agents that suit it, best first; Ben when none is on the team.
        var agents: [String]
        var id: String { title }
        var seed: String { title == "Something else" ? "I want to start a goal" : "I want to start a \(title.lowercased()) goal" }
    }

    /// Muse's seven, in its order.
    static let categories = [
        Category(title: "Health", symbol: "heart", agents: ["health", "well", "fitness"]),
        Category(title: "Relationships", symbol: "person.2", agents: ["family", "relationships", "friends"]),
        Category(title: "Finance", symbol: "dollarsign", agents: ["wealth", "finance", "money"]),
        Category(title: "Career", symbol: "briefcase", agents: ["career", "work", "business"]),
        Category(title: "Interests", symbol: "paintpalette", agents: ["learning", "explore", "interests", "hobbies"]),
        Category(title: "Productivity", symbol: "laptopcomputer", agents: ["productivity", "work"]),
        Category(title: "Something else", symbol: "checkmark.square", agents: []),
    ]

    /// Who takes this category: the first of its agents on the team, else the chief of staff.
    static func agent(for c: Category, team: [String]) -> String {
        c.agents.first(where: team.contains) ?? AppModel.chiefID
    }

    /// A chat is a goal intake when it opened with one of the seeds.
    static func isIntake(_ firstMessage: String?) -> Bool {
        guard let m = firstMessage?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return false }
        return m.hasPrefix("i want to start a") && m.hasSuffix("goal")
    }

    /// What goes with every message of an intake, after the marker (the chat never shows it).
    static let guide = """
    This chat sets a goal. Ask one short question at a time (what exactly, by when, why it matters, what gets in the way), and offer two to four likely answers as Buttons in the screen block, so they can be tapped; a free answer is always fine too. Read their existing goals first and say so if this one repeats or clashes with one. If the target is unsafe or unrealistic, say so plainly with the numbers, then offer three safer framings as Buttons. Keep each reply under 60 words. Once what, when and why are clear, write the goal back in one sentence and end with one line:
    GOAL: <the goal, short, in their words> | due: <YYYY-MM-DD or none> | why: <their reason>
    The app turns that line into a card that sends it to Glyph Omega, where they accept it; do not use SAVE for the goal itself.
    """

    struct Draft: Hashable {
        var title: String
        var due: String?
        var why: String?

        /// The words for Omega's Talk, which turns them into a proposed goal you accept there.
        var said: String {
            var s = "My goal: \(title)"
            if let due { s += ", by \(due)" }
            if let why { s += ". Why: \(why)" }
            return s
        }
        var omegaURL: URL? {
            var c = URLComponents(); c.scheme = "glyph-omega"; c.host = "talk"
            c.queryItems = [URLQueryItem(name: "text", value: said)]
            return c.url
        }
    }

    /// Takes the `GOAL:` line out of a reply.
    static func split(_ reply: String) -> (text: String, goal: Draft?) {
        var keep: [Substring] = [], goal: Draft?
        for line in reply.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            guard t.uppercased().hasPrefix("GOAL:") else { keep.append(line); continue }
            let parts = t.dropFirst(5).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let title = parts.first?.nonEmpty else { continue }
            var d = Draft(title: title)
            for p in parts.dropFirst() {
                let kv = p.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard kv.count == 2, let v = kv[1].nonEmpty, v.lowercased() != "none" else { continue }
                if kv[0].lowercased() == "due" { d.due = v } else if kv[0].lowercased() == "why" { d.why = v }
            }
            goal = d
        }
        return (keep.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), goal)
    }

    /// Hands the goal to Glyph Omega. False when Omega is not installed.
    @MainActor static func send(_ d: Draft) -> Bool {
        guard let url = d.omegaURL, NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return false }
        return NSWorkspace.shared.open(url)
    }
}

/// "What should I do today?": the engine's own ranked list for today (`glyph-bot today show`), from
/// goals in focus, open tasks and what is due, goes with the message so the plan is built from it.
enum Today {
    struct Item: Decodable { var kind: String?; var title: String; var domain: String?; var due: String?; var thread: [String]? }
    struct Show: Decodable { var date: String?; var items: [Item] }

    static func asked(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("today") && ["what should i", "plan my", "what do i", "focus on", "what's on", "whats on", "do today"].contains { t.contains($0) }
    }

    static func lines(_ s: Show, limit: Int = 12) -> String {
        s.items.prefix(limit).map { i in
            var l = "- \(i.title)"
            var meta: [String] = []
            if let d = i.domain { meta.append(d) }
            if let due = i.due { meta.append("due \(due)") }
            if let path = i.thread, path.count > 1 { meta.append("serves: \(path.joined(separator: " > "))") }
            if !meta.isEmpty { l += " (\(meta.joined(separator: "; ")))" }
            return l
        }.joined(separator: "\n")
    }

    static func excerpt(n: Int) async -> SourceExcerpt? {
        guard let s = try? await Engine.json(["today", "show"], as: Show.self), !s.items.isEmpty else { return nil }
        return SourceExcerpt(n: n, source: .vault, title: "Today, ranked by the engine", path: "glyph-bot today show", text: lines(s))
    }
}

/// Ideas: what the engine suggests asking this agent (`glyph-bot surface <agent>`, kept 6 hours),
/// offered as taps when a chat is empty, so there is never a blank page (Muse's Ideas).
enum Ideas {
    struct Surface: Decodable { var questions: [String]? }
    static func load(_ agent: String, limit: Int = 3) async -> [String] {
        guard Teams.slug(agent) == nil else { return [] }
        let s = try? await Engine.json(["surface", agent], as: Surface.self)
        return Array((s?.questions ?? []).filter { $0.count <= 160 }.prefix(limit))
    }
}
