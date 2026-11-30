import Charts
import SwiftUI
import GlyphCapture

/// A reply cut into prose, Markdown tables (a run of lines starting with "|") and ```chart blocks,
/// drawn the same way on the Mac and the iPhone.
enum ReplyBlocks {
    enum Block { case prose(String), table([[String]]), chart(ReplyChart.Spec) }
    static func split(_ text: String) -> [Block] {
        var out: [Block] = [], prose: [String] = [], rows: [[String]] = []
        func flushProse() { let p = prose.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines); if !p.isEmpty { out.append(.prose(p)) }; prose = [] }
        func flushTable() { if rows.count > 1 { flushProse(); out.append(.table(rows)) } else { prose += rows.map { "| " + $0.joined(separator: " | ") + " |" } }; rows = [] }
        var fence: [String]?
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            // A ```chart block holding one JSON spec; anything it cannot read stays as text.
            if fence != nil {
                if t.hasPrefix("```") {
                    let body = fence!.joined(separator: "\n"); fence = nil
                    if let spec = try? JSONDecoder().decode(ReplyChart.Spec.self, from: Data(body.utf8)), spec.values.count == spec.labels.count, !spec.values.isEmpty {
                        flushProse(); out.append(.chart(spec))
                    } else { prose += ["```", body, "```"] }
                } else { fence!.append(line) }
                continue
            }
            if t == "```chart" { if !rows.isEmpty { flushTable() }; fence = []; continue }
            if t.hasPrefix("|") {
                let cells = t.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue } // the |---| line
                rows.append(cells)
            } else {
                if !rows.isEmpty { flushTable() }
                prose.append(line)
            }
        }
        if !rows.isEmpty { flushTable() }
        if let f = fence { prose += ["```chart"] + f }
        flushProse()
        return out.isEmpty ? [.prose(text)] : out
    }
}

extension ReplyText {
    /// An agent or team a reply may name, with the icon it wears.
    struct Name { var name: String; var id: String; var icon: String? }

    /// The text with every whole-word name in `tint`, bold, after its icon, linking to
    /// `glyph-bot://chat/<id>` (the owner, 2026-11-26: "highlighting them with proper hyperlink and icons").
    static func linked(_ text: AttributedString, names: [Name], tint: Color) -> Text {
        var rest = text
        let names = names.filter { $0.name.count > 2 }.sorted { $0.name.count > $1.name.count }
        var out = Text("")
        while true {
            // The earliest whole-word name left in the text.
            var best: (Range<AttributedString.Index>, Name)?
            for t in names {
                var from = rest.startIndex
                while from < rest.endIndex, let r = rest[from...].range(of: t.name) {
                    let before = r.lowerBound == rest.startIndex ? " " : String(rest.characters[rest.characters.index(before: r.lowerBound)])
                    let after = r.upperBound == rest.endIndex ? " " : String(rest.characters[r.upperBound])
                    if !before.first!.isLetter, !after.first!.isLetter, rest[r].link == nil {
                        if best == nil || r.lowerBound < best!.0.lowerBound { best = (r, t) }
                        break
                    }
                    from = r.upperBound
                }
            }
            guard let (r, t) = best else { break }
            var name = AttributedString(rest[r])
            name.link = URL(string: "glyph-bot://chat/\(t.id)")
            name.foregroundColor = tint
            name.inlinePresentationIntent = .stronglyEmphasized
            name.underlineStyle = Text.LineStyle?.none
            let icon = t.icon.map { Text(Image(systemName: $0)).font(.system(size: 12, weight: .semibold)).foregroundColor(tint) + Text("\u{2009}") } ?? Text("")
            out = out + Text(AttributedString(rest[rest.startIndex..<r.lowerBound])) + icon + Text(name)
            rest = AttributedString(rest[r.upperBound...])
        }
        return out + Text(rest)
    }
}

/// A Markdown table as a table: a bold header row, hairlines between rows, numbers on the right.
struct ReplyTable: View {
    let rows: [[String]]
    var rich: (String) -> Text = { Text($0) }
    var surface: Color
    var body: some View {
        let n = rows.map(\.count).max() ?? 0
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    GridRow {
                        ForEach(0..<n, id: \.self) { c in
                            let cell = c < row.count ? row[c] : ""
                            let number = cell.range(of: #"^[-+$€£]?[\d,.]+%?[kKmM]?$"#, options: .regularExpression) != nil
                            rich(cell).font(.system(size: 14, weight: i == 0 ? .semibold : .regular))
                                .foregroundStyle(i == 0 ? Color.secondary : Color.primary)
                                .gridColumnAlignment(number && i > 0 ? .trailing : .leading)
                                .padding(.vertical, 7)
                        }
                    }
                    if i < rows.count - 1 { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(surface))
        .textSelection(.enabled)
    }
}

/// A chart an agent asked for in its reply (a ```chart block), drawn natively in office green.
struct ReplyChart: View {
    struct Spec: Decodable, Equatable { var type: String?; var title: String?; var labels: [String]; var values: [Double] }
    let spec: Spec
    var tint: Color = .officeGreen
    var surface: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let t = spec.title, !t.isEmpty { Text(t).font(.system(size: 14, weight: .semibold)) }
            Chart(Array(zip(spec.labels, spec.values).enumerated()), id: \.offset) { _, p in
                if spec.type == "line" {
                    LineMark(x: .value("", p.0), y: .value("", p.1)).foregroundStyle(tint).interpolationMethod(.monotone)
                    PointMark(x: .value("", p.0), y: .value("", p.1)).foregroundStyle(tint)
                } else {
                    BarMark(x: .value("", p.0), y: .value("", p.1)).foregroundStyle(tint.gradient).cornerRadius(5)
                }
            }
            .frame(height: 180)
        }
        .padding(14)
        .frame(maxWidth: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(surface))
    }
}
