import SwiftUI

/// Native iOS Show layout, adapted from the shared PULSO design language.
struct ModernShowView: View {
    @ObservedObject var vm: ShowViewModel
    @State private var showingPadDialog = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width > geometry.size.height && geometry.size.width >= 760 {
                landscapeShow(size: geometry.size)
            } else {
                portraitShow
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PulsoTheme.bg.ignoresSafeArea())
        .sheet(isPresented: $showingPadDialog) {
            padDialog
        }
    }

    private var portraitShow: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 18) {
                topNavSection
                heroCardSection
                arrangerCarouselSection
                if let next = vm.nextSong {
                    nextSongCard(next)
                }
                bottomBarSection
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: 960)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func landscapeShow(size: CGSize) -> some View {
        let sideWidth = min(max(size.width * 0.30, 230), 330)
        return HStack(spacing: 14) {
            VStack(spacing: 12) {
                landscapeHero
                    .frame(maxHeight: .infinity)
                landscapeSections
                landscapeControls
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            landscapeSetlist
                .frame(width: sideWidth)
                .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, size.width < 1000 ? 14 : 22)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    private var landscapeHero: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(PulsoTheme.amber).frame(width: 6, height: 6)
                        Text("EN VIVO · \(String(format: "%02d", vm.setlist.songs.isEmpty ? 0 : vm.setlist.currentIndex + 1)) DE \(String(format: "%02d", vm.setlist.songs.count))")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.5)
                            .foregroundColor(PulsoTheme.amber)
                    }
                    Text(vm.currentSong.title)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(PulsoTheme.textLight)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                    Text(vm.currentSong.artist)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(PulsoTheme.textDim)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button(action: { vm.showingTransposeDialog = true }) {
                    HStack(spacing: 6) {
                        Text(vm.displayKey)
                            .font(.system(size: 17, weight: .bold, design: .monospaced))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundColor(PulsoTheme.amber)
                    .padding(.horizontal, 16)
                    .frame(minWidth: 78, minHeight: 60)
                    .background(Color(hex: 0x183A32))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(PulsoTheme.amber.opacity(0.14), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .accessibilityLabel("Tonalidad \(vm.displayKey), cambiar tono")
                .overlay(alignment: .topTrailing) {
                    if vm.isTransposed {
                        Text("\(vm.transposeSemitones > 0 ? "+" : "")\(vm.transposeSemitones)")
                            .font(.system(size: 9, weight: .heavy, design: .monospaced))
                            .foregroundColor(PulsoTheme.onAmber)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .background(PulsoTheme.amber)
                            .clipShape(Capsule())
                            .offset(x: 5, y: -5)
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SECCIÓN ACTUAL")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.6)
                        .foregroundColor(PulsoTheme.textDim)
                    Text(currentSectionName)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(PulsoTheme.textLight)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("\(vm.currentSong.timeSignature) · \(Int(vm.currentSong.bpm)) BPM")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(PulsoTheme.textDim)
                }
                Spacer(minLength: 4)
                TimelineView(.animation(minimumInterval: 0.25, paused: !vm.isPlaying)) { _ in
                    HStack(spacing: 14) {
                        Text(String(format: "%02d", barsRemaining))
                            .font(.system(size: 40, weight: .bold, design: .monospaced))
                            .foregroundColor(PulsoTheme.amber)
                            .frame(minWidth: 62, alignment: .trailing)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("COMPASES")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.6)
                                .foregroundColor(PulsoTheme.textDim)
                            HStack(spacing: 6) {
                                Text("para \(nextSectionName)")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(PulsoTheme.textLight)
                                    .lineLimit(1)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(PulsoTheme.amber)
                            }
                            Text(vm.formattedSectionRemaining(at: vm.currentSeconds))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(PulsoTheme.amber)
                                .accessibilityLabel("Tiempo restante de sección")
                        }
                        .frame(minWidth: 92, alignment: .leading)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 74)
                    .background(PulsoTheme.raise.opacity(0.8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(PulsoTheme.line2.opacity(0.7), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }

            Spacer(minLength: 8)

            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !vm.isPlaying)) { _ in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(PulsoTheme.trackFaint)
                        Capsule()
                            .fill(PulsoTheme.amber)
                            .frame(width: max(0, min(geo.size.width, geo.size.width * playbackProgress)))
                    }
                }
            }
            .frame(height: 4)
        }
        .padding(18)
        .background(landscapeHeroBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(PulsoTheme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var landscapeSections: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            TimelineView(.animation(minimumInterval: 0.2, paused: !vm.isPlaying)) { _ in
                let liveIndex = vm.sectionIndex(at: vm.currentSeconds)
                    ?? (vm.isPlaying ? -1 : (vm.currentSong.sections.indices.contains(vm.activeSectionIndex) ? vm.activeSectionIndex : -1))
                let followingIndex = liveIndex + 1

                HStack(spacing: 8) {
                    ForEach(Array(vm.currentSong.sections.enumerated()), id: \.element.id) { index, section in
                        let isCurrent = index == liveIndex
                        let isNext = index == followingIndex
                        Button(action: { vm.jumpToSection(index: section.id) }) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 7) {
                                    Capsule()
                                        .fill(isCurrent ? PulsoTheme.amber : section.color)
                                        .frame(width: 3, height: 18)
                                    Text(section.name.capitalized)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(PulsoTheme.textLight)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }

                                Text(isCurrent ? "SONANDO" : (isNext ? "SIGUIENTE" : sectionBarRange(section)))
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .tracking(0.35)
                                    .foregroundColor(isCurrent ? PulsoTheme.amber : PulsoTheme.textDim)
                                    .lineLimit(1)

                                GeometryReader { geometry in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(PulsoTheme.trackFaint)
                                        if isCurrent {
                                            Capsule()
                                                .fill(PulsoTheme.amber)
                                                .frame(width: geometry.size.width * sectionProgress(section, at: vm.currentSeconds))
                                        }
                                    }
                                }
                                .frame(height: 2)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .frame(width: 112, height: 68)
                            .background(isCurrent ? Color(hex: 0x17342E) : PulsoTheme.panel)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(isCurrent ? PulsoTheme.amber.opacity(0.42) : PulsoTheme.line, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(height: 70)
    }

    private var landscapeHeroBackground: some View {
        GeometryReader { geometry in
            ZStack {
                PulsoTheme.panel
                if let url = vm.coverURL(for: vm.currentSong) {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .clipped()
                                .blur(radius: 3)
                                .overlay(Color(hex: 0x07100E, alpha: 0.58))
                                .transition(.opacity)
                        }
                    }
                    .id(url)
                }
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0x0B1010, alpha: 0.48), location: 0),
                        .init(color: Color(hex: 0x0B1010, alpha: 0.24), location: 0.5),
                        .init(color: Color(hex: 0x0B1010, alpha: 0.72), location: 1)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .clipped()
    }

    private func sectionBarRange(_ section: SectionItem) -> String {
        "\(String(format: "%02d", section.startBar))-\(String(format: "%02d", section.startBar + section.lengthBars - 1))"
    }

    private func sectionProgress(_ section: SectionItem, at seconds: Double) -> CGFloat {
        let signature = vm.currentSong.timeSignature.split(separator: "/")
        let beatsPerBar = max(1, Int(signature.first ?? "4") ?? 4)
        let beatUnit = max(1, Int(signature.last ?? "4") ?? 4)
        let secondsPerBar = (60 / max(1, vm.currentSong.bpm)) * 4 / Double(beatUnit) * Double(beatsPerBar)
        let start = Double(section.startBar - 1) * secondsPerBar
        let end = Double(section.startBar - 1 + section.lengthBars) * secondsPerBar
        guard end > start else { return 0 }
        return CGFloat(max(0, min(1, (seconds - start) / (end - start))))
    }

    private var landscapeControls: some View {
        HStack(spacing: 8) {
            Button(action: { showingPadDialog = true }) {
                Label("PAD · \(vm.padKey)", systemImage: "waveform")
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
                    .foregroundColor(vm.padActive ? PulsoTheme.onAmber : PulsoTheme.textLight)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(vm.padActive ? PulsoTheme.amber : PulsoTheme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            Button(action: { vm.mode = .edition }) {
                Label("MEZCLA", systemImage: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
                    .foregroundColor(PulsoTheme.textLight)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(PulsoTheme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            Button(action: { vm.toggleLoop() }) {
                Label("LOOP", systemImage: vm.loopSection ? "repeat.1" : "repeat")
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
                    .foregroundColor(vm.loopSection ? PulsoTheme.onAmber : PulsoTheme.textLight)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(vm.loopSection ? PulsoTheme.amber : PulsoTheme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            VStack(spacing: 1) {
                Text("MASTER")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(PulsoTheme.textDim)
                Slider(value: $vm.masterDb, in: -60...10)
                    .tint(PulsoTheme.amber)
                Text(String(format: "%.1f dB", vm.masterDb))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(PulsoTheme.textLight)
            }
            .frame(maxWidth: 120)
            .padding(.horizontal, 8)
            .frame(height: 46)
            .background(PulsoTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private var landscapeSetlist: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: { vm.showingSetlistSelectorModal = true }) {
                HStack(spacing: 6) {
                    Text(vm.setlist.name.uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.4)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(PulsoTheme.textDim)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(PulsoTheme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 5) {
                    if vm.setlist.songs.isEmpty {
                        Text("Elige una setlist para ver sus canciones.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(PulsoTheme.textDim)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 72)
                    } else {
                        ForEach(Array(vm.setlist.songs.enumerated()), id: \.element.id) { index, song in
                            let active = song.id == vm.currentSong.id
                            Button(action: { vm.loadSong(song) }) {
                                HStack(spacing: 9) {
                                    Text("\(index + 1)")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundColor(PulsoTheme.textDim)
                                        .frame(width: 16, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(song.title)
                                            .font(.system(size: 12, weight: active ? .bold : .medium))
                                            .foregroundColor(PulsoTheme.textLight)
                                            .lineLimit(1)
                                        Text("\(song.key) · \(Int(song.bpm)) BPM")
                                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                                            .foregroundColor(PulsoTheme.textDim)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    if active {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(PulsoTheme.amber)
                                    } else if vm.isSongDownloaded(song) {
                                        Image(systemName: "checkmark.circle")
                                            .font(.system(size: 10))
                                            .foregroundColor(PulsoTheme.green)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .frame(minHeight: 44)
                                .background(active ? PulsoTheme.amberDim : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 4)
            }

            if let next = vm.nextSong {
                Button(action: { vm.nextSongAction() }) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SIGUIENTE · \(next.transposeKey ?? next.key) / \(Int(next.bpm)) BPM")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundColor(PulsoTheme.amber)
                            .lineLimit(1)
                        Text(next.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(PulsoTheme.textLight)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(PulsoTheme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(PulsoTheme.bg)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(PulsoTheme.line, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var currentSectionName: String {
        guard vm.currentSong.sections.indices.contains(vm.activeSectionIndex) else { return "SONANDO" }
        return vm.currentSong.sections[vm.activeSectionIndex].name
    }

    private var barsRemaining: Int {
        guard vm.currentSong.sections.indices.contains(vm.activeSectionIndex) else { return 0 }
        let section = vm.currentSong.sections[vm.activeSectionIndex]
        return max(0, section.startBar + section.lengthBars - vm.currentBar)
    }

    private var nextSectionName: String {
        let nextIndex = vm.activeSectionIndex + 1
        guard vm.currentSong.sections.indices.contains(nextIndex) else { return "FIN" }
        return vm.currentSong.sections[nextIndex].name
    }

    private var playbackProgress: CGFloat {
        guard vm.currentSong.durationSeconds > 0 else { return 0 }
        return CGFloat(max(0, min(1, vm.currentSeconds / vm.currentSong.durationSeconds)))
    }

    // MARK: - 1. Top Nav (.mo-top-nav)

    private var topNavSection: some View {
        HStack(spacing: 12) {
            // Prev Button (.mo-nav-btn)
            Button(action: { vm.prevSongAction() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(PulsoTheme.textDim)
                    .frame(width: 36, height: 36)
                    .background(PulsoTheme.navBtnBg)
                    .cornerRadius(PulsoTheme.radSm)
            }

            // Center Pill (.mo-nav-center)
            Button(action: { vm.showingSetlistSelectorModal = true }) {
                HStack(spacing: 8) {
                    Text(vm.setlist.name)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(PulsoTheme.textLight)
                    Text("\(vm.setlist.currentIndex + 1)/\(vm.setlist.songs.count)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(PulsoTheme.amber)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(PulsoTheme.mut)
                }
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(PulsoTheme.navBtnBg)
                .cornerRadius(18)
            }

            // Next Button (.mo-nav-btn)
            Button(action: { vm.nextSongAction() }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(PulsoTheme.textDim)
                    .frame(width: 36, height: 36)
                    .background(PulsoTheme.navBtnBg)
                    .cornerRadius(PulsoTheme.radSm)
            }
        }
    }

    // MARK: - 2. Hero Card (.mo-hero-card)

    private var heroCardSection: some View {
        ZStack(alignment: .bottom) {
            // Card Content (.mo-hero-content)
            VStack(alignment: .leading, spacing: 0) {
                // Top Row (.mo-hc-top)
                HStack(alignment: .top) {
                    // Top Left (.mo-hc-top-left)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(vm.currentSong.title.uppercased())
                            .font(.system(size: 20, weight: .heavy))
                            .tracking(2.0)
                            .foregroundColor(PulsoTheme.textLight)
                            .lineLimit(1)

                        Text(vm.currentSong.artist.uppercased())
                            .font(.system(size: 12, weight: .bold))
                            .tracking(1.0)
                            .foregroundColor(PulsoTheme.textDim)
                            .lineLimit(1)

                        if !vm.isSongDownloaded(vm.currentSong) {
                            Button(action: {
                                vm.verifyAndDownloadStemsIfNeeded(for: vm.currentSong)
                            }) {
                                HStack(spacing: 5) {
                                    if let prog = vm.downloadProgress[vm.currentSong.id] {
                                        ProgressView().tint(PulsoTheme.amber).scaleEffect(0.6)
                                        Text("DESCARGANDO STEMS: \(Int(prog * 100))%")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    } else {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 10))
                                        Text("STEMS EN SERVIDOR (DESCARGAR)")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    }
                                }
                                .foregroundColor(PulsoTheme.amber)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(PulsoTheme.amber.opacity(0.15))
                                .cornerRadius(4)
                            }
                        }
                    }

                    Spacer()

                    // Top Right (.mo-hc-top-right)
                    VStack(alignment: .trailing, spacing: 8) {
                        // Key Button (.mo-hc-key)
                        Button(action: { vm.showingTransposeDialog = true }) {
                            Text(vm.displayKey)
                                .font(.system(size: 16, weight: .bold, design: .monospaced))
                                .minimumScaleFactor(0.7)
                                .lineLimit(1)
                                .foregroundColor(PulsoTheme.amber)
                                .frame(minWidth: 36, minHeight: 36)
                                .padding(.horizontal, vm.displayKey.count > 2 ? 4 : 0)
                                .background(vm.isTransposed ? PulsoTheme.amber.opacity(0.18) : PulsoTheme.well)
                                .overlay(
                                    RoundedRectangle(cornerRadius: PulsoTheme.radSm)
                                        .stroke(vm.isTransposed ? PulsoTheme.amber : PulsoTheme.border, lineWidth: 1)
                                )
                                .cornerRadius(PulsoTheme.radSm)
                                // Semitonos aplicados (p. ej. +2) en la esquina
                                .overlay(alignment: .topTrailing) {
                                    if vm.isTransposed {
                                        Text("\(vm.transposeSemitones > 0 ? "+" : "")\(vm.transposeSemitones)")
                                            .font(.system(size: 8, weight: .heavy, design: .monospaced))
                                            .foregroundColor(PulsoTheme.onAmber)
                                            .padding(.horizontal, 3)
                                            .background(PulsoTheme.amber)
                                            .cornerRadius(3)
                                            .offset(x: 6, y: -6)
                                    }
                                }
                        }

                        // Tempo (.mo-hc-tempo)
                        Text("\(Int(vm.currentSong.bpm)) BPM - \(vm.currentSong.timeSignature)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(PulsoTheme.textDim)
                    }
                }

                Spacer()

                // Bottom Row (.mo-hc-bottom)
                HStack(alignment: .bottom) {
                    // Bottom Left (.mo-hc-bottom-left)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SECCIÓN")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.0)
                            .foregroundColor(PulsoTheme.textDim)

                        let curSec = vm.currentSong.sections.indices.contains(vm.activeSectionIndex) ?
                            vm.currentSong.sections[vm.activeSectionIndex] : nil
                        Text(curSec?.name ?? "SONANDO")
                            .font(.system(size: 48, weight: .black))
                            .foregroundColor(PulsoTheme.textLight)
                            .lineLimit(1)

                        // "→ SIGUE VERSO" / "→ FIN", como la web
                        TimelineView(.animation(minimumInterval: 0.25, paused: !vm.isPlaying)) { _ in
                            Text(vm.nextSectionLabel(at: vm.currentSeconds))
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(PulsoTheme.textLight.opacity(0.8))
                    }

                    Spacer()

                    // Bottom Right (.mo-hc-bottom-right)
                    VStack(alignment: .trailing, spacing: 10) {
                        // Cuenta regresiva de la sección actual (al terminar, pasa a medir la siguiente)
                        TimelineView(.animation(minimumInterval: 0.25, paused: !vm.isPlaying)) { _ in
                            Text(vm.formattedSectionRemaining(at: vm.currentSeconds))
                        }
                            .font(.system(size: 48, weight: .black, design: .monospaced))
                            .foregroundColor(PulsoTheme.amber)
                            .lineLimit(1)

                        Text("RESTANTE")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.0)
                            .foregroundColor(PulsoTheme.textDim)

                        // Loop Button (.mo-hc-loop-btn)
                        Button(action: { vm.toggleLoop() }) {
                            HStack(spacing: 6) {
                                Image(systemName: "repeat")
                                    .font(.system(size: 11, weight: .bold))
                                Text("LOOP")
                                    .font(.system(size: 11, weight: .heavy))
                            }
                            .foregroundColor(vm.loopSection ? PulsoTheme.onAmber : PulsoTheme.teal)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(vm.loopSection ? PulsoTheme.amber : PulsoTheme.tealDim)
                            .overlay(
                                RoundedRectangle(cornerRadius: 20)
                                    .stroke(vm.loopSection ? Color.clear : PulsoTheme.teal.opacity(0.3), lineWidth: 1)
                            )
                            .cornerRadius(20)
                        }
                    }
                }
            }
            .padding(24)

            // Progress Track (.mo-hero-prog-track) aislado con TimelineView
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !vm.isPlaying)) { _ in
                GeometryReader { geo in
                    let pct = vm.currentSong.durationSeconds > 0 ?
                        CGFloat(vm.currentSeconds / vm.currentSong.durationSeconds) : 0
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(PulsoTheme.trackFaint)
                        Rectangle()
                            .fill(PulsoTheme.amber)
                            .frame(width: max(0, min(geo.size.width, geo.size.width * pct)))
                    }
                }
            }
            .frame(height: 4)
        }
        .frame(height: 280)
        .background(heroBackground)
        .overlay(
            RoundedRectangle(cornerRadius: PulsoTheme.radLg)
                .stroke(PulsoTheme.border, lineWidth: 1)
        )
        .cornerRadius(PulsoTheme.radLg)
    }

    /// Fondo del cuadro: portada de la canción con el velo de la web (oscuro en escenario, crema en claro)
    private var heroBackground: some View {
        ZStack {
            PulsoTheme.cardBg
            if let url = vm.coverURL(for: vm.currentSong) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .transition(.opacity)
                    } else {
                        Color.clear
                    }
                }
                .id(url)
            }
            if colorScheme == .light {
                // [data-theme="light"] .mo-hero-overlay
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0xFCFAF3, alpha: 0.79), location: 0.0),
                        .init(color: Color(hex: 0xFCFAF3, alpha: 0.55), location: 0.17),
                        .init(color: Color(hex: 0xFCFAF3, alpha: 0.24), location: 0.48),
                        .init(color: Color(hex: 0xFCFAF3, alpha: 0.65), location: 0.79),
                        .init(color: Color(hex: 0xFCFAF3, alpha: 0.86), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                // .mo-hero-overlay: 135°, rgba(20,20,20,.9) → rgba(40,25,10,.6) → rgba(20,20,20,.9)
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0x141414, alpha: 0.9), location: 0.0),
                        .init(color: Color(hex: 0x28190A, alpha: 0.6), location: 0.5),
                        .init(color: Color(hex: 0x141414, alpha: 0.9), location: 1.0)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .clipped()
    }

    // MARK: - 3. Arranger Carousel (.mo-arranger-carousel)

    private var arrangerCarouselSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(vm.currentSong.sections) { sec in
                    let isActive = vm.activeSectionIndex == sec.id
                    Button(action: { vm.jumpToSection(index: sec.id) }) {
                        VStack(alignment: .leading, spacing: 0) {
                            // Section Name (.mo-arr-top)
                            Text(sec.name)
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(isActive ? PulsoTheme.onAmber : PulsoTheme.textLight)

                            Spacer()

                            // Waveform Audio Bars (.mo-arr-wave)
                            ArrangerWaveformBars(isActive: isActive)

                            Spacer()

                            // Bar label
                            Text("C.\(sec.startBar)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(isActive ? PulsoTheme.onAmber.opacity(0.8) : PulsoTheme.textDim)

                            // Accent bottom line
                            Rectangle()
                                .fill(isActive ? PulsoTheme.onAmber : sec.color)
                                .frame(height: 3)
                                .padding(.top, 4)
                        }
                        .padding(10)
                        .frame(width: 100, height: 100)
                        .background(isActive ? PulsoTheme.amber : PulsoTheme.cardBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: PulsoTheme.radMd)
                                .stroke(isActive ? PulsoTheme.amber : PulsoTheme.border, lineWidth: 1)
                        )
                        .cornerRadius(PulsoTheme.radMd)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - 4. Next Song Card (.mo-next-card)

    private func nextSongCard(_ song: SongItem) -> some View {
        Button(action: { vm.nextSongAction() }) {
            HStack(spacing: 12) {
                // Next Left (.mo-next-left)
                HStack(spacing: 10) {
                    Text("SIGUIENTE")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1.0)
                        .foregroundColor(PulsoTheme.textDim)

                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(PulsoTheme.raise)
                        Image(systemName: "music.note")
                            .font(.system(size: 14))
                            .foregroundColor(PulsoTheme.amber)
                    }
                    .frame(width: 32, height: 32)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(PulsoTheme.textLight)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(PulsoTheme.textDim)
                            .lineLimit(1)
                    }
                }

                Spacer()

                // Next Right (.mo-next-right)
                HStack(spacing: 8) {
                    Text(song.transposeKey.map { MusicalKey.root(of: $0) + (MusicalKey.isMinor(song.key) ? "m" : "") } ?? song.key)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(PulsoTheme.amber)
                    Text("›")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(PulsoTheme.textDim)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(PulsoTheme.cardBg)
            .overlay(
                RoundedRectangle(cornerRadius: PulsoTheme.radMd)
                    .stroke(PulsoTheme.border, lineWidth: 1)
            )
            .cornerRadius(PulsoTheme.radMd)
        }
    }

    // MARK: - 5. Bottom Bar (.mo-bottom-bar)

    private var bottomBarSection: some View {
        HStack(spacing: 16) {
            // Pad Button (.mo-pad-btn)
            Button(action: { showingPadDialog = true }) {
                HStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 13))
                        .foregroundColor(PulsoTheme.amber)

                    Text("PAD · \(vm.padKey)")
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .foregroundColor(PulsoTheme.textLight)

                    // LED (.mo-pad-led)
                    Circle()
                        .fill(vm.padActive ? PulsoTheme.green : PulsoTheme.dim)
                        .frame(width: 8, height: 8)
                        .shadow(color: vm.padActive ? PulsoTheme.green : Color.clear, radius: 4)
                }
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(PulsoTheme.navBtnBg)
                .overlay(
                    RoundedRectangle(cornerRadius: PulsoTheme.radSm)
                        .stroke(PulsoTheme.border, lineWidth: 1)
                )
                .cornerRadius(PulsoTheme.radSm)
            }

            Spacer()

            // Master Control (.mo-master-ctrl)
            HStack(spacing: 12) {
                Text("MASTER")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1.0)
                    .foregroundColor(PulsoTheme.textDim)

                Slider(value: $vm.masterDb, in: -60...10)
                    .tint(PulsoTheme.amber)
                    .frame(width: 160)

                Text(String(format: "%.1f dB", vm.masterDb))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(PulsoTheme.textLight)
                    .frame(width: 55, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(PulsoTheme.cardBg)
        .overlay(
            RoundedRectangle(cornerRadius: PulsoTheme.radMd)
                .stroke(PulsoTheme.border, lineWidth: 1)
        )
        .cornerRadius(PulsoTheme.radMd)
    }

    // MARK: - Modals (Pad)

    private var padDialog: some View {
        VStack(spacing: 16) {
            Text("TONALIDAD DEL PAD")
                .font(.system(size: 16, weight: .black))
                .foregroundColor(PulsoTheme.textLight)

            let notes = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "Bb", "B"]
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(notes, id: \.self) { note in
                    let isSel = vm.padKey == note
                    Button(action: {
                        vm.padKey = note
                    }) {
                        Text(note)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundColor(isSel ? PulsoTheme.onAmber : PulsoTheme.textLight)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(isSel ? PulsoTheme.amber : PulsoTheme.panel)
                            .cornerRadius(PulsoTheme.radSm)
                    }
                }
            }

            Button(action: {
                vm.togglePad()
                showingPadDialog = false
            }) {
                Text(vm.padActive ? "APAGAR PAD" : "ENCENDER PAD")
                    .font(.system(size: 13, weight: .black))
                    .foregroundColor(vm.padActive ? .white : PulsoTheme.onAmber)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(vm.padActive ? PulsoTheme.red : PulsoTheme.amber)
                    .cornerRadius(PulsoTheme.radSm)
            }
        }
        .padding(24)
        .background(PulsoTheme.cardBg.ignoresSafeArea())
    }

    private func formatCountdown(_ sec: Double) -> String {
        let s = Int(max(0, sec))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Arranger Waveform Audio Bars (.mo-arr-wave)

struct ArrangerWaveformBars: View {
    let isActive: Bool
    let heights: [CGFloat] = [10, 22, 14, 28, 16, 24, 18, 12]

    var body: some View {
        HStack(alignment: .bottom, spacing: 3.5) {
            ForEach(0..<heights.count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isActive ? PulsoTheme.onAmber.opacity(0.85) : PulsoTheme.textLight.opacity(0.85))
                    .frame(width: 3.5, height: heights[i])
            }
        }
        .frame(height: 30)
    }
}
