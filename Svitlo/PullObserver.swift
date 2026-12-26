import SwiftUI
import UIKit

/// Стежить за справжнім UIScrollView сторінки: наскільки її потягнули вниз понад верх і коли палець відпустили.
/// Надійніше за PreferenceKey, який під час «пружинення» на деяких iOS не оновлюється.
struct PullObserver: UIViewRepresentable {
    let onPull: (CGFloat) -> Void
    let onRelease: (CGFloat) -> Void
    /// свайп убік по сторінці: +1 — вліво (наступний графік), -1 — вправо
    var onSwipe: (Int) -> Void = { _ in }
    /// сторінку прокручено далі за верхній блок (або назад)
    var onHeroHidden: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coord { Coord() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero)
        v.isUserInteractionEnabled = false
        let c = context.coordinator
        for t in [0.0, 0.3, 1.0] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { c.attach(from: v) } }
        return v
    }

    func updateUIView(_ v: UIView, context: Context) {
        context.coordinator.onPull = onPull
        context.coordinator.onRelease = onRelease
        context.coordinator.onSwipe = onSwipe
        context.coordinator.onHeroHidden = onHeroHidden
        if context.coordinator.sv == nil { DispatchQueue.main.async { context.coordinator.attach(from: v) } }
    }

    final class Coord: NSObject, UIGestureRecognizerDelegate {
        weak var sv: UIScrollView?
        var onPull: (CGFloat) -> Void = { _ in }
        var onRelease: (CGFloat) -> Void = { _ in }
        var onSwipe: (Int) -> Void = { _ in }
        var onHeroHidden: (Bool) -> Void = { _ in }
        private var hidden: Bool? = nil
        private var obs: NSKeyValueObservation?

        func attach(from v: UIView) {
            guard sv == nil else { return }
            var p = v.superview
            while let x = p, !(x is UIScrollView) { p = x.superview }
            guard let s = p as? UIScrollView else { return }
            sv = s
            s.alwaysBounceVertical = true
            obs = s.observe(\.contentOffset, options: [.new]) { [weak self] s, _ in
                guard let self else { return }
                let pull = max(0, -(s.contentOffset.y + s.adjustedContentInset.top))
                self.onPull(pull)
                let h = s.contentOffset.y > 700
                if h != self.hidden { self.hidden = h; self.onHeroHidden(h) }
            }
            s.panGestureRecognizer.addTarget(self, action: #selector(pan(_:)))
            // Свайпи — справжні UIKit-розпізнавачі на самій сторінці: жест SwiftUI всередині
            // ScrollView прокрутка скасовує, і він не спрацьовує.
            for d in [UISwipeGestureRecognizer.Direction.left, .right] {
                let g = UISwipeGestureRecognizer(target: self, action: #selector(swipe(_:)))
                g.direction = d
                g.cancelsTouchesInView = false
                g.delegate = self
                s.addGestureRecognizer(g)
            }
        }

        @objc private func swipe(_ g: UISwipeGestureRecognizer) {
            onSwipe(g.direction == .left ? 1 : -1)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        /// не реагувати, коли гортають вбудовану горизонтальну стрічку (пігулки графіків) або водять по смузі дня
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive t: UITouch) -> Bool {
            var v = t.view
            while let x = v, x !== sv {
                if x is ScrubArea.Area { return false }
                if let inner = x as? UIScrollView, inner.contentSize.width > inner.bounds.width + 1 { return false }
                v = x.superview
            }
            return true
        }

        @objc private func pan(_ g: UIPanGestureRecognizer) {
            guard let s = sv, g.state == .ended || g.state == .cancelled else { return }
            onRelease(max(0, -(s.contentOffset.y + s.adjustedContentInset.top)))
        }

        deinit { obs?.invalidate() }
    }
}
