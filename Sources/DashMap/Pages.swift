import CoreGraphics
import CoreText
import DashCore
import Foundation

enum Ink {
    static func text(_ s: String, _ size: CGFloat, _ c: CGColor, bold: Bool = true, fit: CGFloat = .infinity) -> (CTLine, CGRect) {
        let f = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)!
        var l = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, [kCTFontAttributeName: f, kCTForegroundColorAttributeName: c] as CFDictionary))
        if fit < .infinity, CTLineGetTypographicBounds(l, nil, nil, nil) > fit {
            let dots = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, "…" as CFString, [kCTFontAttributeName: f, kCTForegroundColorAttributeName: c] as CFDictionary)); l = CTLineCreateTruncatedLine(l, fit, .end, dots) ?? l
        }
        var a: CGFloat = 0, d: CGFloat = 0; let w = CTLineGetTypographicBounds(l, &a, &d, nil)
        return (l, CGRect(x: 0, y: -a, width: CGFloat(w), height: a + d))
    }
    /// `at` is the left end of the baseline.
    static func put(_ l: CTLine, _ at: CGPoint, _ g: CGContext) { g.textMatrix = CGAffineTransform(scaleX: 1, y: -1); g.textPosition = at; CTLineDraw(l, g) }
}

/// The dash pages that are not the map. Few words, large, and clear of the round edge and the turn card.
public enum Page: Equatable, Sendable {
    public struct Row: Equatable, Sendable { public var title: String, value: String; public init(_ t: String, _ v: String) { title = t; value = v } }
    /// One big number with smaller ones below it.
    case figures(title: String, big: String, unit: String, rows: [Row])
    /// A list to pick from with the joystick.
    case list(title: String, rows: [Row], chosen: Int)
    case message(title: String, text: String)
    /// The rider's own photo, filling the glass.
    case photo(CGImage)

    public func draw(night: Bool, turnCard: Bool, in g: CGContext) {
        let paper = night ? Theme.c(0x14171C) : Theme.c(0xF4F1EA), ink = night ? Theme.c(0xF1EEE6) : Theme.c(0x1B1A18), soft = night ? Theme.c(0xB4B0A6) : Theme.c(0x5C574D), accent = night ? Theme.c(0xFF6A52) : Theme.c(0xC22E1B)
        g.saveGState(); defer { g.restoreGState() }
        g.translateBy(x: 0, y: CGFloat(Picture.height)); g.scaleBy(x: 1, y: -1)
        g.setFillColor(paper); g.fill(CGRect(x: 0, y: 0, width: Picture.width, height: Picture.height))
        // With the dash's turn card on the left, everything moves right of it.
        let left: CGFloat = turnCard ? 164 : 60, right: CGFloat = turnCard ? 506 : 464, mid = (left + right) / 2
        func centre(_ s: String, _ size: CGFloat, _ y: CGFloat, _ c: CGColor, x: CGFloat, fit: CGFloat) { let t = Ink.text(s, size, c, fit: fit); Ink.put(t.0, CGPoint(x: x - t.1.width / 2, y: y), g) }
        switch self {
        case .figures(let title, let big, let unit, let rows):
            centre(title, 20, 50, soft, x: 262, fit: 200)
            let n = Ink.text(big, 92, ink), u = Ink.text(unit, 26, soft), x = 262 - (n.1.width + u.1.width + 8) / 2
            Ink.put(n.0, CGPoint(x: x, y: 142), g); Ink.put(u.0, CGPoint(x: x + n.1.width + 8, y: 142), g)
            let shown = rows.prefix(turnCard ? 2 : 3), step = (right - left) / CGFloat(max(1, shown.count))
            for (i, r) in shown.enumerated() { let c = left + step * (CGFloat(i) + 0.5); centre(r.value, 32, 222, ink, x: c, fit: step - 8); centre(r.title, 17, 248, soft, x: c, fit: step - 8) }
        case .list(let title, let rows, let chosen):
            centre(title, 20, 46, soft, x: 262, fit: 200)
            let from = min(max(0, chosen - 1), max(0, rows.count - 4))
            for (k, r) in rows.dropFirst(from).prefix(4).enumerated() {
                let y = 62 + CGFloat(k) * 54, on = from + k == chosen, a: CGFloat = turnCard && k > 0 ? 160 : [96, 62, 36, 24][k], b: CGFloat = [428, 462, 488, 500][k]
                if on { g.addPath(CGPath(roundedRect: CGRect(x: a, y: y, width: b - a, height: 48), cornerWidth: 11, cornerHeight: 11, transform: nil)); g.setFillColor(accent); g.fillPath() }
                let c = on ? Theme.c(night ? 0x14171C : 0xFFFFFF) : ink, v = Ink.text(r.value, 22, c)
                Ink.put(v.0, CGPoint(x: b - 14 - v.1.width, y: y + 32), g)
                Ink.put(Ink.text(r.title, 24, c, fit: b - a - v.1.width - 42).0, CGPoint(x: a + 14, y: y + 32), g)
            }
        case .photo(let i):
            let k = max(CGFloat(Picture.width) / CGFloat(i.width), CGFloat(Picture.height) / CGFloat(i.height)), w = CGFloat(i.width) * k, h = CGFloat(i.height) * k
            g.saveGState(); g.translateBy(x: 0, y: CGFloat(Picture.height)); g.scaleBy(x: 1, y: -1); g.interpolationQuality = .high
            g.draw(i, in: CGRect(x: (CGFloat(Picture.width) - w) / 2, y: (CGFloat(Picture.height) - h) / 2, width: w, height: h)); g.restoreGState()
        case .message(let title, let text):
            centre(title, 32, 120, ink, x: turnCard ? mid : 262, fit: turnCard ? right - left : 400)
            var y: CGFloat = 158, line = ""; let fit: CGFloat = turnCard ? right - left : 400
            for w in text.split(separator: " ") { let t = line.isEmpty ? String(w) : line + " " + w; if Ink.text(t, 22, soft).1.width > fit { centre(line, 22, y, soft, x: turnCard ? mid : 262, fit: fit); y += 30; line = String(w) } else { line = t } }
            centre(line, 22, y, soft, x: turnCard ? mid : 262, fit: fit)
        }
    }
}
