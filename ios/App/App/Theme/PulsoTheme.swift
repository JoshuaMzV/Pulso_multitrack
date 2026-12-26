import SwiftUI
import UIKit

/// Tokens nativos PULSO: escenario oscuro inspirado en Figma y tema claro oliva para ensayos.
enum PulsoTheme {
    // Superficies
    static let bg = Color(UIColor.dynamic(dark: 0x0B1010, light: 0xF5F3EB))
    static let panel = Color(UIColor.dynamic(dark: 0x121B1A, light: 0xFCFAF3))
    static let panel2 = Color(UIColor.dynamic(dark: 0x101817, light: 0xEEECE2))
    static let cardBg = Color(UIColor.dynamic(dark: 0x121B1A, light: 0xFCFAF3))
    static let card = Color(UIColor.dynamic(dark: 0x121B1A, light: 0xFCFAF3))
    static let surface = Color(UIColor.dynamic(dark: 0x121B1A, light: 0xFCFAF3))
    static let raise = Color(UIColor.dynamic(dark: 0x1B2725, light: 0xEDF0DF))
    static let raiseHover = Color(UIColor.dynamic(dark: 0x263633, light: 0xDFE8B7))
    static let navBtnBg = Color(UIColor.dynamic(dark: 0x151F1E, light: 0xFCFAF3))
    static let blackBox = Color(UIColor.dynamic(dark: 0x090F0E, light: 0xEEECE2))
    /// Fondo hundido (carriles, cajas de tono, curva de EQ)
    static let well = Color(UIColor.dynamic(dark: 0x070B0A, darkAlpha: 0.72, light: 0xEEECE2, lightAlpha: 1))
    /// Fondo muy tenue de barras de progreso y medidores
    static let trackFaint = Color(UIColor.dynamic(dark: 0xFFFFFF, darkAlpha: 0.06, light: 0x24372E, lightAlpha: 0.08))

    // Líneas y bordes
    static let border = Color(UIColor.dynamic(dark: 0x263633, light: 0xC9CEB8))
    static let line = Color(UIColor.dynamic(dark: 0x1E2A28, light: 0xC9CEB8))
    static let line2 = Color(UIColor.dynamic(dark: 0x354542, light: 0x9EA988))

    // Texto
    static let textLight = Color(UIColor.dynamic(dark: 0xF4F4F4, light: 0x24372E))
    static let ink = Color(UIColor.dynamic(dark: 0xEDE7DD, light: 0x24372E))
    static let ink2 = Color(UIColor.dynamic(dark: 0xC4BDB3, light: 0x4A5D52))
    static let textDim = Color(UIColor.dynamic(dark: 0x91A29E, light: 0x4A5D52))
    static let mut = Color(UIColor.dynamic(dark: 0xA8B6B2, light: 0x4A5D52))
    static let dim = Color(UIColor.dynamic(dark: 0x647773, light: 0x526759))
    /// Texto sobre el color de acento (ámbar en oscuro, verde oliva en claro)
    static let onAmber = Color(UIColor.dynamic(dark: 0x0B1010, light: 0xFFFFFF))
    /// Ondas de audio de los carriles
    static let waveform = Color(UIColor.dynamic(dark: 0x80A49A, light: 0x6B7F70))

    // Acentos: verde menta en escenario y oliva en el tema claro.
    static let amber = Color(UIColor.dynamic(dark: 0x78E6C0, light: 0x4B6227))
    static let amberDark = Color(UIColor.dynamic(dark: 0x55CDA6, light: 0x384C1C))
    static let amberDim = Color(UIColor.dynamic(dark: 0x78E6C0, darkAlpha: 0.15, light: 0x688530, lightAlpha: 0.14))
    static let amberGlow = Color(UIColor.dynamic(dark: 0x78E6C0, darkAlpha: 0.28, light: 0x688530, lightAlpha: 0.22))

    static let teal = Color(UIColor.dynamic(dark: 0x78E6C0, light: 0x476023))
    static let tealDim = Color(UIColor.dynamic(dark: 0x42CBAA, darkAlpha: 0.15, light: 0x476023, lightAlpha: 0.13))
    static let red = Color(UIColor.dynamic(dark: 0xE4604E, light: 0xC23B4A))
    static let green = Color(UIColor.dynamic(dark: 0x54C99B, light: 0x35604B))
    static let blue = Color(UIColor.dynamic(dark: 0x3B82F6, light: 0x315F9A))
    static let purple = Color(UIColor.dynamic(dark: 0xA855F7, light: 0x76519B))

    // Radios
    static let radLg: CGFloat = 16
    static let radMd: CGFloat = 10
    static let radSm: CGFloat = 6
}

extension UIColor {
    /// Color que cambia con el tema, con opacidad distinta en cada uno
    static func dynamic(dark: UInt, darkAlpha: CGFloat, light: UInt, lightAlpha: CGFloat) -> UIColor {
        return UIColor { traitCollection in
            let isLight = traitCollection.userInterfaceStyle == .light
            let hex = isLight ? light : dark
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                           green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                           blue: CGFloat(hex & 0xFF) / 255.0,
                           alpha: isLight ? lightAlpha : darkAlpha)
        }
    }

    static func dynamic(dark: UInt, light: UInt, alpha: CGFloat = 1.0) -> UIColor {
        return UIColor { traitCollection in
            let hex = traitCollection.userInterfaceStyle == .light ? light : dark
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return UIColor(red: r, green: g, blue: b, alpha: alpha)
        }
    }
}

extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    init(hexString: String) {
        let clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if clean.count == 6 {
            var val: UInt64 = 0
            Scanner(string: clean).scanHexInt64(&val)
            self.init(hex: UInt(val))
        } else {
            self = PulsoTheme.textDim
        }
    }
}
