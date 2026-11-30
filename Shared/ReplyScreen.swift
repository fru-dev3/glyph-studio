import Foundation
import GlyphAI
import GlyphCapture

/// A reply's screen: when a screen beats words, the agent ends its answer with a fenced block of
/// A2UI 1.0 messages in the Glyph catalog (```a2ui, one message a line), and Glyph Bot draws it with
/// GlyphCore's own renderer (`A2UISurfaceView`), as Glyph X and Wealth draw the hub's (the owner, 2026-11-24:
/// "are you using the a2ui for good formatting of the chat?"). The words above stay the whole answer;
/// the screen is extra. A block that does not parse is dropped, never shown as code.
enum ReplyScreen {
    static let fence = "```a2ui"

    /// The words without the block, and the block's messages.
    static func split(_ reply: String) -> (text: String, messages: [JSONValue]) {
        guard let start = reply.range(of: fence) else { return (reply, []) }
        let rest = reply[start.upperBound...]
        let end = rest.range(of: "```")
        let body = end.map { String(rest[..<$0.lowerBound]) } ?? String(rest)
        let after = end.map { String(rest[$0.upperBound...]) } ?? ""
        let text = (String(reply[..<start.lowerBound]) + after).trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, A2UI.messages(jsonl: body))
    }

    /// One stream per reply, kept while the app runs, so what is picked on a screen survives a redraw.
    /// ponytail: never emptied; a chat holds tens of replies, add a cap if threads grow to thousands.
    @MainActor private static var streams: [String: A2UIStream] = [:]

    /// The surfaces a reply brought (none for words alone).
    @MainActor static func surfaces(_ reply: String) -> [A2UISurface] {
        let messages = split(reply).messages
        guard !messages.isEmpty else { return [] }
        if let s = streams[reply] { return s.surfaces }
        let s = A2UIStream(messages)
        streams[reply] = s
        return s.surfaces
    }

    /// What a press on the screen says back to the agent, as your next message.
    static func said(_ a: A2UIAction) -> String {
        let shown = a.userMessage ?? a.name
        let ctx = a.context.compactMap { k, v -> String? in
            switch v {
            case .string(let s): return "\(k): \(s)"
            case .number(let n): return "\(k): \(n.formatted())"
            case .bool(let b): return "\(k): \(b)"
            case .array(let xs): return "\(k): " + xs.compactMap(\.string).joined(separator: ", ")
            default: return nil
            }
        }.sorted()
        return ctx.isEmpty ? shown : "\(shown) (\(ctx.joined(separator: "; ")))"
    }

    /// What the agent is told it may draw. The parts and rules are the hub's (`A2UI_PROMPT` in
    /// the hub's inbox server, GlyphCapture `A2UI.md`); keep the three in step.
    static let prompt = """
    When a screen beats words (a choice between a few options, a date or time to pick, a place, a comparison, an amount over time, or a list to confirm), end your reply with one fenced block the app draws, after any SAVE: lines:
    \(fence)
    {"version": "1.0", "createSurface": {"surfaceId": "s1", "catalogId": "dev.fru.glyph/catalog/v1"}}
    {"version": "1.0", "updateComponents": {"surfaceId": "s1", "components": [{"id": "root", "component": "Card", "child": "col"}, ...]}}
    {"version": "1.0", "updateDataModel": {"surfaceId": "s1", "path": "/", "value": {...}}}
    ```
    One message a line; components are a flat list, one with id "root", children named by id. Parts (! required): Card child! | Column children! | Row children! | List children! | Text text! variant (title, body, caption) | Divider | Button child! (a Text's id) action! {"event": {"name": "<verb>", "context": {...}}} variant (primary, default) | ChoicePicker options! [{"label", "value"}] value! ({"@path"}) | DateTimeInput value! ({"@path"}) | Chart kind (bar, line) label points! [{"label", "value"}] unit | TodoItem title! time done | TagChip name! | Place name! address.
    Never for chat, a greeting or a short plain answer. The words still say everything; at most 30 parts in one Card; only their own data, never an invented figure.
    """
}
