import UIKit

// Картинка з графіком для Telegram / Viber (1080×1350) — як shareImage() на сайті.
enum ShareImage {
    static func U(_ s: CGFloat) -> UIFont { UIFont(name: "Unbounded-ExtraBold", size: s) ?? .systemFont(ofSize: s, weight: .heavy) }
    static func M(_ s: CGFloat, _ w: String = "Bold") -> UIFont { UIFont(name: "Manrope-" + w, size: s) ?? .systemFont(ofSize: s, weight: .bold) }

    @MainActor
    static func make(_ store: Store, tomorrow: Bool = false) -> UIImage? {
        let p = store.cur, map = store.dayMap(p.q), t = Date()
        let W: CGFloat = 1080, H: CGFloat = 1350
        let Y = UIColor(red: 1, green: 0.831, blue: 0, alpha: 1)
        let B = UIColor(red: 0, green: 0.341, blue: 0.718, alpha: 1)
        let INK = UIColor(red: 0.063, green: 0.071, blue: 0.09, alpha: 1)
        let MUTE = UIColor(red: 0.373, green: 0.4, blue: 0.447, alpha: 1)
        let pn = store.pname(p)
        let checked = store.S.data?.notAnnounced(t)   // замикання нижче не бачить store
        let status = "Зараз: " + store.statusLine(p.q).txt.replacingOccurrences(of: " · ", with: ", ")

        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let r = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: fmt)
        return r.image { ctx in
            let g = ctx.cgContext
            // текст: y — базова лінія, як у canvas.fillText
            func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ f: UIFont, _ c: UIColor, align: NSTextAlignment = .left) {
                let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: c]
                let sz = (s as NSString).size(withAttributes: a)
                var px = x
                if align == .right { px = x - sz.width } else if align == .center { px = x - sz.width / 2 }
                (s as NSString).draw(at: CGPoint(x: px, y: y - f.ascender), withAttributes: a)
            }
            func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ c: UIColor) {
                c.setFill(); UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r).fill()
            }
            UIColor.white.setFill(); g.fill(CGRect(x: 0, y: 0, width: W, height: H))
            Y.setFill(); g.fill(CGRect(x: 0, y: 0, width: W, height: 250))
            text("💡 Світло · графік відключень", 64, 84, M(30, "ExtraBold"), INK)
            var title = pn
            let tf = U(64)
            while (title as NSString).size(withAttributes: [.font: tf]).width > W - 128 && title.count > 3 { title = String(title.dropLast(2)) + "…" }
            text(title, 64, 170, tf, INK)
            text("Черга \(p.q) · Хмельницька область", 64, 222, M(34), INK)
            var y: CGFloat = 320

            func day(_ i: Int, _ big: Bool) {
                let d = K.addDays(t, i), m = map[K.key(d)]
                text((i > 0 ? "Завтра" : "Сьогодні") + ", " + K.dm(d), 64, y, U(big ? 40 : 34), INK)
                y += big ? 40 : 30
                guard let m else {
                    let said = i == 0 ? checked : nil
                    text(said.map { "Відключень не оголошено, перевірено о " + K.tm($0) } ?? "Графік ще не опубліковано", 64, y + 34, M(32, "Bold"), MUTE); y += 90; return }
                let bh: CGFloat = big ? 56 : 44, bx: CGFloat = 64, bw = W - 128
                y += 18
                g.saveGState()
                UIBezierPath(roundedRect: CGRect(x: bx, y: y, width: bw, height: bh), cornerRadius: bh / 2).addClip()
                Y.setFill(); g.fill(CGRect(x: bx, y: y, width: bw, height: bh))
                B.setFill()
                for o in m.off { g.fill(CGRect(x: bx + bw * CGFloat(o[0]) / 1440, y: y, width: bw * CGFloat(o[1] - o[0]) / 1440, height: bh)) }
                g.restoreGState()
                if i == 0 { rr(bx + bw * CGFloat(K.minute(t)) / 1440 - 3, y - 10, 6, bh + 20, 3, INK) }
                for h in [0, 6, 12, 18, 24] {
                    text(pad(h), bx + bw * CGFloat(h) / 24, y + bh + 34, M(24), MUTE, align: h == 0 ? .left : h == 24 ? .right : .center)
                }
                y += bh + 60
                let off = Sched.merged(m.off)
                let tot = off.reduce(0) { $0 + $1[1] - $1[0] }
                if off.isEmpty { text("Відключень немає ✅", 64, y + 40, M(40, "ExtraBold"), INK); y += 90; return }
                let per = big ? min(off.count, 5) : min(off.count, 3)
                for k in 0..<per {
                    let o = off[k]
                    rr(64, y + 6, 14, big ? 44 : 36, 7, B)
                    text(fm(o[0]) + "–" + fm(o[1]), 96, y + (big ? 44 : 36), M(big ? 44 : 36, "ExtraBold"), INK)
                    text(durM(o[1] - o[0]), W - 64, y + (big ? 42 : 34), M(big ? 30 : 26), MUTE, align: .right)
                    y += big ? 66 : 54
                }
                if off.count > per { text("і ще \(off.count - per)", 96, y + 20, M(26, "Medium"), MUTE); y += 40 }
                text("Разом без світла: " + durM(tot), 64, y + 30, M(30, "ExtraBold"), INK)
                y += 120
            }
            // відкрито «Завтра» — на картинці лише завтра
            if tomorrow { day(1, true) } else {
                day(0, true)
                if y < H - 330 { day(1, false) }
            }
            UIColor(red: 0.953, green: 0.957, blue: 0.965, alpha: 1).setFill()
            g.fill(CGRect(x: 0, y: H - 110, width: W, height: 110))
            text(status, 64, H - 62, M(26, "Medium"), MUTE)
            text(URL(string: SITE)?.host ?? "", W - 64, H - 62, M(26, "Medium"), MUTE, align: .right)
        }
    }
}
