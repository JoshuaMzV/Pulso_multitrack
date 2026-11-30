import SwiftUI

/// Reusable modal for musical key transposition from PULSO Web
struct TransposeDialogView: View {
    @ObservedObject var vm: ShowViewModel
    @Binding var isPresented: Bool

    let notes = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "Bb", "B"]

    var body: some View {
        ZStack {
            Color.black.opacity(0.75)
                .ignoresSafeArea()
                .onTapGesture {
                    isPresented = false
                }

            VStack(spacing: 16) {
                HStack {
                    Text("TRANSPONER CANCIÓN")
                        .font(.system(size: 15, weight: .black, design: .monospaced))
                        .foregroundColor(PulsoTheme.textLight)

                    Spacer()

                    Button(action: { isPresented = false }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(PulsoTheme.mut)
                            .frame(width: 24, height: 24)
                            .background(PulsoTheme.raise)
                            .cornerRadius(12)
                    }
                }

                // Resumen: original → sonando (semitonos)
                HStack(spacing: 6) {
                    Text("ORIGINAL \(vm.originalRootKey)")
                        .foregroundColor(PulsoTheme.textDim)
                    if vm.isTransposed {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(PulsoTheme.textDim)
                        Text("SONANDO \(vm.soundingRootKey) (\(vm.transposeSemitones > 0 ? "+" : "")\(vm.transposeSemitones))")
                            .foregroundColor(PulsoTheme.amber)
                    }
                    Spacer()
                }
                .font(.system(size: 11, weight: .bold, design: .monospaced))

                // Límite acordado: ±1–4 limpio; ±5–6 solo para ensayo
                if abs(vm.transposeSemitones) >= 5 {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text("CALIDAD REDUCIDA: ±5–6 semitonos cambia notablemente el timbre. Recomendado para ensayo.")
                            .font(.system(size: 9, weight: .bold))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(PulsoTheme.amber)
                    .padding(8)
                    .background(PulsoTheme.amber.opacity(0.12))
                    .cornerRadius(4)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(notes, id: \.self) { note in
                        let isSel = vm.soundingRootKey == note
                        let isOriginal = vm.originalRootKey == note
                        let offset = MusicalKey.offset(from: vm.currentSong.key, to: note)
                        Button(action: {
                            vm.selectTransposeKey(note)
                            isPresented = false
                        }) {
                            VStack(spacing: 2) {
                                Text(note)
                                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                                Text(isOriginal ? "ORIGINAL" : "\(offset > 0 ? "+" : "")\(offset)")
                                    .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                    .opacity(isOriginal ? 1 : 0.6)
                            }
                            .foregroundColor(isSel ? Color(hex: 0x111111) : (isOriginal ? PulsoTheme.amber : PulsoTheme.textLight))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(isSel ? PulsoTheme.amber : PulsoTheme.panel)
                            .overlay(
                                RoundedRectangle(cornerRadius: PulsoTheme.radSm)
                                    .stroke(isSel || isOriginal ? PulsoTheme.amber : PulsoTheme.border, lineWidth: isOriginal && !isSel ? 1.5 : 1)
                            )
                            .cornerRadius(PulsoTheme.radSm)
                        }
                    }
                }

                // Ajuste fino de sincronía (solo tiene efecto con la canción transpuesta)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SINCRONÍA DEL TONO")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .foregroundColor(PulsoTheme.textLight)
                        Text("Si los instrumentos suenan tarde frente al click, súbelo")
                            .font(.system(size: 9))
                            .foregroundColor(PulsoTheme.textDim)
                    }
                    Spacer()
                    Button(action: { vm.nudgePitchSync(by: -2) }) {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 28, height: 26)
                            .background(PulsoTheme.raise)
                            .cornerRadius(4)
                    }
                    Button(action: { vm.resetPitchSync() }) {
                        Text(String(format: "%+.0f ms", vm.pitchSyncTrimMs))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(vm.pitchSyncTrimMs == 0 ? PulsoTheme.textLight : PulsoTheme.amber)
                            .frame(width: 62, height: 26)
                            .background(PulsoTheme.panel)
                            .cornerRadius(4)
                    }
                    Button(action: { vm.nudgePitchSync(by: 2) }) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 28, height: 26)
                            .background(PulsoTheme.raise)
                            .cornerRadius(4)
                    }
                }
                .foregroundColor(PulsoTheme.textLight)
                .opacity(vm.isTransposed ? 1 : 0.45)
                .disabled(!vm.isTransposed)

                Text("El tempo se conserva. Click, guía y batería quedan sin transponer.")
                    .font(.system(size: 11))
                    .foregroundColor(PulsoTheme.textDim)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(width: 420)
            .background(PulsoTheme.cardBg)
            .overlay(
                RoundedRectangle(cornerRadius: PulsoTheme.radMd)
                    .stroke(PulsoTheme.border, lineWidth: 1)
            )
            .cornerRadius(PulsoTheme.radMd)
            .shadow(color: Color.black.opacity(0.7), radius: 24, x: 0, y: 12)
        }
    }
}
