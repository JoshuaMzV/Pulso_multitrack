import SwiftUI

/// Panel común de EQ paramétrico (stems: 4 bandas; master: 6). Mismo DSP y formato que la web.
/// Los cambios se oyen al instante (con suavizado) y se guardan en la canción; el master, en el dispositivo.
struct EQPanelView: View {
    @ObservedObject var vm: ShowViewModel
    let stemId: String

    private var isMaster: Bool { stemId == "master" }
    private var settings: EQSettings { vm.eqSettings(for: stemId) }
    private var title: String {
        if isMaster { return "MASTER" }
        return vm.stems.first(where: { $0.id == stemId })?.label.uppercased() ?? stemId.uppercased()
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.7)
                .ignoresSafeArea()
                .onTapGesture { vm.eqEditingStemId = nil }

            VStack(alignment: .leading, spacing: 12) {
                header
                EQResponseCurve(settings: settings)
                    .frame(height: 110)
                    .background(PulsoTheme.well)
                    .cornerRadius(6)
                    .opacity(settings.bypass ? 0.4 : 1)

                HStack(alignment: .top, spacing: 10) {
                    // Por índice (evita enumerated(), que falla en el runtime de iOS 16)
                    ForEach(settings.bands.indices, id: \.self) { index in
                        bandColumn(index: index, band: settings.bands[index])
                    }
                    Divider().frame(height: 210).background(PulsoTheme.line2)
                    outputColumn
                }

                Text(isMaster
                     ? "El EQ del master afecta a todo lo que suena y se guarda en este dispositivo."
                     : "Se guarda con la canción (botón Guardar). Antes del fader; con transposición, antes del cambio de tono.")
                    .font(.system(size: 10))
                    .foregroundColor(PulsoTheme.textDim)
            }
            .padding(18)
            .frame(width: isMaster ? 640 : 520)
            .background(PulsoTheme.cardBg)
            .overlay(RoundedRectangle(cornerRadius: PulsoTheme.radMd).stroke(PulsoTheme.border, lineWidth: 1))
            .cornerRadius(PulsoTheme.radMd)
            .shadow(color: Color.black.opacity(0.7), radius: 24, x: 0, y: 12)
        }
    }

    // MARK: Cabecera

    private var header: some View {
        HStack(spacing: 10) {
            Text("EQ · \(title)")
                .font(.system(size: 14, weight: .black, design: .monospaced))
                .foregroundColor(PulsoTheme.textLight)
            Spacer()
            Button(action: { update { $0.bypass.toggle() } }) {
                Text(settings.bypass ? "BYPASS" : "ACTIVO")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundColor(settings.bypass ? PulsoTheme.textDim : PulsoTheme.onAmber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(settings.bypass ? PulsoTheme.raise : PulsoTheme.amber)
                    .cornerRadius(4)
            }
            Button(action: { vm.resetEQ(for: stemId) }) {
                Text("RESTABLECER")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundColor(PulsoTheme.textLight)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(PulsoTheme.raise)
                    .cornerRadius(4)
            }
            Button(action: { vm.eqEditingStemId = nil }) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(PulsoTheme.mut)
                    .frame(width: 26, height: 26)
                    .background(PulsoTheme.raise)
                    .cornerRadius(13)
            }
        }
    }

    // MARK: Bandas

    private func bandName(_ index: Int, _ band: EQBand) -> String {
        if isMaster { return band.shape == 0 ? "GRAVES" : (band.shape == 2 ? "AGUDOS" : "BANDA \(index + 1)") }
        return ["GRAVES", "MED. BAJOS", "MED. ALTOS", "AGUDOS"][min(index, 3)]
    }

    private func bandColumn(index: Int, band: EQBand) -> some View {
        VStack(spacing: 6) {
            Text(bandName(index, band))
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .foregroundColor(PulsoTheme.textLight)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(String(format: "%+.1f dB", band.gainDb))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(band.gainDb == 0 ? PulsoTheme.textDim : PulsoTheme.amber)

            VerticalValueSlider(value: Binding(
                get: { band.gainDb },
                set: { newValue in update { $0.bands[index].gainDb = (newValue * 2).rounded() / 2 } }
            ), range: -12...12)
            .frame(width: 34, height: 120)
            // Doble toque: volver a 0 dB
            .onTapGesture(count: 2) { update { $0.bands[index].gainDb = 0 } }

            Text(Self.formatHz(band.frequency))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(PulsoTheme.ink2)
            Slider(value: Binding(
                get: { log10(band.frequency) },
                set: { newValue in update { $0.bands[index].frequency = pow(10, newValue) } }
            ), in: log10(20)...log10(20000))
            .tint(PulsoTheme.amber)

            if band.shape == 1 {
                Text(String(format: "Q %.1f", band.q))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(PulsoTheme.ink2)
                Slider(value: Binding(
                    get: { band.q },
                    set: { newValue in update { $0.bands[index].q = (newValue * 10).rounded() / 10 } }
                ), in: 0.3...6)
                .tint(PulsoTheme.amber)
            } else {
                Text(band.shape == 0 ? "SHELF GRAVES" : "SHELF AGUDOS")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(PulsoTheme.textDim)
                    .frame(height: 40)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var outputColumn: some View {
        VStack(spacing: 6) {
            Text("SALIDA")
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .foregroundColor(PulsoTheme.textLight)
            Text(String(format: "%+.1f dB", settings.outputDb))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(settings.outputDb == 0 ? PulsoTheme.textDim : PulsoTheme.amber)
            VerticalValueSlider(value: Binding(
                get: { settings.outputDb },
                set: { newValue in update { $0.outputDb = (newValue * 2).rounded() / 2 } }
            ), range: -12...12)
            .frame(width: 34, height: 120)
            .onTapGesture(count: 2) { update { $0.outputDb = 0 } }
        }
        .frame(width: 64)
    }

    private func update(_ change: (inout EQSettings) -> Void) {
        var copy = settings
        change(&copy)
        vm.setEQ(copy, for: stemId)
    }

    static func formatHz(_ hz: Double) -> String {
        hz >= 1000 ? String(format: "%.1f kHz", hz / 1000) : String(format: "%.0f Hz", hz)
    }
}

/// Deslizador vertical simple (arriba = más)
struct VerticalValueSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let span = range.upperBound - range.lowerBound
            let ratio = (value - range.lowerBound) / span
            let zeroRatio = (0 - range.lowerBound) / span
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(PulsoTheme.raise)
                    .frame(width: 6)
                    .frame(maxHeight: .infinity)
                // Marca de 0 dB
                Rectangle()
                    .fill(PulsoTheme.line2)
                    .frame(width: 18, height: 1)
                    .offset(y: -height * zeroRatio)
                RoundedRectangle(cornerRadius: 3)
                    .fill(PulsoTheme.amber)
                    .frame(width: 26, height: 10)
                    .offset(y: -(height - 10) * ratio)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let r = 1 - min(1, max(0, g.location.y / max(1, height)))
                        value = range.lowerBound + r * span
                    }
            )
        }
    }
}

/// Curva de respuesta calculada con las mismas fórmulas que dsp/parametric_eq.hpp
struct EQResponseCurve: View {
    let settings: EQSettings
    private let sampleRate = 44_100.0

    var body: some View {
        Canvas { context, size in
            let midY = size.height / 2
            let dbRange = 15.0
            // Rejilla: 0 dB y décadas de frecuencia
            var grid = Path()
            grid.move(to: CGPoint(x: 0, y: midY))
            grid.addLine(to: CGPoint(x: size.width, y: midY))
            for hz in [100.0, 1000.0, 10000.0] {
                let x = xFor(hz, width: size.width)
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            context.stroke(grid, with: .color(PulsoTheme.line2), lineWidth: 0.5)

            let coeffs = settings.bands.map { coefficients(for: $0) }
            var curve = Path()
            let steps = 160
            for step in 0...steps {
                let x = size.width * CGFloat(step) / CGFloat(steps)
                let hz = pow(10, log10(20.0) + Double(step) / Double(steps) * (log10(20000.0) - log10(20.0)))
                var db = settings.outputDb
                for c in coeffs { db += magnitudeDb(c, hz: hz) }
                let y = midY - CGFloat(max(-dbRange, min(dbRange, db)) / dbRange) * (size.height / 2 - 4)
                if step == 0 { curve.move(to: CGPoint(x: x, y: y)) } else { curve.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(curve, with: .color(PulsoTheme.amber), lineWidth: 2)
        }
    }

    private func xFor(_ hz: Double, width: CGFloat) -> CGFloat {
        width * CGFloat((log10(hz) - log10(20.0)) / (log10(20000.0) - log10(20.0)))
    }

    /// (b0, b1, b2, a1, a2) normalizados, igual que ParametricEq::setBand
    private func coefficients(for band: EQBand) -> [Double] {
        guard band.gainDb != 0 else { return [1, 0, 0, 0, 0] }
        let a = pow(10.0, max(-12, min(12, band.gainDb)) / 40)
        let w = 2 * Double.pi * max(20, min(sampleRate * 0.49, band.frequency)) / sampleRate
        let c = cos(w)
        if band.shape == 1 {
            let alpha = sin(w) / (2 * max(0.1, min(12, band.q)))
            let d = 1 + alpha / a
            return [(1 + alpha * a) / d, -2 * c / d, (1 - alpha * a) / d, -2 * c / d, (1 - alpha / a) / d]
        }
        let sign: Double = band.shape == 0 ? 1 : -1
        let p = a + 1, m = a - 1
        let t = sqrt(2 * a) * sin(w)
        let d = p + sign * m * c + t
        return [a * (p - sign * m * c + t) / d,
                2 * sign * a * (m - sign * p * c) / d,
                a * (p - sign * m * c - t) / d,
                -2 * sign * (m + sign * p * c) / d,
                (p + sign * m * c - t) / d]
    }

    private func magnitudeDb(_ c: [Double], hz: Double) -> Double {
        let w = 2 * Double.pi * hz / sampleRate
        let cos1 = cos(w), sin1 = sin(w), cos2 = cos(2 * w), sin2 = sin(2 * w)
        let numRe = c[0] + c[1] * cos1 + c[2] * cos2
        let numIm = -(c[1] * sin1 + c[2] * sin2)
        let denRe = 1 + c[3] * cos1 + c[4] * cos2
        let denIm = -(c[3] * sin1 + c[4] * sin2)
        let mag = sqrt((numRe * numRe + numIm * numIm) / max(1e-12, denRe * denRe + denIm * denIm))
        return 20 * log10(max(1e-6, mag))
    }
}
