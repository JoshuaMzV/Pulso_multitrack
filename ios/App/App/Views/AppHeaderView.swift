import SwiftUI

/// Compact native transport and navigation header.
struct AppHeaderView: View {
    @ObservedObject var vm: ShowViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        GeometryReader { geometry in
            Group {
                if geometry.size.width < 600 {
                    compactHeader
                } else {
                    regularHeader(width: geometry.size.width)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PulsoTheme.panel2)
            .overlay(alignment: .bottom) {
                Rectangle().fill(PulsoTheme.line).frame(height: 1)
            }
        }
        .frame(height: headerHeight)
        .alert("Carga de stems", isPresented: Binding(
            get: { vm.transportMessage != nil },
            set: { if !$0 { vm.transportMessage = nil } }
        )) {
            Button("Aceptar") { vm.transportMessage = nil }
        } message: {
            Text(vm.transportMessage ?? "")
        }
    }

    private var headerHeight: CGFloat {
        horizontalSizeClass == .compact && verticalSizeClass == .regular ? 94 : 64
    }

    private var compactHeader: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text("PULSO")
                    .font(.system(size: 16, weight: .black))
                    .foregroundColor(PulsoTheme.textLight)
                viewHub
                Spacer(minLength: 2)
                transportButton
                stopButton
            }
            HStack(spacing: 16) {
                statBlock(title: "TIEMPO") {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        Text(vm.formattedPlaybackTime(at: vm.currentSeconds))
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                            .foregroundColor(PulsoTheme.textLight)
                    }
                }
                statBlock(title: "COMPÁS") {
                    BeatIndicator(position: vm.musicalPosition)
                }
                Spacer(minLength: 0)
                redundancyControls
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private func regularHeader(width: CGFloat) -> some View {
        HStack(spacing: width < 760 ? 8 : 14) {
                Text("PULSO")
                    .font(.system(size: 17, weight: .black))
                    .tracking(0.5)
                    .foregroundColor(PulsoTheme.textLight)

                viewHub

                transportButton

                stopButton

                statBlock(title: "TIEMPO") {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        Text(vm.formattedPlaybackTime(at: vm.currentSeconds))
                            .font(.system(size: 18, weight: .bold, design: .monospaced))
                            .foregroundColor(PulsoTheme.textLight)
                            .lineLimit(1)
                    }
                }

                statBlock(title: "COMPÁS") {
                    BeatIndicator(position: vm.musicalPosition)
                }
                .frame(minWidth: width < 760 ? 56 : 80)

                if width >= 760 {
                    statBlock(title: "BPM / TONO") {
                        HStack(spacing: 5) {
                            Text("\(Int(vm.currentSong.bpm))")
                            Text("/")
                                .foregroundColor(PulsoTheme.textDim)
                            Text(vm.displayKey)
                                .foregroundColor(PulsoTheme.amber)
                        }
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                if width >= 760 {
                    AudioStatusBadge()
                }

                redundancyControls

                if vm.mode == .edition {
                    Button(action: { vm.showingUploadSongWizard = true }) {
                        Image(systemName: "icloud.and.arrow.up.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(PulsoTheme.onAmber)
                            .frame(width: 42, height: 42)
                            .background(PulsoTheme.amber)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel("Subir canción")
                }
            }
                .padding(.horizontal, width < 760 ? 10 : 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var transportButton: some View {
        Button(action: { vm.togglePlayPause() }) {
            Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .black))
                .foregroundColor(PulsoTheme.onAmber)
                .frame(width: 54, height: 42)
                .background(PulsoTheme.amber)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .shadow(color: PulsoTheme.amberGlow, radius: 8)
        }
        .accessibilityLabel(vm.isPlaying ? "Pausar" : "Reproducir")
    }

    private var stopButton: some View {
        Button(action: { vm.stop() }) {
            Image(systemName: "stop.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(PulsoTheme.textLight)
                .frame(width: 40, height: 42)
                .background(PulsoTheme.raise)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityLabel("Detener")
    }

    private var redundancyControls: some View {
        HStack(spacing: 5) {
            Button(action: { vm.showRedundancyModal = true }) {
                Text(vm.isRedundancyLinked
                     ? (vm.redundancyConnected ? (vm.redundancyIsAudioActive ? "A/B" : "STBY") : "A/B…")
                     : "A/B")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(vm.isRedundancyLinked ? PulsoTheme.amber : PulsoTheme.textDim)
                    .frame(minWidth: 38, minHeight: 40)
                    .background(PulsoTheme.raise)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .accessibilityLabel("Redundancia A/B")

            if vm.isRedundancyLinked && vm.redundancyConnected {
                Button(action: { vm.redundancyTakeover() }) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(PulsoTheme.onAmber)
                        .frame(width: 38, height: 40)
                        .background(PulsoTheme.amber)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .accessibilityLabel(vm.redundancyIsAudioActive ? "Audio activo" : "Tomar audio")
            }
        }
    }

    private func statBlock<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.6)
                .foregroundColor(PulsoTheme.textDim)
            content()
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var viewHub: some View {
        HStack(spacing: 2) {
            Button(action: { vm.mode = .show }) {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11))
                    Text("SHOW")
                        .font(.system(size: 11, weight: .heavy))
                }
                .foregroundColor(vm.mode == .show ? PulsoTheme.onAmber : PulsoTheme.mut)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(vm.mode == .show ? PulsoTheme.amber : Color.clear)
                .cornerRadius(9)
            }

            Button(action: {
                CrashDiagnostics.mark("Tocar EDICIÓN")
                vm.mode = .edition
            }) {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11))
                    Text("EDICIÓN")
                        .font(.system(size: 11, weight: .heavy))
                }
                .foregroundColor(vm.mode == .edition ? PulsoTheme.onAmber : PulsoTheme.mut)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(vm.mode == .edition ? PulsoTheme.amber : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(vm.mode == .edition ? Color.clear : PulsoTheme.line2, lineWidth: 1)
                )
                .cornerRadius(9)
            }
        }
        .padding(2)
        .background(PulsoTheme.bg)
        .cornerRadius(11)
    }

    private func formatTime(_ sec: Double) -> String {
        let s = Int(max(0, sec))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

private struct AudioStatusBadge: View {
    @ObservedObject private var engine = MultitrackAudioEngine.shared

    var body: some View {
        let label = engine.isPreparingAudio ? "CARGANDO" : (engine.hasLoadedTracks ? "AUDIO" : "SIN AUDIO")
        let color = engine.isPreparingAudio ? PulsoTheme.amber : (engine.hasLoadedTracks ? PulsoTheme.green : PulsoTheme.textDim)
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(color)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(PulsoTheme.raise)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

private struct BeatIndicator: View {
    @ObservedObject var position: MusicalPosition

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(position.bar).\(position.beat)")
                .font(.system(size: 17, weight: .bold, design: .monospaced))
                .foregroundColor(PulsoTheme.textLight)
                .lineLimit(1)

            // 4 Beat Dots (.beat-dots)
            HStack(spacing: 4) {
                ForEach(1...position.beatsPerBar, id: \.self) { beat in
                    Capsule()
                        .fill(position.beat == beat ? PulsoTheme.amber : PulsoTheme.dim)
                        .frame(width: 10, height: 3)
                }
            }
        }
    }
}
