import Foundation

/// A team's Instructions as picks: one style, the habits, the goal line, then your own words. Stored as
/// plain lines in the team's notes, so the engine and every other reader see ordinary text. The Mac's
/// InstructionsEditor and the iPhone's both read and write them through this, so they agree.
enum Instructions {
    typealias Pick = (name: String, icon: String, line: String)

    static let styles: [Pick] = [
        ("Direct", "arrow.right.circle.fill", "Be plain and direct. Lead with the answer."),
        ("Warm", "sun.max.fill", "Be warm and encouraging, then honest."),
        ("Skeptic", "exclamationmark.magnifyingglass", "Push back. Question my assumptions and my numbers."),
        ("Coach", "figure.run", "Coach me: one sharp question, then the next move."),
        ("Brief", "text.alignleft", "Keep replies short: a few sentences unless I ask for more."),
        ("Thorough", "books.vertical.fill", "Be thorough: cover the options, the risks and the trade-offs."),
    ]
    static let habits: [Pick] = [
        ("Show the math", "function", "Always show the math."),
        ("Next step", "arrow.turn.down.right", "End with the next step."),
        ("Cite sources", "link", "Say where each number came from."),
        ("Tables for figures", "tablecells", "Put figures in a table."),
        ("Ask before acting", "hand.raised.fill", "Ask before acting on anything."),
        ("Draft, never send", "envelope.badge", "Draft messages to people; never send them."),
    ]
    static let goalPrefix = "Tie every answer back to the goal"

    static func lines(_ notes: String) -> [String] { notes.components(separatedBy: "\n") }
    static func style(_ notes: String) -> String? { styles.first { lines(notes).contains($0.line) }?.line }
    static func habits(_ notes: String) -> [String] { habits.map(\.line).filter(lines(notes).contains) }
    static func tied(_ notes: String) -> Bool { lines(notes).contains { $0.hasPrefix(goalPrefix) } }
    static func goalLine(goal: String?, by: String?) -> String? { goal.map { "\(goalPrefix): \($0)\(by.map { ", by \($0)" } ?? "")." } }

    /// What is left once the picks are taken out: your own words.
    static func extra(_ notes: String) -> String {
        let known = Set((styles + habits).map(\.line))
        return lines(notes).filter { !known.contains($0) && !$0.hasPrefix(goalPrefix) }.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    /// The notes again, one line per pick: style, goal, habits, then your words. Nil keeps what `notes` has.
    static func compose(_ notes: String, style: String?? = nil, habits h: [String]? = nil, tie: Bool? = nil,
                        goal: String?, by: String?, extra e: String? = nil) -> String {
        let s = style ?? Self.style(notes)
        let g = (tie ?? tied(notes)) ? goalLine(goal: goal, by: by) : nil
        let x = e ?? extra(notes)
        return ([s, g].compactMap { $0 } + (h ?? habits(notes)) + (x.isEmpty ? [] : [x])).joined(separator: "\n")
    }

    /// A habit switched: on joins in the list's order, off leaves.
    static func flip(_ notes: String, habit line: String) -> [String] {
        let on = habits(notes)
        return habits.map(\.line).filter { $0 == line ? !on.contains(line) : on.contains($0) }
    }
}
