import SwiftUI

/// Exact replica of `.app-header` from PULSO Web
struct AppHeaderView: View {
    @ObservedObject var vm: ShowViewModel

    var body: some View {
        ZStack {
            // Left & Right Clusters
            HStack(spacing: 12) {
                // Transport Cluster
                HStack(spacing: 8) {
                    // Play / Pause Button (.hdr-play-btn)
                    Button(action: { vm.togglePlayPause() }) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(PulsoTheme.amber)
                                .shadow(color: PulsoTheme.amberGlow, radius: 5, x: 0, y: 0)
                            Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .black))
                                .foregroundColor(Color(hex: 0x060709))
                        }
                        .frame(width: 36, height: 33)
                    }

                    .alert("Carga de stems", isPresented: Binding(get: { vm.transportMessage != nil }, set: { if !$0 { vm.transportMessage = nil } })) {
                        Button("Aceptar") { vm.transportMessage = nil }
                    } message: { Text(vm.transportMessage ?? "") }

                    // Stop Button (.hdr-stop-btn)
                    Button(action: { vm.stop() }) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(PulsoTheme.raise)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(PulsoTheme.line2, lineWidth: 1)
                                )
                            Image(systemName: "square.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(PulsoTheme.ink)
                        }
                        .frame(width: 31, height: 33)
                    }

                    // Time Box (.hdr-time-box) actualizado independientemente a 4 Hz
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        let liveTime = vm.formattedPlaybackTime(at: vm.currentSeconds)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(liveTime)
                                .font(.system(size: 13.5, weight: .heavy, design: .monospaced))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text("\(liveTime) / \(vm.formattedTotalDuration)")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundColor(PulsoTheme.amber)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .frame(minWidth: 80)
                    .frame(height: 33)
                    .background(PulsoTheme.blackBox)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(PulsoTheme.line, lineWidth: 1)
                    )
                    .cornerRadius(6)

                    // Bar Box (.hdr-bar-box)
                    BeatIndicator(position: vm.musicalPosition)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .frame(minWidth: 86)
                    .frame(height: 33)
                    .background(PulsoTheme.blackBox)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(PulsoTheme.line, lineWidth: 1)
                    )
                    .cornerRadius(6)
                }

                Spacer()

                // Right Cluster (.header-right-cluster)
                HStack(spacing: 8) {
                    // A/B Redundancy Modal
                    Button(action: { vm.showRedundancyModal = true }) {
                        Text(vm.isRedundancyLinked ? (vm.redundancyConnected ? (vm.redundancyIsAudioActive ? "A/B ON" : "A/B STBY") : "A/B ...") : "A/B")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(vm.isRedundancyLinked ? (vm.redundancyIsAudioActive ? Color(hex: 0x060709) : PulsoTheme.amber) : PulsoTheme.textDim)
                            .padding(.horizontal, 8)
                            .frame(height: 32)
                            .background(vm.isRedundancyLinked && vm.redundancyIsAudioActive ? PulsoTheme.amber : PulsoTheme.raise)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(vm.isRedundancyLinked ? PulsoTheme.amber : PulsoTheme.line2, lineWidth: 1)
                            )
                            .cornerRadius(6)
                    }

                    // Switch A↔B en vivo (visible solo cuando está vinculado)
                    if vm.isRedundancyLinked && vm.redundancyConnected {
                        Button(action: { vm.redundancyTakeover() }) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: 10, weight: .black))
                                Text(vm.redundancyIsAudioActive ? "ACTIVO" : "TOMAR")
                                    .font(.system(size: 10, weight: .heavy))
                            }
                            .foregroundColor(vm.redundancyIsAudioActive ? Color(hex: 0x052e16) : Color(hex: 0x082f49))
                            .padding(.horizontal, 8)
                            .frame(height: 32)
                            .background(vm.redundancyIsAudioActive ? Color(hex: 0x10B981) : Color(hex: 0x38BDF8))
                            .cornerRadius(6)
                        }
                    }

                    // In Edition Mode: + SUBIR CANCIÓN
                    if vm.mode == .edition {
                        Button(action: { vm.showingUploadSongWizard = true }) {
                            HStack(spacing: 5) {
                                Image(systemName: "icloud.and.arrow.up.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text("+ SUBIR CANCIÓN")
                                    .font(.system(size: 10.5, weight: .heavy))
                            }
                            .foregroundColor(Color(hex: 0x060709))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(PulsoTheme.amber)
                            .shadow(color: PulsoTheme.amberGlow, radius: 4, x: 0, y: 0)
                            .cornerRadius(6)
                        }
                    }
                }
            }

            // Dead-Center View Hub (.view-hub)
            viewHub
        }
        .padding(.horizontal, 14)
        .padding(.top, 20)
        .padding(.bottom, 6)
        .background(PulsoTheme.panel2)
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(PulsoTheme.line),
            alignment: .bottom
        )
    }

    private var viewHub: some View {
        HStack(spacing: 2) {
            // EDICIÓN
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
                .foregroundColor(vm.mode == .edition ? (Color(hex: 0x060709)) : PulsoTheme.mut)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(vm.mode == .edition ? PulsoTheme.amber : Color.clear)
                .cornerRadius(6)
            }

            // SHOW
            Button(action: { vm.mode = .show }) {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11))
                    Text("SHOW")
                        .font(.system(size: 11, weight: .heavy))
                }
                .foregroundColor(vm.mode == .show ? (vm.mode == .edition ? PulsoTheme.mut : PulsoTheme.amber) : PulsoTheme.mut)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(vm.mode == .show ? PulsoTheme.panel : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(vm.mode == .show ? PulsoTheme.line2 : Color.clear, lineWidth: 1)
                )
                .cornerRadius(6)
            }
        }
        .padding(2)
        .background(PulsoTheme.raise)
        .cornerRadius(8)
    }

    private func formatTime(_ sec: Double) -> String {
        let s = Int(max(0, sec))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

private struct BeatIndicator: View {
    @ObservedObject var position: MusicalPosition

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("COMPÁS \(position.bar).\(position.beat)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(PulsoTheme.ink)
                .lineLimit(1)

            // 4 Beat Dots (.beat-dots)
            HStack(spacing: 4) {
                ForEach(1...position.beatsPerBar, id: \.self) { beat in
                    Circle()
                        .fill(position.beat == beat ?
                              (beat == 1 ? PulsoTheme.amber : PulsoTheme.green) :
                              PulsoTheme.dim)
                        .frame(width: 6, height: 6)
                }
            }
        }
    }
}
