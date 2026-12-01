import SwiftUI
import Combine

/// Exact replica of `.edition-layout` from PULSO Web (Image 3)
struct EditionView: View {
    @ObservedObject var vm: ShowViewModel
    @StateObject private var scrub = TimelineScrub()

    var body: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: Edición")
        ZStack {
            HStack(spacing: 0) {
                // 1. LEFT SIDEBAR (.edition-sidebar)
                sidebarSection
                    .frame(width: 250)
                    .background(PulsoTheme.panel2)
                    .overlay(
                        Rectangle()
                            .frame(width: 1)
                            .foregroundColor(PulsoTheme.line),
                        alignment: .trailing
                    )

                // 2. MAIN WORKSPACE (.edition-main)
                VStack(spacing: 12) {
                    // UPPER CARD: MULTITRACK TIMELINE (.console-timeline-card)
                    multitrackTimelineCard

                    // LOWER CARD: STEMS MIXER RACK (.console-mixer-card)
                    editionMixerCard
                }
                .padding(12)
                .background(PulsoTheme.bg)
            }

            // Arranger Dropdown Panel
            if vm.showingArrangerPanel {
                Color.black.opacity(0.4)
                    .ignoresSafeArea()
                    .onTapGesture { vm.showingArrangerPanel = false }

                ArrangerSubmenuPanel(vm: vm)
                    .transition(.scale.combined(with: .opacity))
            }

            // Transpose Dialog
            if vm.showingTransposeDialog {
                TransposeDialogView(vm: vm, isPresented: $vm.showingTransposeDialog)
                    .transition(.opacity)
            }


        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PulsoTheme.bg.ignoresSafeArea())
        .onAppear { CrashDiagnostics.mark("Edición apareció (\(vm.currentSong.sections.count) secciones, \(vm.stems.count) stems)") }
        .onDisappear { scrub.seconds = nil }
        .onChange(of: vm.currentSong.id) { _ in scrub.seconds = nil }
    }

    // MARK: - 1. Sidebar (.edition-sidebar)

    @ViewBuilder
    private var sidebarSection: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: lista de canciones")
        VStack(spacing: 0) {
            // Sidebar Header (.sidebar-header)
            HStack {
                Button(action: { vm.showingSetlistSelectorModal = true }) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(PulsoTheme.ink2)
                        Text(vm.setlist.name)
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundColor(PulsoTheme.ink)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(PulsoTheme.mut)
                    }
                }

                Spacer()

                // + Button opens Nube vs Local Choice Modal
                Button(action: { vm.showingAddSongModal = true }) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(PulsoTheme.ink2)
                        .frame(width: 26, height: 26)
                        .background(PulsoTheme.raise)
                        .cornerRadius(4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .border(PulsoTheme.line, width: 1)

            // Songs List with Reordering and Inter-song Transitions
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(Array(vm.setlist.songs.enumerated()), id: \.element.id) { index, song in
                        let isActive = song.id == vm.currentSong.id

                        // Song Card
                        Button(action: { vm.loadSong(song) }) {
                            VStack(spacing: 6) {
                                // Top row: Title & Key badge (No arrows)
                                HStack(spacing: 6) {
                                    // Indicador circular de estado de descarga (check verde cuando está lista)
                                    if vm.isSongDownloaded(song) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundColor(PulsoTheme.green)
                                    } else if let prog = vm.downloadProgress[song.id] {
                                        ZStack {
                                            Circle()
                                                .stroke(PulsoTheme.border, lineWidth: 1.5)
                                                .frame(width: 11, height: 11)
                                            Circle()
                                                .trim(from: 0, to: CGFloat(prog))
                                                .stroke(PulsoTheme.amber, lineWidth: 1.5)
                                                .frame(width: 11, height: 11)
                                                .rotationEffect(.degrees(-90))
                                        }
                                    } else {
                                        Image(systemName: "arrow.down.circle")
                                            .font(.system(size: 11))
                                            .foregroundColor(PulsoTheme.dim)
                                    }

                                    Text("\(index + 1). \(song.title)")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(isActive ? PulsoTheme.ink : PulsoTheme.textLight)
                                        .lineLimit(1)

                                    Spacer()

                                    Text(song.transposeKey.map { MusicalKey.root(of: $0) + (MusicalKey.isMinor(song.key) ? "m" : "") } ?? song.key)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(isActive ? PulsoTheme.amber : PulsoTheme.textDim)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(PulsoTheme.well)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 3)
                                                .stroke(PulsoTheme.line2, lineWidth: 1)
                                        )
                                        .cornerRadius(3)
                                }

                                // Bottom row: BPM, Time signature, Delete
                                HStack(spacing: 6) {
                                    Text("\(Int(song.bpm)) BPM \(song.timeSignature)")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundColor(PulsoTheme.textDim)

                                    Spacer()

                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(PulsoTheme.dim)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(isActive ? PulsoTheme.amber.opacity(0.08) : PulsoTheme.panel)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(isActive ? PulsoTheme.amber : PulsoTheme.border, lineWidth: 1)
                            )
                            .cornerRadius(8)
                        }

                        // Inter-song Transition Connector (.sc-transition)
                        if index < vm.setlist.songs.count - 1 {
                            HStack(spacing: 6) {
                                Rectangle().fill(PulsoTheme.line).frame(height: 1)

                                Button(action: {
                                    vm.cycleTransition(for: song.id)
                                }) {
                                    HStack(spacing: 4) {
                                        Text(song.transition.icon)
                                            .font(.system(size: 11, weight: .bold))
                                        Text(song.transition.label)
                                            .font(.system(size: 9, weight: .heavy, design: .monospaced))
                                    }
                                    .foregroundColor(PulsoTheme.amber)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(PulsoTheme.raise)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(PulsoTheme.line2, lineWidth: 1)
                                    )
                                    .cornerRadius(12)
                                }

                                Rectangle().fill(PulsoTheme.line).frame(height: 1)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(10)
            }

            Spacer()

            // User Dropdown Menu Popover
            if vm.showingUserDropdown {
                UserDropdownView(vm: vm)
                    .padding(.bottom, 6)
                    .transition(.opacity)
            }

            // Sidebar Account Slot (.sidebar-account-slot)
            Button(action: {
                withAnimation {
                    vm.showingUserDropdown.toggle()
                }
            }) {
                HStack(spacing: 10) {
                    // Avatar
                    Text(vm.currentUser.avatar)
                        .font(.system(size: 11, weight: .black))
                        .foregroundColor(PulsoTheme.onAmber)
                        .frame(width: 28, height: 28)
                        .background(PulsoTheme.amber)
                        .cornerRadius(14)

                    Text("@\(vm.currentUser.username)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(PulsoTheme.ink2)
                        .lineLimit(1)

                    Spacer()

                    Text(vm.currentUser.role.rawValue)
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(PulsoTheme.purple)
                        .cornerRadius(4)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(PulsoTheme.panel)
                .border(PulsoTheme.line, width: 1)
            }
        }
    }

    // MARK: - 2. Multitrack Timeline Card (.console-timeline-card)

    @ViewBuilder
    private var multitrackTimelineCard: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: tarjeta de línea de tiempo")
        VStack(spacing: 0) {
            // Card Header (con protección de overflow para Danzaré y títulos largos)
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text(vm.currentSong.title)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundColor(PulsoTheme.textLight)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(vm.currentSong.artist)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(PulsoTheme.textDim)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    // Song Key Button in Edition view
                    Button(action: { vm.showingTransposeDialog = true }) {
                        // Transpuesta: "E → F#"; original: solo la tonalidad
                        Text(vm.isTransposed ? "\(vm.currentSong.key) → \(vm.displayKey)" : vm.currentSong.key)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(PulsoTheme.amber)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(vm.isTransposed ? PulsoTheme.amber.opacity(0.18) : PulsoTheme.well)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(vm.isTransposed ? PulsoTheme.amber : PulsoTheme.line2, lineWidth: 1)
                            )
                            .cornerRadius(4)
                    }

                    // Estado de descarga de stems
                    if !vm.isSongDownloaded(vm.currentSong) {
                        Button(action: {
                            vm.verifyAndDownloadStemsIfNeeded(for: vm.currentSong)
                        }) {
                            HStack(spacing: 5) {
                                if let prog = vm.downloadProgress[vm.currentSong.id] {
                                    ProgressView().tint(PulsoTheme.amber).scaleEffect(0.6)
                                    Text("\(Int(prog * 100))%")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                } else {
                                    Image(systemName: "icloud.and.arrow.down.fill")
                                        .font(.system(size: 10))
                                    Text("DESCARGAR STEMS")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                }
                            }
                            .foregroundColor(PulsoTheme.amber)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(PulsoTheme.amber.opacity(0.15))
                            .cornerRadius(4)
                        }
                    }
                }

                Spacer(minLength: 12)

                HStack(spacing: 8) {
                    // ARRANGER Submenu Toggle Button
                    Button(action: {
                        withAnimation {
                            vm.showingArrangerPanel.toggle()
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "square.split.2x2")
                                .font(.system(size: 11))
                            Text("ARRANGER")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundColor(vm.showingArrangerPanel ? Color(hex: 0x060709) : PulsoTheme.ink2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(vm.showingArrangerPanel ? PulsoTheme.amber : PulsoTheme.raise)
                        .cornerRadius(5)
                    }

                    // Setlist del equipo siendo miembro: solo lectura; se puede guardar una copia propia
                    if !vm.setlist.isEditable {
                        Text("SOLO LECTURA · EQUIPO")
                            .font(.system(size: 9, weight: .heavy, design: .monospaced))
                            .foregroundColor(PulsoTheme.teal)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(PulsoTheme.tealDim)
                            .cornerRadius(4)
                    }

                    Button(action: {
                        if vm.setlist.isEditable {
                            Task { await vm.saveSetlistsToBackend() }
                        } else {
                            vm.saveAsPersonalCopy()
                        }
                    }) {
                        HStack(spacing: 5) {
                            if vm.isSavingSetlist {
                                ProgressView().tint(.black).scaleEffect(0.7)
                            } else if vm.setlistSavedSuccess {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            Text(vm.setlistSavedSuccess ? "¡Guardado!"
                                 : (vm.isSavingSetlist ? "Guardando..." : (vm.setlist.isEditable ? "Guardar" : "Guardar como mía")))
                                .font(.system(size: 11, weight: .heavy))
                        }
                        .foregroundColor(Color(hex: 0x060709))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(vm.setlistSavedSuccess ? PulsoTheme.green : PulsoTheme.amber)
                        .cornerRadius(5)
                    }
                    .disabled(vm.isSavingSetlist)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(PulsoTheme.panel2)

            // Timeline Area
            VStack(spacing: 0) {
                // Arranger Sections Band (.tl-band de Pulso Web)
                arrangerSectionsBandView
                    .frame(height: 26)
                    .background(PulsoTheme.panel2)
                    .border(PulsoTheme.line, width: 0.5)

                // Time Ruler (Bars 1, 5, 9, 13, ...)
                timeRulerView
                    .frame(height: 22)
                    .background(PulsoTheme.blackBox)
                    .border(PulsoTheme.line, width: 0.5)

                // Track Lanes con Scroll Vertical + Playhead aislado de 60-120 FPS
                TimelineTracksContainer(
                    stems: vm.stems,
                    selectedTrackId: vm.selectedTrackId,
                    duration: vm.currentSong.durationSeconds,
                    isPlaying: vm.isPlaying,
                    position: { vm.currentSeconds },
                    pausedSeconds: vm.isPlaying ? nil : vm.currentSeconds,
                    scrub: scrub,
                    audio: .shared,
                    onSelectTrack: { id in vm.selectTrack(id: id) },
                    onSeek: { sec in vm.seek(to: sec) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PulsoTheme.panel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PulsoTheme.panel)
        .overlay(
            RoundedRectangle(cornerRadius: PulsoTheme.radMd)
                .stroke(PulsoTheme.border, lineWidth: 1)
        )
        .cornerRadius(PulsoTheme.radMd)
    }

    private var arrangerSectionsBandView: some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: 64)

            // Secciones editables: tocar = seleccionar y saltar; arrastrar = mover; tiradores = tamaño;
            // pulsación larga = eliminar. Al soltar se ordenan solas por posición.
            ArrangerSectionsBand(vm: vm)
        }
    }

    @ViewBuilder
    private var timeRulerView: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: regla de compases")
        HStack(spacing: 0) {
            Color.clear
                .frame(width: 64)

            GeometryReader { geo in
                let bandWidth = geo.size.width
                let totBars = CGFloat(vm.timelineBarSpan)
                let barWidth = bandWidth / totBars

                Canvas { context, size in
                    let totalB = Int(ceil(totBars))
                    // Paso de etiqueta adaptativo: cada número necesita ~30 pt para no encimarse
                    // (con 170 compases en un iPad, etiquetar cada 4 provocaba números superpuestos).
                    let minLabelSpacing: CGFloat = 30
                    let labelStep = [1, 2, 4, 8, 16, 32, 64].first(where: { CGFloat($0) * barWidth >= minLabelSpacing }) ?? 64
                    // Marcas menores solo si caben; si no, una cada fracción del paso
                    let tickStep = barWidth >= 4 ? 1 : max(1, labelStep / 4)

                    var minorPath = Path()
                    var majorPath = Path()
                    for barIndex in stride(from: 0, to: totalB, by: tickStep) {
                        let x = (CGFloat(barIndex) * barWidth).rounded() + 0.5
                        if barIndex % labelStep == 0 {
                            majorPath.move(to: CGPoint(x: x, y: size.height * 0.35))
                            majorPath.addLine(to: CGPoint(x: x, y: size.height))
                            let text = Text("\(barIndex + 1)")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundColor(PulsoTheme.ink2)
                            context.draw(context.resolve(text), at: CGPoint(x: x + 3, y: size.height * 0.38), anchor: .leading)
                        } else {
                            minorPath.move(to: CGPoint(x: x, y: size.height - 4))
                            minorPath.addLine(to: CGPoint(x: x, y: size.height))
                        }
                    }
                    context.stroke(minorPath, with: .color(PulsoTheme.line2), lineWidth: 0.5)
                    context.stroke(majorPath, with: .color(PulsoTheme.amber.opacity(0.55)), lineWidth: 1.0)
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let ratio = max(0.0, min(1.0, Double(location.x / max(1.0, bandWidth))))
                    vm.seek(to: ratio * vm.currentSong.durationSeconds)
                }
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            let ratio = max(0.0, min(1.0, Double(value.location.x / max(1.0, bandWidth))))
                            scrub.seconds = ratio * vm.currentSong.durationSeconds
                        }
                        .onEnded { value in
                            if let target = scrub.seconds {
                                vm.seek(to: target)
                                scrub.seconds = nil
                            }
                        }
                )
            }
        }
    }

    // MARK: - 3. Stems Mixer Rack (.console-mixer-card)

    @ViewBuilder
    private var editionMixerCard: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: mezclador")
        VStack(alignment: .leading, spacing: 8) {
            // Mixer Toolbar
            HStack(spacing: 8) {
                Image(systemName: "slider.vertical.3")
                    .font(.system(size: 12))
                    .foregroundColor(PulsoTheme.amber)
                Text("MEZCLADOR DE PISTAS (STEMS)")
                    .font(.system(size: 11, weight: .black))
                    .tracking(1.0)
                    .foregroundColor(PulsoTheme.textLight)

                Text("\(vm.stems.count) STEMS")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(PulsoTheme.amber)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(PulsoTheme.raise)
                    .cornerRadius(4)

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            // Rack horizontal de canales + Master fijo en su propia columna (sin superponerse a los stems)
            HStack(alignment: .top, spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(vm.stems) { stem in
                            EditionMixerChannelStrip(
                                stem: stem,
                                isSelected: stem.id == vm.selectedTrackId,
                                vm: vm
                            )
                            .onTapGesture {
                                vm.selectTrack(id: stem.id)
                            }
                        }
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 12)
                    .padding(.bottom, 10)
                }
                .clipped()
                // Desvanecido sutil en el borde derecho para indicar que hay más canales al desplazar
                .overlay(alignment: .trailing) {
                    LinearGradient(
                        colors: [PulsoTheme.cardBg.opacity(0), PulsoTheme.cardBg],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 14)
                    .allowsHitTesting(false)
                }

                // Separador vertical entre canales y Master
                Rectangle()
                    .fill(PulsoTheme.line2)
                    .frame(width: 1)
                    .padding(.vertical, 6)
                    .padding(.bottom, 10)

                MasterMixerChannelStrip(vm: vm)
                    .padding(.leading, 10)
                    .padding(.trailing, 12)
                    .padding(.bottom, 10)
            }
        }
        .background(PulsoTheme.cardBg)
        .overlay(
            RoundedRectangle(cornerRadius: PulsoTheme.radMd)
                .stroke(PulsoTheme.border, lineWidth: 1)
        )
        .cornerRadius(PulsoTheme.radMd)
    }
}

// MARK: - Individual Track Row in Timeline

struct TimelineTrackRow: View {
    let stem: StemItem
    let isSelected: Bool
    var rowHeight: CGFloat = 42
    var peaks: [Float] = []
    var onSelect: () -> Void = {}

    var body: some View {
        HStack(spacing: 0) {
            // Track Name (al pulsar selecciona el track para el mezclador)
            Text(stem.label)
                .font(.system(size: 9, weight: .heavy))
                .tracking(0.5)
                .foregroundColor(isSelected ? PulsoTheme.amber : PulsoTheme.ink2)
                .padding(.leading, 8)
                .frame(width: 64, height: rowHeight, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    onSelect()
                }

            // Monochrome Gray Waveform representation (fills entire lane)
            ZStack {
                // Background of lane
                PulsoTheme.well

                // Real audio waveform or flat line for silence
                RealWaveformLaneView(peaks: peaks)
                    .padding(.vertical, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .border(PulsoTheme.line.opacity(0.4), width: 0.5)
        }
        .frame(height: rowHeight)
        .background(isSelected ? PulsoTheme.amber.opacity(0.08) : Color.clear)
    }
}

// MARK: - Real PCM Waveform Lane View

struct RealWaveformLaneView: View {
    let peaks: [Float]

    var body: some View {
        Canvas { context, size in
            let midY = size.height / 2.0
            let maxH = max(2.0, (size.height / 2.0) - 2.0)

            // Línea central de referencia base
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: midY))
            baseline.addLine(to: CGPoint(x: size.width, y: midY))
            context.stroke(baseline, with: .color(PulsoTheme.waveform.opacity(0.35)), lineWidth: 1.0)

            guard !peaks.isEmpty else { return }

            let count = peaks.count
            let step = size.width / CGFloat(count)

            var wavePath = Path()
            for (idx, peak) in peaks.enumerated() {
                let x = CGFloat(idx) * step
                if peak > 0.02 {
                    let amp = CGFloat(peak) * maxH
                    wavePath.move(to: CGPoint(x: x, y: midY - amp))
                    wavePath.addLine(to: CGPoint(x: x, y: midY + amp))
                }
            }
            context.stroke(wavePath, with: .color(PulsoTheme.waveform), lineWidth: 1.0)
        }
    }
}

// MARK: - Edition Mixer Channel Strip (Image 3)

struct EditionMixerChannelStrip: View {
    let stem: StemItem
    let isSelected: Bool
    @ObservedObject var vm: ShowViewModel

    var body: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: canal de stem")
        VStack(spacing: 5) {
            // Track Label
            Text(stem.label)
                .font(.system(size: 10, weight: .heavy))
                .tracking(0.5)
                .foregroundColor(isSelected ? PulsoTheme.amber : PulsoTheme.textLight)
                .lineLimit(1)
                .frame(width: 58)

            // EQ Button (No aparece en CLICK y GUIDE)
            if stem.id == "click" || stem.id == "guide" {
                Color.clear
                    .frame(width: 34, height: 18)
            } else {
                // EQ: ámbar cuando el stem tiene ecualización activa
                let eqActive = !vm.currentSong.eq(for: stem.id).isNeutral
                Button(action: { vm.eqEditingStemId = stem.id }) {
                    Text("EQ")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(eqActive ? PulsoTheme.onAmber : PulsoTheme.ink2)
                        .frame(width: 34, height: 18)
                        .background(eqActive ? PulsoTheme.amber : PulsoTheme.raise)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(PulsoTheme.line2, lineWidth: 1)
                        )
                        .cornerRadius(3)
                }
            }

            // Fader with Scale Markings (+10, 0, -60) + Medidor VU
            HStack(spacing: 3) {
                // Scale markings
                VStack {
                    Text("+10")
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundColor(PulsoTheme.dim)
                    Spacer()
                    Text("0")
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundColor(PulsoTheme.amber)
                    Spacer()
                    Text("-60")
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundColor(PulsoTheme.dim)
                }
                .frame(height: 120)

                // Medidor VU de audio por pista (aislado en TimelineView GPU a 30fps)
                LiveStemVUMeterView(stemId: stem.id, isPlaying: vm.isPlaying)

                // Vertical Tactile Fader
                VerticalFaderBar(
                    value: Binding(
                        get: { stem.gainDb },
                        set: { vm.setStemDb(id: stem.id, db: $0) }
                    ),
                    onDragUpdate: { newDb in
                        let anySolo = vm.stems.contains(where: { $0.solo })
                        MultitrackAudioEngine.shared.updateVolumeDirect(stemId: stem.id, gainDb: newDb, muted: stem.muted, solo: stem.solo, anySolo: anySolo)
                    },
                    onDragEnd: { finalDb in
                        vm.setStemDb(id: stem.id, db: finalDb)
                    }
                )
                .frame(width: 28, height: 120)
            }

            // Mute & Solo (Click solo tiene Mute)
            HStack(spacing: 4) {
                Button(action: { vm.toggleMute(id: stem.id) }) {
                    Text("M")
                        .font(.system(size: 9, weight: .black))
                        .foregroundColor(stem.muted ? .white : PulsoTheme.textDim)
                        .frame(width: 22, height: 18)
                        .background(stem.muted ? PulsoTheme.red : PulsoTheme.raise)
                        .cornerRadius(3)
                }

                if stem.id == "click" {
                    Color.clear
                        .frame(width: 22, height: 18)
                } else {
                    Button(action: { vm.toggleSolo(id: stem.id) }) {
                        Text("S")
                            .font(.system(size: 9, weight: .black))
                            .foregroundColor(stem.solo ? PulsoTheme.onAmber : PulsoTheme.textDim)
                            .frame(width: 22, height: 18)
                            .background(stem.solo ? PulsoTheme.amber : PulsoTheme.raise)
                            .cornerRadius(3)
                    }
                }
            }

            // Numeric dB Readout
            Text(stem.gainDb <= -59.5 ? "-inf" : String(format: "%.1f dB", stem.gainDb))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(isSelected ? PulsoTheme.amber : PulsoTheme.ink2)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(PulsoTheme.panel)
        .overlay(
            RoundedRectangle(cornerRadius: PulsoTheme.radSm)
                .stroke(isSelected ? PulsoTheme.amber : PulsoTheme.border, lineWidth: isSelected ? 2 : 1)
        )
        .cornerRadius(PulsoTheme.radSm)
    }
}

// MARK: - Master Channel Strip in Edition View

struct MasterMixerChannelStrip: View {
    @ObservedObject var vm: ShowViewModel

    var body: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: canal master")
        VStack(spacing: 5) {
            // Title
            Text("MASTER")
                .font(.system(size: 10, weight: .heavy))
                .tracking(0.5)
                .foregroundColor(PulsoTheme.amber)
                .lineLimit(1)
                .frame(width: 58)

            // EQ Button (master)
            Button(action: { vm.eqEditingStemId = "master" }) {
                Text("EQ")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(vm.masterEQ.isNeutral ? PulsoTheme.ink2 : PulsoTheme.onAmber)
                    .frame(width: 34, height: 18)
                    .background(vm.masterEQ.isNeutral ? PulsoTheme.raise : PulsoTheme.amber)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(PulsoTheme.line2, lineWidth: 1)
                    )
                    .cornerRadius(3)
            }

            // Fader with Scale Markings + Medidor Estéreo Master (L y R)
            HStack(spacing: 3) {
                VStack {
                    Text("+10")
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundColor(PulsoTheme.dim)
                    Spacer()
                    Text("0")
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundColor(PulsoTheme.amber)
                    Spacer()
                    Text("-60")
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundColor(PulsoTheme.dim)
                }
                .frame(height: 120)

                // Medidor Estéreo L/R Master aislado en TimelineView GPU
                LiveMasterVUMeterView(isPlaying: vm.isPlaying)

                VerticalFaderBar(
                    value: $vm.masterDb,
                    onDragUpdate: { newDb in
                        MultitrackAudioEngine.shared.setMasterDb(newDb)
                    },
                    onDragEnd: { finalDb in
                        vm.masterDb = finalDb
                    }
                )
                .frame(width: 28, height: 120)
            }

            // Mute Button
            Button(action: {}) {
                Text("M")
                    .font(.system(size: 9, weight: .black))
                    .foregroundColor(PulsoTheme.textDim)
                    .frame(width: 44, height: 18)
                    .background(PulsoTheme.raise)
                    .cornerRadius(3)
            }

            // Numeric dB Readout
            Text(String(format: "%.1f dB", vm.masterDb))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(PulsoTheme.amber)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(PulsoTheme.panel2)
        .overlay(
            RoundedRectangle(cornerRadius: PulsoTheme.radSm)
                .stroke(PulsoTheme.line2, lineWidth: 1)
        )
        .cornerRadius(PulsoTheme.radSm)
    }
}

// MARK: - Indicador de preparación de audio

struct PreparingAudioBadge: View {
    let progress: Double

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .tint(PulsoTheme.amber)
                .scaleEffect(0.7)
            Text("PREPARANDO AUDIO")
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .tracking(0.8)
                .foregroundColor(PulsoTheme.ink2)
            ProgressView(value: min(1, max(0, progress)))
                .tint(PulsoTheme.amber)
                .frame(width: 70)
            Text("\(Int(progress * 100))%")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(PulsoTheme.amber)
                .frame(width: 30, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(PulsoTheme.panel2.opacity(0.95))
        .overlay(Capsule().stroke(PulsoTheme.line2, lineWidth: 1))
        .clipShape(Capsule())
    }
}

// MARK: - Hardware-Accelerated Isolated Playhead & Track Scroll Container

struct TimelineTracksContainer: View {
    let stems: [StemItem]
    let selectedTrackId: String
    let duration: Double
    let isPlaying: Bool
    let position: () -> Double
    let pausedSeconds: Double?
    let scrub: TimelineScrub
    @ObservedObject var audio: MultitrackAudioEngine
    let onSelectTrack: (String) -> Void
    let onSeek: (Double) -> Void

    var body: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: carriles")
        GeometryReader { geo in
            let trackWidth = max(1.0, geo.size.width - 64.0)
            let trackRowHeight: CGFloat = 42.0

            ZStack(alignment: .leading) {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 1.0) {
                        ForEach(stems) { stem in
                            TimelineTrackRow(
                                stem: stem,
                                isSelected: stem.id == selectedTrackId,
                                rowHeight: trackRowHeight,
                                peaks: audio.waveformPeaks[stem.id] ?? [],
                                onSelect: { onSelectTrack(stem.id) }
                            )
                        }
                    }
                    .frame(width: geo.size.width)
                }

                LivePlayheadView(
                    isPlaying: isPlaying,
                    duration: duration,
                    trackWidth: trackWidth,
                    position: position,
                    pausedSeconds: pausedSeconds,
                    scrub: scrub
                )

                // Indicador de preparación: las ondas aparecen por pista mientras avanza
                if audio.isPreparingAudio {
                    PreparingAudioBadge(progress: audio.preparingProgress)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: audio.isPreparingAudio)
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture { location in
                if location.x >= 64.0 {
                    let ratio = max(0.0, min(1.0, Double((location.x - 64.0) / trackWidth)))
                    onSeek(ratio * duration)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if abs(value.translation.width) > abs(value.translation.height) {
                            let touchX = value.location.x
                            if touchX >= 64.0 {
                                let ratio = max(0.0, min(1.0, Double((touchX - 64.0) / trackWidth)))
                                scrub.seconds = ratio * duration
                            }
                        }
                    }
                    .onEnded { _ in
                        if let target = scrub.seconds {
                            onSeek(target)
                            scrub.seconds = nil
                        }
                    }
            )
        }
    }
}

/// Solo el cursor observa la posición provisional del gesto.
final class TimelineScrub: ObservableObject {
    @Published var seconds: Double?
}

struct LivePlayheadView: View {
    let isPlaying: Bool
    let duration: Double
    let trackWidth: CGFloat
    let position: () -> Double
    let pausedSeconds: Double?
    @ObservedObject var scrub: TimelineScrub

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !isPlaying || scrub.seconds != nil)) { _ in
            let sec: Double = {
                if let scrub = scrub.seconds { return scrub }
                return pausedSeconds ?? position()
            }()
            let dur = max(1.0, duration)
            let pct = CGFloat(max(0.0, min(1.0, sec / dur)))
            let xPos = 64.0 + trackWidth * pct

            Rectangle()
                .fill(PulsoTheme.amber)
                .frame(width: 2)
                .offset(x: xPos)
                .shadow(color: PulsoTheme.amberGlow, radius: 4, x: 0, y: 0)
                .allowsHitTesting(false)
        }
    }
}

/// Muestreo compartido a 25 FPS para todos los medidores visibles (un solo Timer).
@MainActor
private enum MeterUpdates {
    static let frames = Timer.publish(every: 0.04, on: .main, in: .common)
        .autoconnect()
        .map { _ in MultitrackAudioEngine.shared.meterSnapshot() }
        .share()
}

struct LiveStemVUMeterView: View {
    let stemId: String
    let isPlaying: Bool

    var body: some View {
        LiveMeter(stemId: stemId, isPlaying: isPlaying, isStereo: false)
    }
}

struct LiveMasterVUMeterView: View {
    let isPlaying: Bool

    var body: some View {
        LiveMeter(stemId: nil, isPlaying: isPlaying, isStereo: true)
    }
}

/// Medidor minimalista profesional optimizado para iOS 16 (GPU Canvas + escala dB + peak-hold).
private struct LiveMeter: View {
    let stemId: String?
    let isPlaying: Bool
    let isStereo: Bool
    @State private var smoothed: Float = 0
    @State private var peakHold: Float = 0
    @State private var peakHoldFrames: Int = 0

    var body: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: medidor")
        let level = isPlaying ? smoothed : 0
        let hold = isPlaying ? peakHold : 0

        let meterView = Canvas { context, size in
            let w = size.width
            let h = size.height
            let cols = isStereo ? 2 : 1
            let colGap: CGFloat = isStereo ? 2.0 : 0.0
            let barW = (w - colGap) / CGFloat(cols)

            for c in 0..<cols {
                let x = CGFloat(c) * (barW + colGap)
                // Fondo minimalista sutil
                let bgRect = CGRect(x: x, y: 0, width: barW, height: h)
                context.fill(Path(roundedRect: bgRect, cornerRadius: 1.5), with: .color(PulsoTheme.trackFaint))

                let fillH = max(0, min(h, h * CGFloat(level)))
                if fillH > 0.5 {
                    let fillRect = CGRect(x: x, y: h - fillH, width: barW, height: fillH)
                    let grad = Gradient(stops: [
                        .init(color: Color(hex: 0x22C55E), location: 0.0),
                        .init(color: Color(hex: 0x22C55E), location: 0.65),
                        .init(color: Color(hex: 0xF59E0B), location: 0.85),
                        .init(color: Color(hex: 0xEF4444), location: 1.0)
                    ])
                    context.fill(
                        Path(roundedRect: fillRect, cornerRadius: 1.5),
                        with: .linearGradient(grad, startPoint: CGPoint(x: x, y: h), endPoint: CGPoint(x: x, y: 0))
                    )
                }

                // Marca nítida de peak-hold
                if hold > 0.02 {
                    let holdY = max(1, min(h - 1.5, h * (1.0 - CGFloat(hold))))
                    let holdColor: Color = hold > 0.88 ? Color(hex: 0xEF4444) : (hold > 0.72 ? Color(hex: 0xF59E0B) : Color(hex: 0x4ADE80))
                    let holdRect = CGRect(x: x, y: holdY, width: barW, height: 1.5)
                    context.fill(Path(holdRect), with: .color(holdColor))
                }
            }
        }
        .frame(width: isStereo ? 12 : 6, height: 120)
        .accessibilityLabel("Nivel de audio")

        if isPlaying {
            meterView
                .onReceive(MeterUpdates.frames) { peaks in
                    let raw = peaks[stemId] ?? 0
                    // Mapeo logarítmico (-54 dB .. 0 dB) para respuesta musical real
                    let normalized: Float = raw > 0.002 ? max(0, min(1, (20 * log10(raw) + 54) / 54)) : 0
                    let nextSmoothed = normalized >= smoothed ? normalized : max(0, smoothed * 0.80)
                    if abs(nextSmoothed - smoothed) > 0.005 || (nextSmoothed == 0 && smoothed != 0) {
                        smoothed = nextSmoothed
                    }
                    if normalized >= peakHold {
                        peakHold = normalized
                        peakHoldFrames = 14
                    } else if peakHoldFrames > 0 {
                        peakHoldFrames -= 1
                    } else if peakHold > 0.005 {
                        peakHold = max(0, peakHold - 0.04)
                    } else if peakHold != 0 {
                        peakHold = 0
                    }
                }
                .onDisappear {
                    smoothed = 0
                    peakHold = 0
                    peakHoldFrames = 0
                }
        } else {
            meterView
        }
    }
}

// MARK: - Banda de secciones editable (arranger)

/// Tipo de arrastre sobre una sección
enum ArrangerEditMode { case move, left, right }

/// Edición en curso (vista previa mientras se arrastra)
struct ArrangerLiveEdit {
    let id: Int
    var startBar: Int
    var lengthBars: Int
}

/// Igual que la web: tocar selecciona y salta; arrastrar el cuerpo mueve la sección; con la sección
/// seleccionada, arrastrar cerca de un borde cambia su tamaño; pulsación larga la elimina. Todo se ajusta
/// a compases enteros y, al soltar, las secciones se ordenan por posición.
///
/// Se dibuja con un `Canvas` y un único `DragGesture`, el mismo patrón que la regla de compases: la versión
/// con `ForEach` + gestos por sección dentro del `GeometryReader` cerraba la app en iOS 16 (el runtime no
/// resolvía el tipo genérico de esas vistas, señal 11 en `swift_getTypeByMangledNameInContext`).
struct ArrangerSectionsBand: View {
    @ObservedObject var vm: ShowViewModel
    @State private var selectedId: Int?
    @State private var live: ArrangerLiveEdit?
    @State private var pendingDeleteId: Int?

    // Estado del gesto en curso
    @State private var gestureActive = false
    @State private var origin: SectionItem?
    @State private var mode: ArrangerEditMode = .move
    @State private var didMove = false
    @State private var consumedByLongPress = false
    @State private var longPressWork: DispatchWorkItem?

    /// Distancia al borde (pt) que cuenta como tirador cuando la sección está seleccionada
    private let handleZone: CGFloat = 14

    var body: some View {
        let _ = CrashDiagnostics.markOnce("Dibujo: banda de secciones")
        GeometryReader { geo in
            let totBars = max(1, CGFloat(vm.timelineBarSpan))
            let barWidth = max(0.5, geo.size.width / totBars)

            Canvas { context, size in
                drawSections(context: context, size: size, barWidth: barWidth)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in handleChanged(value, barWidth: barWidth) }
                    .onEnded { value in handleEnded(value) }
            )
        }
        .alert("¿Eliminar sección?", isPresented: Binding(
            get: { pendingDeleteId != nil },
            set: { if !$0 { pendingDeleteId = nil } }
        )) {
            Button("Eliminar", role: .destructive) {
                if let id = pendingDeleteId {
                    vm.removeSection(id: id)
                    selectedId = nil
                }
                pendingDeleteId = nil
            }
            Button("Cancelar", role: .cancel) { pendingDeleteId = nil }
        } message: {
            Text(vm.currentSong.sections.first(where: { $0.id == pendingDeleteId })?.name ?? "")
        }
    }

    // MARK: Dibujo

    /// Inicio y largo de una sección, con la vista previa del arrastre aplicada
    private func bounds(of sec: SectionItem) -> (start: Int, length: Int) {
        if let edit = live, edit.id == sec.id { return (edit.startBar, edit.lengthBars) }
        return (sec.startBar, sec.lengthBars)
    }

    private func rect(for sec: SectionItem, barWidth: CGFloat, height: CGFloat) -> CGRect {
        let b = bounds(of: sec)
        let x = CGFloat(max(0, b.start - 1)) * barWidth
        let w = max(barWidth, CGFloat(b.length) * barWidth)
        return CGRect(x: x, y: 2, width: w, height: max(4, height - 4))
    }

    private func drawSections(context: GraphicsContext, size: CGSize, barWidth: CGFloat) {
        let sections = vm.currentSong.sections
        // La seleccionada se dibuja al final para que quede encima
        let order = sections.indices.sorted { a, b in
            (sections[a].id == selectedId ? 1 : 0) < (sections[b].id == selectedId ? 1 : 0)
        }
        for index in order {
            let sec = sections[index]
            let r = rect(for: sec, barWidth: barWidth, height: size.height)
            let isSelected = sec.id == selectedId
            let isPlaying = vm.activeSectionIndex == sec.id
            let shape = Path(roundedRect: r, cornerRadius: 4)

            context.fill(shape, with: .color(sec.color.opacity(isSelected ? 0.4 : 0.25)))
            let strokeColor: Color = isSelected ? PulsoTheme.amber : (isPlaying ? PulsoTheme.textLight : sec.color.opacity(0.8))
            context.stroke(shape, with: .color(strokeColor), lineWidth: isSelected || isPlaying ? 1.5 : 1)

            let label = r.width > 48 ? sec.name : sec.shortName
            let text = Text(label)
                .font(.system(size: r.width > 48 ? 9 : 9.5, weight: .black, design: .monospaced))
                .foregroundColor(sec.color)
            context.draw(context.resolve(text), at: CGPoint(x: r.midX, y: r.midY), anchor: .center)

            // Tiradores de tamaño en los bordes de la seleccionada
            if isSelected {
                let handleH = min(16, r.height - 4)
                let left = CGRect(x: r.minX + 3, y: r.midY - handleH / 2, width: 4, height: handleH)
                let right = CGRect(x: r.maxX - 7, y: r.midY - handleH / 2, width: 4, height: handleH)
                context.fill(Path(roundedRect: left, cornerRadius: 2), with: .color(PulsoTheme.amber))
                context.fill(Path(roundedRect: right, cornerRadius: 2), with: .color(PulsoTheme.amber))
            }
        }
    }

    // MARK: Gesto

    private func section(atX x: CGFloat, barWidth: CGFloat) -> SectionItem? {
        let sections = vm.currentSong.sections
        // Primero la seleccionada (está encima), luego el resto
        if let sel = sections.first(where: { $0.id == selectedId }),
           rect(for: sel, barWidth: barWidth, height: 26).insetBy(dx: -4, dy: 0).minX <= x,
           x <= rect(for: sel, barWidth: barWidth, height: 26).maxX + 4 {
            return sel
        }
        return sections.last { sec in
            let r = rect(for: sec, barWidth: barWidth, height: 26)
            return x >= r.minX && x <= r.maxX
        }
    }

    private func handleChanged(_ value: DragGesture.Value, barWidth: CGFloat) {
        if !gestureActive {
            // Inicio del toque: qué sección y qué parte (cuerpo o tirador)
            gestureActive = true
            didMove = false
            consumedByLongPress = false
            origin = section(atX: value.startLocation.x, barWidth: barWidth)
            mode = .move
            if let sec = origin, sec.id == selectedId {
                let r = rect(for: sec, barWidth: barWidth, height: 26)
                if value.startLocation.x - r.minX <= handleZone {
                    mode = .left
                } else if r.maxX - value.startLocation.x <= handleZone {
                    mode = .right
                }
            }
            // Pulsación larga sin mover: eliminar
            if let sec = origin {
                let work = DispatchWorkItem {
                    guard gestureActive, !didMove else { return }
                    consumedByLongPress = true
                    live = nil
                    pendingDeleteId = sec.id
                }
                longPressWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
            }
        }

        guard let sec = origin, !consumedByLongPress else { return }
        if abs(value.translation.width) > 4 && !didMove {
            didMove = true
            longPressWork?.cancel()
            selectedId = sec.id
        }
        guard didMove else { return }

        let delta = Int((value.translation.width / max(0.5, barWidth)).rounded())
        let end = sec.startBar + sec.lengthBars
        var edit = ArrangerLiveEdit(id: sec.id, startBar: sec.startBar, lengthBars: sec.lengthBars)
        switch mode {
        case .move:
            edit.startBar = max(1, sec.startBar + delta)
        case .left:
            edit.startBar = min(end - 1, max(1, sec.startBar + delta))
            edit.lengthBars = end - edit.startBar
        case .right:
            edit.lengthBars = max(1, sec.lengthBars + delta)
        }
        live = edit
    }

    private func handleEnded(_ value: DragGesture.Value) {
        longPressWork?.cancel()
        longPressWork = nil
        defer {
            gestureActive = false
            origin = nil
            didMove = false
            live = nil
        }
        if consumedByLongPress { return }

        guard let sec = origin else {
            // Toque fuera de las secciones: quitar la selección
            selectedId = nil
            return
        }
        if !didMove {
            // Toque: seleccionar y saltar a la sección
            selectedId = sec.id
            if let idx = vm.currentSong.sections.firstIndex(where: { $0.id == sec.id }) {
                vm.jumpToSection(index: idx)
            }
            return
        }
        if let edit = live, edit.id == sec.id {
            selectedId = vm.updateSectionBounds(id: sec.id, startBar: edit.startBar, lengthBars: edit.lengthBars)
        }
    }
}
