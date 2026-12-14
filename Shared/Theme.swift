import SwiftUI
import UIKit
import CoreText

// Кольори й шрифти — ті самі, що в public/index.html (:root).
extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255)
    }

    /// light-dark(світла, темна) як у CSS
    static func ld(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { t in
            let h = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((h >> 16) & 0xff) / 255,
                           green: CGFloat((h >> 8) & 0xff) / 255,
                           blue: CGFloat(h & 0xff) / 255, alpha: 1)
        })
    }
}

enum Theme {
    static let bg = Color.ld(0xffffff, 0x0c0e13)
    static let ink = Color.ld(0x101217, 0xf1f2f5)
    static let mute = Color.ld(0x5f6672, 0x9aa2b0)
    static let line = Color.ld(0xe8eaee, 0x22262f)
    static let card = Color.ld(0xf3f4f6, 0x161921)
    static let card2 = Color.ld(0xffffff, 0x1c2029)

    static let y = Color(hex: 0xffd400)         // світло є
    static let b = Color(hex: 0x0057b7)         // відключення
    static let bInk = Color.ld(0x0057b7, 0x86b6ff)
    static let red = Color(hex: 0xe0312b)
    static let danger = Color.ld(0xb91c17, 0xff8a83)

    // тло й текст верхньої картки для трьох станів
    static let on = Color.ld(0xffd400, 0x2e2600), onInk = Color.ld(0x111111, 0xffe14d)
    static let off = Color.ld(0x0057b7, 0x0b2552), offInk = Color.ld(0xffffff, 0xd7e5ff)
    static let unk = Color.ld(0xe3e6ec, 0x1b1f28), unkInk = Color.ld(0x101217, 0xf1f2f5)

    /// v: 0 — світло є, 1 — немає, -1 — графіка немає
    static func heroBG(_ v: Int) -> Color { v == 0 ? on : v == 1 ? off : unk }
    static func heroInk(_ v: Int) -> Color { v == 0 ? onInk : v == 1 ? offInk : unkInk }
}

enum AppFont {
    enum W { case medium, bold, extraBold
        var suffix: String { self == .medium ? "Medium" : self == .bold ? "Bold" : "ExtraBold" }
    }
    /// Заголовки й цифри
    /// Розмір росте разом із системним «Розміром тексту» (Dynamic Type)
    static func unbounded(_ size: CGFloat, _ w: W = .extraBold) -> Font { .custom("Unbounded-" + w.suffix, size: size, relativeTo: size >= 24 ? .title : .headline) }
    /// Основний текст
    static func manrope(_ size: CGFloat, _ w: W = .bold) -> Font { .custom("Manrope-" + w.suffix, size: size, relativeTo: size >= 17 ? .body : .subheadline) }

    /// Шрифти лежать у програмі (Fonts/*.ttf); реєструємо їх при запуску.
    static func register() {
        let urls = (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
            + (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [])
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
