import SwiftUI

/// The light on every Glyph app tile (`glyphTileShade` in the Rig repo's docs/family/*-tile.svg),
/// laid over every agent's face on the Mac and the iPhone so the faces match the family's tiles.
enum TileLight {
    static let gradient = LinearGradient(stops: [
        .init(color: .white.opacity(0.22), location: 0),
        .init(color: .white.opacity(0.04), location: 0.45),
        .init(color: .black.opacity(0.06), location: 0.72),
        .init(color: .black.opacity(0.26), location: 1),
    ], startPoint: .top, endPoint: .bottom)
}

/// The agents' colours (the owner, 2026-11-21: "it's not creative, colorful and amazing like Dots, Grok
/// Bot, Muse"). One deliberate set of twelve hues, each a lit gradient (lighter and a touch warmer at
/// the top, deeper and a touch cooler at the bottom, the way a lit object turns), all solved to the
/// SAME contrast against white, so the faces read as one family at every hue: white on the middle is
/// 4.6:1, on the lightest top at least 3.3:1, on the bottom about 7:1. The hues skip the band from
/// amber through yellow to olive (no gold, ever) and every green, which is the chief of staff's alone.
/// The same agent is always the same colour, on the Mac and the phone, from its folder's name alone:
/// no vault file is read or written for it. Mac and iPhone share this file.
enum FacePalette {
    struct Hue: Hashable {
        let name: String
        /// Top of the gradient, the middle (what a manifest stores), the bottom.
        let top: UInt32, base: UInt32, deep: UInt32
    }

    static let hues: [Hue] = [
        Hue(name: "coral", top: 0xE35F74, base: 0xCC4744, deep: 0xA13418),
        Hue(name: "rose", top: 0xDC619B, base: 0xC9456E, deep: 0xA22F43),
        Hue(name: "persimmon", top: 0xE3634A, base: 0xC74F00, deep: 0xA2350F),
        Hue(name: "pink", top: 0xD065B5, base: 0xC1488A, deep: 0x9E305C),
        Hue(name: "magenta", top: 0xBB6DD2, base: 0xB14EAA, deep: 0x923479),
        Hue(name: "violet", top: 0x977AEC, base: 0x935ACA, deep: 0x7D3D97),
        Hue(name: "indigo", top: 0x6B86F3, base: 0x6E66D8, deep: 0x6246A7),
        Hue(name: "blue", top: 0x2791EC, base: 0x3C71D9, deep: 0x3F4FAD),
        Hue(name: "azure", top: 0x0096DB, base: 0x0077CE, deep: 0x0054A7),
        Hue(name: "cerulean", top: 0x0098C1, base: 0x007BB9, deep: 0x005899),
        Hue(name: "cyan", top: 0x009AA2, base: 0x007F9F, deep: 0x005C85),
        Hue(name: "teal", top: 0x009B7E, base: 0x00837E, deep: 0x00616C),
    ]

    /// The chief of staff, and only the chief: office green, lit the same way, with a ring of it.
    static let lead = Hue(name: "green", top: 0x2F9F3D, base: 0x008000, deep: 0x0A5F0A)
    static let chiefID = "general"

    /// The life areas the owner named get a hue that suits them and keeps neighbours apart in a list.
    static let domains: [String: String] = [
        "health": "coral", "well": "coral", "fitness": "coral",
        "business": "persimmon", "work": "persimmon",
        "family": "pink", "friends": "pink", "relationships": "pink",
        "dreams": "rose", "love": "rose",
        "notes": "magenta", "creative": "magenta",
        "estate": "violet", "faith": "violet", "spirit": "violet",
        "career": "indigo", "legal": "indigo",
        "learning": "blue", "school": "blue",
        "tax": "azure", "email": "azure",
        "inbox": "cerulean", "travel": "cerulean", "home": "cerulean",
        "dev": "cyan", "code": "cyan", "research": "cyan",
        "wealth": "teal", "money": "teal", "finance": "teal",
    ]

    /// The agent's hue: the chief's green; else a palette hue the agent stored (New teammate offers the
    /// palette); else the one its area is given above; else one picked from its name, the same every time.
    /// Anything else stored (the 2026-11-07 greys, this morning's green, hues retired before) is ignored.
    static func hue(for slug: String, stored: UInt32? = nil) -> Hue {
        if slug == chiefID { return lead }
        if let s = stored, let h = hues.first(where: { $0.base == s }) { return h }
        if let n = domains[slug], let h = hues.first(where: { $0.name == n }) { return h }
        // FNV-1a, so the pick spreads across the palette and does not move between launches.
        let hash = slug.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
        return hues[Int(hash % UInt32(hues.count))]
    }

    /// The hue whose middle is this colour (a `Look.color`), or the chief's.
    static func hue(base: UInt32) -> Hue { hues.first { $0.base == base } ?? lead }

    static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static func gradient(_ h: Hue) -> LinearGradient {
        LinearGradient(colors: [color(h.top), color(h.base), color(h.deep)], startPoint: .top, endPoint: .bottom)
    }
}

/// An agent's tile: the lit gradient of its hue, the family tile's light over it, a soft glow of its
/// own colour beneath (a coloured shadow, never a grey one), and for the chief of staff a ring of
/// green around it. The face and the mark go on top. Mac and iPhone draw every tile through this.
struct FaceTileBackground<S: Shape>: View {
    let shape: S
    let hue: FacePalette.Hue
    let size: CGFloat
    var body: some View {
        shape.fill(FacePalette.gradient(hue))
            .overlay(shape.fill(TileLight.gradient))
            .frame(width: size, height: size)
            .shadow(color: FacePalette.color(hue.base).opacity(size < 30 ? 0 : 0.32), radius: size * 0.09, y: size * 0.05)
            .overlay {
                if hue == FacePalette.lead {
                    let gap = max(2.5, size * 0.085)
                    shape.stroke(FacePalette.color(hue.top).opacity(0.85), lineWidth: max(1.5, size * 0.035))
                        .frame(width: size + 2 * gap, height: size + 2 * gap)
                }
            }
    }
}
