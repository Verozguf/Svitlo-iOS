import SwiftUI

// Мінімальний розбір SVG-шляхів (M L H V C S Q T A Z, великі й малі літери),
// щоб малювати ті самі іконки й лампочку, що й на сайті.
enum SVGPath {
    private static var cache: [String: Path] = [:]

    static func path(_ d: String) -> Path {
        if let p = cache[d] { return p }
        let p = parse(d)
        cache[d] = p
        return p
    }

    private enum Tok { case cmd(Character), num(CGFloat) }

    private static func tokens(_ s: String) -> [Tok] {
        var out: [Tok] = []
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if "MmLlHhVvCcSsQqTtAaZz".contains(c) {
                out.append(.cmd(c)); i += 1; continue
            }
            if c == "-" || c == "+" || c == "." || c.isNumber {
                var j = i
                var str = ""
                if chars[j] == "-" || chars[j] == "+" { str.append(chars[j]); j += 1 }
                var dot = false
                while j < chars.count {
                    let x = chars[j]
                    if x.isNumber { str.append(x); j += 1 }
                    else if x == "." && !dot { dot = true; str.append(x); j += 1 }
                    else if (x == "e" || x == "E") && j + 1 < chars.count {
                        str.append(x); j += 1
                        if chars[j] == "-" || chars[j] == "+" { str.append(chars[j]); j += 1 }
                    } else { break }
                }
                out.append(.num(CGFloat(Double(str) ?? 0)))
                i = j
                continue
            }
            i += 1
        }
        return out
    }

    private static func parse(_ d: String) -> Path {
        let t = tokens(d)
        var p = Path()
        var i = 0
        var cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero
        var lastCtrl: CGPoint? = nil
        var lastCmd: Character = "M"

        func num() -> CGFloat? {
            guard i < t.count, case .num(let v) = t[i] else { return nil }
            i += 1
            return v
        }
        func flag() -> Bool? {
            // флаги дуги можуть стояти впритул: «0 01 5» — беремо по одному
            guard let v = num() else { return nil }
            return v != 0
        }

        while i < t.count {
            if case .cmd(let c) = t[i] { cmd = c; i += 1 }
            let rel = cmd.isLowercase
            let base = rel ? cur : .zero
            switch cmd.uppercased().first! {
            case "M":
                guard let x = num(), let y = num() else { i += 1; continue }
                cur = CGPoint(x: base.x + x, y: base.y + y); start = cur
                p.move(to: cur)
                cmd = rel ? "l" : "L"
                lastCtrl = nil
            case "L":
                guard let x = num(), let y = num() else { i += 1; continue }
                cur = CGPoint(x: base.x + x, y: base.y + y); p.addLine(to: cur); lastCtrl = nil
            case "H":
                guard let x = num() else { i += 1; continue }
                cur = CGPoint(x: (rel ? cur.x : 0) + x, y: cur.y); p.addLine(to: cur); lastCtrl = nil
            case "V":
                guard let y = num() else { i += 1; continue }
                cur = CGPoint(x: cur.x, y: (rel ? cur.y : 0) + y); p.addLine(to: cur); lastCtrl = nil
            case "C":
                guard let x1 = num(), let y1 = num(), let x2 = num(), let y2 = num(), let x = num(), let y = num() else { i += 1; continue }
                let c1 = CGPoint(x: base.x + x1, y: base.y + y1)
                let c2 = CGPoint(x: base.x + x2, y: base.y + y2)
                cur = CGPoint(x: base.x + x, y: base.y + y)
                p.addCurve(to: cur, control1: c1, control2: c2); lastCtrl = c2
            case "S":
                guard let x2 = num(), let y2 = num(), let x = num(), let y = num() else { i += 1; continue }
                var c1 = cur
                if let lc = lastCtrl, "CcSs".contains(lastCmd) { c1 = CGPoint(x: 2 * cur.x - lc.x, y: 2 * cur.y - lc.y) }
                let c2 = CGPoint(x: base.x + x2, y: base.y + y2)
                cur = CGPoint(x: base.x + x, y: base.y + y)
                p.addCurve(to: cur, control1: c1, control2: c2); lastCtrl = c2
            case "Q":
                guard let x1 = num(), let y1 = num(), let x = num(), let y = num() else { i += 1; continue }
                let c = CGPoint(x: base.x + x1, y: base.y + y1)
                cur = CGPoint(x: base.x + x, y: base.y + y)
                p.addQuadCurve(to: cur, control: c); lastCtrl = c
            case "T":
                guard let x = num(), let y = num() else { i += 1; continue }
                var c = cur
                if let lc = lastCtrl, "QqTt".contains(lastCmd) { c = CGPoint(x: 2 * cur.x - lc.x, y: 2 * cur.y - lc.y) }
                cur = CGPoint(x: base.x + x, y: base.y + y)
                p.addQuadCurve(to: cur, control: c); lastCtrl = c
            case "A":
                guard let rx = num(), let ry = num(), let rot = num(), let large = flag(), let sweep = flag(),
                      let x = num(), let y = num() else { i += 1; continue }
                let end = CGPoint(x: base.x + x, y: base.y + y)
                arc(&p, from: cur, to: end, rx: rx, ry: ry, rot: rot, large: large, sweep: sweep)
                cur = end; lastCtrl = nil
            case "Z":
                p.closeSubpath(); cur = start; lastCtrl = nil
            default:
                i += 1
            }
            lastCmd = cmd
        }
        return p
    }

    // Дуга SVG → кубічні криві (перетворення з кінцевих точок у центр).
    private static func arc(_ p: inout Path, from p0: CGPoint, to p1: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat,
                            rot: CGFloat, large: Bool, sweep: Bool) {
        if p0 == p1 { return }
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 { p.addLine(to: p1); return }
        let phi = rot * .pi / 180
        let cosP = cos(phi), sinP = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosP * dx + sinP * dy
        let y1 = -sinP * dx + cosP * dy
        let lam = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lam > 1 { let s = sqrt(lam); rx *= s; ry *= s }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var co = sqrt(max(0, num / den))
        if large == sweep { co = -co }
        let cx1 = co * rx * y1 / ry
        let cy1 = -co * ry * x1 / rx
        let cx = cosP * cx1 - sinP * cy1 + (p0.x + p1.x) / 2
        let cy = sinP * cx1 + cosP * cy1 + (p0.y + p1.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let th1 = ang(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var dth = ang((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && dth > 0 { dth -= 2 * .pi }
        if sweep && dth < 0 { dth += 2 * .pi }
        let segs = Int(ceil(abs(dth) / (.pi / 2)))
        let delta = dth / CGFloat(segs)
        let k = 4 / 3 * tan(delta / 4)
        var th = th1
        for _ in 0..<segs {
            let c1 = cos(th), s1 = sin(th)
            let c2 = cos(th + delta), s2 = sin(th + delta)
            let e1 = CGPoint(x: c1 - k * s1, y: s1 + k * c1)
            let e2 = CGPoint(x: c2 + k * s2, y: s2 - k * c2)
            let e3 = CGPoint(x: c2, y: s2)
            func map(_ q: CGPoint) -> CGPoint {
                CGPoint(x: cx + rx * q.x * cosP - ry * q.y * sinP, y: cy + rx * q.x * sinP + ry * q.y * cosP)
            }
            p.addCurve(to: map(e3), control1: map(e1), control2: map(e2))
            th += delta
        }
    }
}

/// Іконка з сайту: SVG-шлях у рамці viewBox (за замовчуванням 0 0 24 24), обведення кольором тексту.
struct SVGIcon: View {
    let d: String
    var box: CGRect = CGRect(x: 0, y: 0, width: 24, height: 24)
    var width: CGFloat = 2
    var fill = false

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / box.width, g.size.height / box.height)
            let t = CGAffineTransform(translationX: -box.minX, y: -box.minY)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
            let p = SVGPath.path(d).applying(t)
            if fill {
                p.fill()
            } else {
                p.stroke(style: StrokeStyle(lineWidth: width * s, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

enum Icons {
    static let search = "M11 4.5a6.5 6.5 0 1 0 0.001 0zM20 20l-4.2-4.2"
    static let bulb = "M9 18h6M10 21h4M12 3a6 6 0 0 0-4 10.5c1 1 1.5 2 1.5 3h5c0-1 .5-2 1.5-3A6 6 0 0 0 12 3z"
    static let home = "M3 11l9-7 9 7M5 10v10h14V10M10 20v-5h4v5"
    static let plug = "M9 3v5M15 3v5M6 8h12v3a6 6 0 0 1-12 0zM12 17v4"
    static let gear = "M4 6h9M17 6h3M15 4v4M4 12h3M11 12h9M9 10v4M4 18h11M19 18h1M17 16v4"
    static let bell = "M6 16V11a6 6 0 1 1 12 0v5l2 2H4zM10 21h4"
    static let list = "M4 6h16M4 12h16M4 18h10"
    static let share = "M12 15V3M7 8l5-5 5 5M5 12v7a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-7"
    static let refresh = "M20 12a8 8 0 1 1-2.34-5.66M20 4v5h-5"
    static let moon = "M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"
    static let zapOff = "M13 2 4 14h7l-1 8 9-12h-7zM3 3l18 18"
    static let bulbOn = "M9 18h6M10 21h4M12 3a6 6 0 0 0-3.5 10.9c.6.5 1 1.2 1 2.1h5c0-.9.4-1.6 1-2.1A6 6 0 0 0 12 3z"
    static let findSearch = "M11 4a7 7 0 1 0 0.001 0zM20 20l-4-4"
}
