import SwiftUI
import UIKit

/// Дотик до смуги дня: торкнутися або водити пальцем, не відпускаючи.
/// Розпізнавачі — UIKit: жест SwiftUI всередині ScrollView прокрутка скасовує. Рух убік чи утримання
/// показують час, рух угору-вниз, як і раніше, гортає сторінку.
struct ScrubArea: UIViewRepresentable {
    enum Phase { case tap, move, end }
    /// місце пальця від 0 до 1 і що сталося
    let on: (CGFloat, Phase) -> Void

    final class Area: UIView {}

    func makeCoordinator() -> Coord { Coord() }

    func makeUIView(context: Context) -> Area {
        let v = Area(), c = context.coordinator
        v.backgroundColor = .clear
        c.on = on
        v.addGestureRecognizer(UITapGestureRecognizer(target: c, action: #selector(Coord.tap(_:))))
        let hold = UILongPressGestureRecognizer(target: c, action: #selector(Coord.drag(_:)))
        hold.minimumPressDuration = 0.2
        v.addGestureRecognizer(hold)
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coord.drag(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = c
        v.addGestureRecognizer(pan)
        return v
    }

    func updateUIView(_ v: Area, context: Context) { context.coordinator.on = on }

    final class Coord: NSObject, UIGestureRecognizerDelegate {
        var on: (CGFloat, Phase) -> Void = { _, _ in }

        private func part(_ g: UIGestureRecognizer) -> CGFloat {
            guard let v = g.view, v.bounds.width > 0 else { return 0 }
            return min(1, max(0, g.location(in: v).x / v.bounds.width))
        }

        @objc func tap(_ g: UITapGestureRecognizer) { on(part(g), .tap) }

        @objc func drag(_ g: UIGestureRecognizer) {
            switch g.state {
            case .began, .changed: on(part(g), .move)
            case .ended, .cancelled, .failed: on(part(g), .end)
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return true }
            let v = p.velocity(in: p.view)
            return abs(v.x) > abs(v.y)
        }

        /// прокрутка сторінки чекає, доки стане ясно, що палець іде не вбік
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy o: UIGestureRecognizer) -> Bool {
            g is UIPanGestureRecognizer && o is UIPanGestureRecognizer && o.view is UIScrollView
        }
    }
}

/// Пів години, на якій стоїть риска: 15:30 — від 15:30 до 16:00. Не найближчі, а саме ці:
/// тоді напис завжди збігається з кольором смуги під рискою. 0.05 — запас на долі пікселя.
func scrubHalf(_ part: CGFloat) -> Int {
    min(47, max(0, Int(part * 48 + 0.05))) * 30
}

/// Хвилина доби під пальцем, з кроком step
func scrubMinute(_ part: CGFloat, step: Int) -> Int {
    min(1440 - step, Int((part * 1440 / CGFloat(step)).rounded()) * step)
}
