import Foundation
import AVFoundation
import Accelerate
import os

/// Candado por archivo para la conversión PCM: evita que la precarga y la carga activa
/// escriban el mismo `.caf.tmp` a la vez. Espera de forma asíncrona (no bloquea hilos del pool).
actor PCMConversionGate {
    static let shared = PCMConversionGate()
    private var busy: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func acquire(_ key: String) async {
        guard busy.contains(key) else {
            busy.insert(key)
            return
        }
        // La propiedad del candado se transfiere directamente en release()
        await withCheckedContinuation { waiters[key, default: []].append($0) }
    }

    func release(_ key: String) {
        if var queue = waiters[key], !queue.isEmpty {
            let next = queue.removeFirst()
            waiters[key] = queue.isEmpty ? nil : queue
            next.resume()
        } else {
            busy.remove(key)
        }
    }
}

/// Motor de audio multitrack sample-locked con pre-decodificación PCM (.caf) y mezcla SIMD (AVAudioSourceNode + vDSP)
@MainActor
final class MultitrackAudioEngine: ObservableObject {
    static let shared = MultitrackAudioEngine()

    static let sampleRate: Double = 44100.0

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var deck: MultitrackDeck?
    private var stemIds: [String] = []
    private var stemIndexById: [String: Int] = [:]
    private var stemMixState: [String: (gainDb: Float, muted: Bool, solo: Bool)] = [:]
    private var masterDbValue: Float = 0.0

    // Transposición: Signalsmith Stretch (misma librería que la web) procesando los stems melódicos dentro
    // del callback del deck. Se crea por canción con un par de canales por familia de stems presente.
    private var stretch: OpaquePointer?
    /// Latencia exacta informada por la librería (no hace falta medirla)
    private var stretchLatencyFrames: Int64 { Int64(pulso_stretch_latency(stretch)) }
    /// Grupo de transposición por stem: −1 = directo (click, guía, batería); 0…n−1 = par de canales
    private var pitchGroups: [Int] = []

    /// Ajuste fino manual de sincronía del tono en ms (positivo = melódicos antes). Se guarda en el dispositivo.
    /// Clave v2: el ajuste calibrado con el TimePitch de Apple no vale para Signalsmith.
    static let pitchSyncTrimKey = "pulso.pitchSyncTrimMs.v2"
    private(set) var pitchSyncTrimMs: Double = UserDefaults.standard.double(forKey: MultitrackAudioEngine.pitchSyncTrimKey)

    private var pitchSyncTrimFrames: Int64 { Int64((pitchSyncTrimMs / 1000.0 * Self.sampleRate).rounded()) }
    private var transposeSemitones: Int = 0
    private var pitchWasActive = false

    // Loop exacto pendiente (se reaplica al cargar una canción nueva)
    private var loopRegion: (start: Double, end: Double)?

    @Published var isPlaying: Bool = false
    @Published var hasLoadedTracks: Bool = false
    @Published var isPreparingAudio: Bool = false
    /// Avance 0…1 de la preparación PCM de la canción en carga
    @Published var preparingProgress: Double = 0
    @Published var waveformPeaks: [String: [Float]] = [:]

    /// Posición en segundos sin @Published para no invalidar SwiftUI en cada fotograma
    private(set) var currentSeconds: Double = 0.0

    var liveSeconds: Double {
        guard let deck = deck else { return currentSeconds }
        if isPlaying {
            let frames = deck.currentReadFrame()
            return min(songDuration, max(0.0, Double(frames) / Self.sampleRate))
        }
        return currentSeconds
    }

    func meterSnapshot() -> [String?: Float] {
        guard let deck = deck else { return [:] }
        return deck.consumePeaks(stemIds: stemIds)
    }

    var onSongDurationDetected: ((Double) -> Void)?
    private(set) var missingTracks: [String] = []
    private var songDuration: Double = 240.0
    private var loadRevision: UInt = 0
    private var endCheckTimer: Timer?

    private init() {
        setupAudioSession()
    }

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setPreferredSampleRate(Self.sampleRate)
            try session.setPreferredIOBufferDuration(0.01)
            try session.setActive(true)
        } catch {
            print("[PULSO AUDIO] Error configurando AVAudioSession: \(error)")
        }
    }

    /// Versión de la caché PCM: subirla obliga a reconvertir cuando cambia la forma de convertir
    /// (v2: conversión sin latencia explícita y stems mono duplicados en estéreo).
    nonisolated static let pcmCacheDirName = ".pulso_pcm_v2"
    private nonisolated static let legacyPcmCacheDirNames = [".pulso_pcm"]

    /// Carpeta de caché PCM de una canción; borra las cachés de versiones anteriores para no duplicar espacio
    nonisolated static func pcmCacheDirectory(for songDir: URL) -> URL {
        for legacy in legacyPcmCacheDirNames {
            let old = songDir.appendingPathComponent(legacy)
            if FileManager.default.fileExists(atPath: old.path) {
                try? FileManager.default.removeItem(at: old)
            }
        }
        return songDir.appendingPathComponent(pcmCacheDirName)
    }

    /// Conversión PCM protegida por el candado del archivo destino
    nonisolated static func convertGated(sourceURL: URL, cafURL: URL, peaksURL: URL) async -> [Float] {
        let key = cafURL.standardizedFileURL.path
        await PCMConversionGate.shared.acquire(key)
        let peaks = convertToUniformPCMIfNeeded(sourceURL: sourceURL, cafURL: cafURL, peaksURL: peaksURL)
        await PCMConversionGate.shared.release(key)
        return peaks
    }

    /// Pre-decodifica en segundo plano los stems descargados a .caf PCM uniforme (tipo shader cache).
    /// Va stem por stem para no competir con la UI ni con la carga activa en iPads antiguos,
    /// y se detiene entre stems si la tarea se cancela.
    nonisolated static func prewarmSongCache(folderName: String, stems: [StemItem]) async {
        guard let songDir = resolveSongDirectory(folderName: folderName) else { return }
        guard var remaining = try? FileManager.default.contentsOfDirectory(atPath: songDir.path) else { return }
        let pcmDir = Self.pcmCacheDirectory(for: songDir)
        try? FileManager.default.createDirectory(at: pcmDir, withIntermediateDirectories: true)

        for stem in stems {
            if Task.isCancelled { return }
            guard let url = findStemSourceURL(stem: stem, songDir: songDir, dirContents: &remaining) else { continue }
            let cafURL = pcmDir.appendingPathComponent("\(stem.id).caf")
            let peaksURL = pcmDir.appendingPathComponent("\(stem.id).peaks")
            _ = await convertGated(sourceURL: url, cafURL: cafURL, peaksURL: peaksURL)
        }
    }

    /// Prepara y conecta todas las pistas de audio de la canción desde almacenamiento local
    func loadSongTracks(folderName: String, stems: [StemItem], duration: Double) {
        stop()
        loadRevision &+= 1
        let revision = loadRevision

        teardownDeck()
        waveformPeaks.removeAll()
        stemIds = stems.map { $0.id }
        stemIndexById = Dictionary(uniqueKeysWithValues: stems.enumerated().map { ($0.element.id, $0.offset) })
        stemMixState.removeAll()
        for stem in stems {
            stemMixState[stem.id] = (stem.gainDb, stem.muted, stem.solo)
        }
        missingTracks = stems.map { $0.label }
        self.songDuration = duration
        self.currentSeconds = 0.0
        self.hasLoadedTracks = false

        guard let songDir = Self.resolveSongDirectory(folderName: folderName),
              var dirContents = try? FileManager.default.contentsOfDirectory(atPath: songDir.path) else {
            print("[PULSO AUDIO] Carpeta no encontrada para canción: \(folderName)")
            self.isPreparingAudio = false
            return
        }

        var resolvedPairs: [(index: Int, stem: StemItem, sourceURL: URL)] = []
        for (idx, stem) in stems.enumerated() {
            if let url = Self.findStemSourceURL(stem: stem, songDir: songDir, dirContents: &dirContents) {
                resolvedPairs.append((idx, stem, url))
            } else {
                print("[PULSO AUDIO] Archivo no encontrado para stem \(stem.label) (\(stem.id))")
            }
        }

        missingTracks = stems.filter { s in !resolvedPairs.contains(where: { $0.stem.id == s.id }) }.map { $0.label }
        guard !resolvedPairs.isEmpty else {
            self.isPreparingAudio = false
            return
        }

        let resolvedStemIds = resolvedPairs.map { $0.stem.id }
        self.stemIds = resolvedStemIds
        self.stemIndexById = Dictionary(uniqueKeysWithValues: resolvedStemIds.enumerated().map { ($0.element, $0.offset) })

        let pcmDir = Self.pcmCacheDirectory(for: songDir)
        try? FileManager.default.createDirectory(at: pcmDir, withIntermediateDirectories: true)
        self.preparingProgress = 0
        self.isPreparingAudio = true

        Task.detached(priority: .userInitiated) { [weak self] in
            var preparedMap: [Int: (stem: StemItem, url: URL, peaks: [Float])] = [:]

            await withTaskGroup(of: (Int, StemItem, URL?, [Float]).self) { group in
                for (seqIdx, pair) in resolvedPairs.enumerated() {
                    let cafURL = pcmDir.appendingPathComponent("\(pair.stem.id).caf")
                    let peaksURL = pcmDir.appendingPathComponent("\(pair.stem.id).peaks")
                    group.addTask {
                        let peaks = await Self.convertGated(
                            sourceURL: pair.sourceURL,
                            cafURL: cafURL,
                            peaksURL: peaksURL
                        )
                        let valid = FileManager.default.fileExists(atPath: cafURL.path) ? cafURL : nil
                        return (seqIdx, pair.stem, valid, peaks)
                    }
                }
                let totalToPrepare = Double(max(resolvedPairs.count, 1))
                var completed = 0
                for await (seqIdx, stem, cafURL, peaks) in group {
                    if let url = cafURL {
                        preparedMap[seqIdx] = (stem, url, peaks)
                    }
                    // Publicar onda y avance por stem: la vista se llena progresivamente en vez de quedar vacía
                    completed += 1
                    let progress = Double(completed) / totalToPrepare
                    await MainActor.run { [weak self] in
                        guard let self = self, self.loadRevision == revision else { return }
                        if !peaks.isEmpty { self.waveformPeaks[stem.id] = peaks }
                        self.preparingProgress = progress
                    }
                }
            }

            let orderedPrepared = resolvedPairs.indices.compactMap { preparedMap[$0] }
            var openFiles: [AVAudioFile] = []
            var loadedStems: [StemItem] = []
            var extractedPeaks: [String: [Float]] = [:]
            var maxFrames: AVAudioFramePosition = 0

            for item in orderedPrepared {
                if let af = try? AVAudioFile(forReading: item.url), af.length > 0 {
                    openFiles.append(af)
                    loadedStems.append(item.stem)
                    extractedPeaks[item.stem.id] = item.peaks
                    if af.length > maxFrames { maxFrames = af.length }
                }
            }

            // Diagnóstico de alineación: en una exportación multitrack todos los stems suelen medir igual.
            // Un stem más largo que la mayoría suele traer frames de cebado al inicio (p. ej. MP3 sin datos gapless).
            let lengths = openFiles.map { $0.length }
            if let typical = lengths.sorted().dropFirst(lengths.count / 2).first {
                for (idx, af) in openFiles.enumerated() where abs(af.length - typical) > 256 {
                    let diffMs = Double(af.length - typical) / Self.sampleRate * 1000
                    print("[PULSO PCM] Aviso: \(loadedStems[idx].label) mide \(af.length) frames (\(String(format: "%+.1f", diffMs)) ms frente a la mayoría)")
                }
            }

            guard !openFiles.isEmpty, maxFrames > 0 else {
                await MainActor.run { [weak self] in
                    guard let self = self, self.loadRevision == revision else { return }
                    self.isPreparingAudio = false
                    self.hasLoadedTracks = false
                }
                return
            }

            let detectedDuration = Double(maxFrames) / Self.sampleRate
            let newDeck = MultitrackDeck(files: openFiles, totalFrames: maxFrames)

            await MainActor.run { [weak self] in
                guard let self = self, self.loadRevision == revision else {
                    newDeck.shutdown()
                    return
                }
                let finalIds = loadedStems.map { $0.id }
                self.stemIds = finalIds
                self.stemIndexById = Dictionary(uniqueKeysWithValues: finalIds.enumerated().map { ($0.element, $0.offset) })
                self.attachDeck(newDeck, stems: loadedStems, detectedDuration: detectedDuration, peaks: extractedPeaks)
            }
        }
    }

    private func attachDeck(_ newDeck: MultitrackDeck, stems: [StemItem], detectedDuration: Double, peaks: [String: [Float]]) {
        self.deck = newDeck
        self.waveformPeaks = peaks
        self.songDuration = detectedDuration
        self.onSongDurationDetected?(detectedDuration)

        // Aplicar ganancias iniciales
        let anySolo = stems.contains(where: { $0.solo })
        for (idx, stem) in stems.enumerated() {
            let state = stemMixState[stem.id] ?? (stem.gainDb, stem.muted, stem.solo)
            let linear: Float = (state.muted || (anySolo && !state.solo)) ? 0.0 : pow(10.0, state.gainDb / 20.0)
            newDeck.setTargetGain(index: idx, linear: linear)
        }
        newDeck.setMasterGain(pow(10.0, masterDbValue / 20.0))

        // Transposición: click, guía y batería van directo; el resto se agrupa por familia (un par de
        // canales cada una) para que el algoritmo no procese una mezcla densa de todo junto
        let families = stems.map { Self.transposeFamily($0) }
        let present = Array(Set(families.compactMap { $0 })).sorted()
        pitchGroups = families.map { family in family.flatMap { present.firstIndex(of: $0) } ?? -1 }
        // El transpositor anterior ya no se usa: el motor está detenido (teardownDeck)
        if let old = stretch { pulso_stretch_destroy(old) }
        stretch = present.isEmpty ? nil : pulso_stretch_create(Self.sampleRate, Int32(present.count * 2))
        if stretch != nil {
            let names = present.map { Self.transposeFamilyNames[$0] }.joined(separator: ", ")
            print("[PULSO PITCH] Signalsmith Stretch: \(present.count) grupo(s) [\(names)], latencia \(stretchLatencyFrames) frames")
        }
        newDeck.setStretch(stretch, groups: pitchGroups, groupCount: present.count,
                           latency: stretchLatencyFrames, trim: pitchSyncTrimFrames)

        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 2) else {
            self.isPreparingAudio = false
            return
        }

        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            return newDeck.render(frameCount: frameCount, audioBufferList: audioBufferList)
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        self.sourceNode = node

        pitchWasActive = false
        applyTranspose()
        applyLoop()

        do {
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            self.hasLoadedTracks = true
            self.isPreparingAudio = false
            print("[PULSO AUDIO] Motor sample-locked listo: \(stems.count) stems PCM (\(String(format: "%.1f", detectedDuration))s)")
        } catch {
            print("[PULSO AUDIO] Error iniciando AVAudioEngine: \(error)")
            self.isPreparingAudio = false
        }
    }

    private func teardownDeck() {
        stopEndCheckTimer()
        if engine.isRunning {
            engine.stop()
        }
        if let node = sourceNode {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
            sourceNode = nil
        }
        deck?.shutdown()
        deck = nil
    }

    // MARK: - Transposición

    /// Cambia el tono de los stems melódicos conservando el tempo. Entre valores distintos de 0 el cambio
    /// es continuo; al activar o desactivar, el bus se realinea en el siguiente ciclo de audio.
    func setTranspose(semitones: Int) {
        transposeSemitones = max(-12, min(12, semitones))
        applyTranspose()
    }

    /// Ajuste fino de sincronía del tono (ms). Se aplica al instante, incluso con la canción sonando.
    func setPitchSyncTrim(ms: Double) {
        pitchSyncTrimMs = max(-60, min(60, ms))
        UserDefaults.standard.set(pitchSyncTrimMs, forKey: Self.pitchSyncTrimKey)
        deck?.setPitchTrim(pitchSyncTrimFrames)
    }

    private func applyTranspose() {
        guard let deck = deck else { return }
        let active = transposeSemitones != 0 && stretch != nil
        // El cambio entre tonos distintos de 0 es continuo; al activar, el deck pre-calcula la salida
        // (outputSeek) para que entre alineado y sin hueco
        pulso_stretch_set_semitones(stretch, Float(transposeSemitones))
        deck.setPitch(active: active)
        pitchWasActive = active
    }

    // MARK: - Loop exacto

    /// Define la región de loop en segundos (nil la quita). El deck vuelve al inicio a nivel de muestra.
    func setLoop(start: Double?, end: Double?) {
        if let s = start, let e = end, e > s {
            loopRegion = (s, e)
        } else {
            loopRegion = nil
        }
        applyLoop()
    }

    private func applyLoop() {
        guard let deck = deck else { return }
        if let region = loopRegion {
            deck.setLoop(
                startFrame: Int64((region.start * Self.sampleRate).rounded()),
                endFrame: Int64((region.end * Self.sampleRate).rounded())
            )
        } else {
            deck.setLoop(startFrame: nil, endFrame: nil)
        }
    }

    /// Mismo criterio que la versión web: click, metrónomo, guía, talkback y batería/percusión no se transponen
    nonisolated static func isTransposeExcluded(_ stem: StemItem) -> Bool {
        let category = stem.category.lowercased()
        if ["click", "guide", "drums", "perc", "percussion"].contains(category) { return true }
        let identity = "\(stem.id) \(stem.label) \(category)".lowercased()
        let pattern = "click|metr[oó]n|gu[ií]a|guide|talkback|drum|bater[ií]a|percusi[oó]n|kick|snare|overhead|platos?"
        return identity.range(of: pattern, options: .regularExpression) != nil
    }

    static let transposeFamilyNames = ["bajo", "voces", "teclados/pads", "guitarras", "otros"]

    /// Familia de transposición de un stem (nil = no se transpone). Separar familias evita que el algoritmo
    /// tenga que distinguir notas de instrumentos muy distintos mezclados, que es lo que empasta el sonido.
    nonisolated static func transposeFamily(_ stem: StemItem) -> Int? {
        if isTransposeExcluded(stem) { return nil }
        let identity = " \(stem.id) \(stem.label) \(stem.category) ".lowercased()
        func has(_ pattern: String) -> Bool { identity.range(of: pattern, options: .regularExpression) != nil }
        if has("\\bag\\b|\\beg\\b|guit|gtr") { return 3 }
        if has("bass|bajo|\\bsub\\b") { return 0 }
        if has("vox|\\bvoz|voces|vocal|bgv|coro|choir|\\balto\\b|soprano|tenor|\\blead\\b|\\blv\\b") { return 1 }
        if has("key|piano|rhodes|synth|sint|\\bpad|organ|[oó]rgano|teclado|wurli") { return 2 }
        return 4
    }

    // MARK: - Transporte

    /// Inicia reproducción 100% sample-locked de todos los stems simultáneamente
    func play() {
        guard hasLoadedTracks, let deck = deck else { return }

        do {
            if !engine.isRunning {
                try engine.start()
            }
            let startFrame = AVAudioFramePosition(round(currentSeconds * Self.sampleRate))
            deck.play(fromFrame: startFrame)
            self.isPlaying = true
            startEndCheckTimer()
        } catch {
            print("[PULSO AUDIO] Fallo al reproducir: \(error)")
        }
    }

    /// Pausa conservando la posición exacta de muestra
    func pause() {
        guard let deck = deck else { return }
        self.currentSeconds = self.liveSeconds
        deck.pause()
        self.isPlaying = false
        stopEndCheckTimer()
    }

    /// Detiene y rebobina a 0
    func stop() {
        stopEndCheckTimer()
        deck?.stop()
        self.isPlaying = false
        self.currentSeconds = 0.0
    }

    /// Salta instantáneamente a una posición en segundos manteniendo sincronización absoluta
    func seek(to seconds: Double) {
        let clamped = max(0.0, min(songDuration, seconds))
        self.currentSeconds = clamped
        guard let deck = deck else { return }

        let targetFrame = AVAudioFramePosition(round(clamped * Self.sampleRate))
        if isPlaying {
            deck.play(fromFrame: targetFrame)
        } else {
            deck.seekPaused(toFrame: targetFrame)
        }
    }

    // MARK: - Mezcla sin latencia

    func updateVolumeDirect(stemId: String, gainDb: Float, muted: Bool, solo: Bool, anySolo: Bool) {
        stemMixState[stemId] = (gainDb, muted, solo)
        guard let deck = deck, let idx = stemIndexById[stemId] else { return }
        let linear: Float = (muted || (anySolo && !solo)) ? 0.0 : pow(10.0, gainDb / 20.0)
        deck.setTargetGain(index: idx, linear: linear)
    }

    func updateVolume(stem: StemItem, soloActive: Bool) {
        updateVolumeDirect(stemId: stem.id, gainDb: stem.gainDb, muted: stem.muted, solo: stem.solo, anySolo: soloActive)
    }

    func setMasterDb(_ db: Float) {
        masterDbValue = db
        deck?.setMasterGain(pow(10.0, db / 20.0))
    }

    private func startEndCheckTimer() {
        stopEndCheckTimer()
        endCheckTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isPlaying else { return }
                if self.liveSeconds >= self.songDuration {
                    self.stop()
                }
            }
        }
    }

    private func stopEndCheckTimer() {
        endCheckTimer?.invalidate()
        endCheckTimer = nil
    }

    // MARK: - Resolución de archivos y pre-decodificación PCM

    private nonisolated static func resolveSongDirectory(folderName: String) -> URL? {
        let docDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let candidateDirs = [
            docDir.appendingPathComponent("Songs").appendingPathComponent(folderName),
            docDir.appendingPathComponent("Songs").appendingPathComponent(folderName.replacingOccurrences(of: " ", with: "_")),
            docDir.appendingPathComponent("Songs").appendingPathComponent(folderName.replacingOccurrences(of: "_", with: " "))
        ]
        return candidateDirs.first(where: { FileManager.default.fileExists(atPath: $0.path) })
    }

    private nonisolated static func findStemSourceURL(stem: StemItem, songDir: URL, dirContents: inout [String]) -> URL? {
        let audioExts = ["flac", "wav", "mp3", "m4a", "aac", "aiff"]
        var candidateFilenames: [String] = []
        let declared = [stem.filename, stem.original].compactMap { $0 }.filter { !$0.isEmpty }
        if !declared.isEmpty {
            candidateFilenames = declared
        } else {
            candidateFilenames.append("\(stem.label).wav")
            candidateFilenames.append("\(stem.label).mp3")
            candidateFilenames.append("\(stem.label).flac")
            candidateFilenames.append("\(stem.label).m4a")
            candidateFilenames.append("\(stem.id).wav")
            candidateFilenames.append("\(stem.id).mp3")
            let cat = stem.category.lowercased()
            let lab = stem.label.lowercased()
            if cat == "click" || lab.contains("click") {
                candidateFilenames += ["Click Track.wav", "Click Track.mp3", "Click.wav", "Click.mp3"]
            } else if cat == "drums" || lab.contains("drum") || lab.contains("bater") {
                candidateFilenames += ["Drums (Live).wav", "Drums (Live).mp3", "Drums.wav", "Drums.mp3", "Bateria.mp3"]
            } else if cat == "keys" || lab.contains("key") || lab.contains("teclado") {
                candidateFilenames += ["Keys 1.wav", "Keys 1.mp3", "Keys.wav", "Teclados 1.mp3"]
            } else if lab.contains("piano") {
                candidateFilenames += ["Piano.wav", "Piano.mp3"]
            } else if cat == "pad" || lab.contains("pad") || lab.contains("string") {
                candidateFilenames += ["Strings.wav", "Strings.mp3", "Pad.wav", "Pad.mp3"]
            } else if cat == "guitars" || lab.contains("eg") || lab.contains("guitar") {
                candidateFilenames += ["EG 1.wav", "EG 2.wav", "EG 1.mp3", "EG 2.mp3", "Electrica 1.mp3", "Electrica 2.mp3"]
            } else if cat == "bass" || lab.contains("bajo") {
                candidateFilenames += ["Bass.wav", "Bass.mp3", "Bajo.mp3"]
            } else if cat == "guide" || lab.contains("guia") || lab.contains("guía") {
                candidateFilenames += ["Guide.wav", "Guide.mp3"]
            }
        }

        for candidate in candidateFilenames {
            let lowerCand = candidate.lowercased()
            let basename = (lowerCand as NSString).lastPathComponent
            if let matched = dirContents.first(where: { $0.lowercased() == lowerCand }) ??
                dirContents.first(where: { ($0 as NSString).lastPathComponent.lowercased() == basename }) {
                dirContents.removeAll { $0 == matched }
                return songDir.appendingPathComponent(matched)
            }
        }

        if declared.isEmpty {
            let stemCat = stem.category.lowercased()
            let stemLab = stem.label.lowercased()
            if let matched = dirContents.first(where: { f in
                let nameNoExt = (f as NSString).deletingPathExtension.lowercased()
                let ext = (f as NSString).pathExtension.lowercased()
                return audioExts.contains(ext) && (nameNoExt.contains(stemCat) || nameNoExt.contains(stemLab))
            }) {
                dirContents.removeAll { $0 == matched }
                return songDir.appendingPathComponent(matched)
            }
        }
        return nil
    }

    /// Convierte el stem origen a PCM lineal uniforme (.caf 44.1kHz Int16) y extrae peaks de forma de onda en una sola pasada
    private nonisolated static func convertToUniformPCMIfNeeded(sourceURL: URL, cafURL: URL, peaksURL: URL, targetPoints: Int = 220) -> [Float] {
        let cafSize = (try? FileManager.default.attributesOfItem(atPath: cafURL.path)[.size] as? Int64) ?? 0
        if cafSize > 4096, let af = try? AVAudioFile(forReading: cafURL), af.length > 0 {
            if let data = try? Data(contentsOf: peaksURL),
               let cachedPeaks = try? JSONDecoder().decode([Float].self, from: data),
               !cachedPeaks.isEmpty {
                return cachedPeaks
            }
            let peaks = extractPeaksFast(from: af, targetPoints: targetPoints)
            if let encoded = try? JSONEncoder().encode(peaks) {
                try? encoded.write(to: peaksURL)
            }
            return peaks
        }

        guard let inFile = try? AVAudioFile(forReading: sourceURL) else { return [] }
        let inFormat = inFile.processingFormat
        guard let workFloatFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let converter = AVAudioConverter(from: inFormat, to: workFloatFormat) else {
            return []
        }
        // Conversión sin latencia: el frame k de salida corresponde al instante k del original
        // (evita que un stem con otra frecuencia de muestreo quede corrido respecto al resto)
        converter.primeMethod = .normal
        // Stem mono: duplicar en ambos canales en lugar de dejar el derecho en silencio
        if inFormat.channelCount == 1 {
            converter.channelMap = [0, 0]
        }
        print("[PULSO PCM] Convirtiendo \(sourceURL.lastPathComponent): \(Int(inFile.fileFormat.sampleRate)) Hz, \(inFormat.channelCount) canal(es), \(inFile.length) frames")

        let tmpURL = cafURL.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: tmpURL)

        let outSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        let inChunk: AVAudioFrameCount = 16384
        let outCapacity = AVAudioFrameCount(Double(inChunk) * (sampleRate / max(8000.0, inFormat.sampleRate)) + 1024)
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: inChunk),
              let outBuffer = AVAudioPCMBuffer(pcmFormat: workFloatFormat, frameCapacity: outCapacity) else {
            return []
        }

        // Acumulador de peaks durante la conversión (sin doble lectura de disco)
        let estimatedOutFrames = max(1, Int64(Double(inFile.length) * (sampleRate / max(8000.0, inFormat.sampleRate))))
        let framesPerBin = max(1, estimatedOutFrames / Int64(targetPoints))
        var peaks = Array<Float>(repeating: 0.0, count: targetPoints)
        var writtenFrames: Int64 = 0
        var inputDone = false

        // Scope dedicado para cerrar y hacer flush del header CAF antes de mover el archivo
        do {
            let outFile = try AVAudioFile(forWriting: tmpURL, settings: outSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
            while !inputDone {
                outBuffer.frameLength = 0
                var convError: NSError?
                let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
                    if inputDone {
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    do {
                        try inFile.read(into: inBuffer, frameCount: inChunk)
                        if inBuffer.frameLength == 0 {
                            inputDone = true
                            outStatus.pointee = .endOfStream
                            return nil
                        }
                        outStatus.pointee = .haveData
                        return inBuffer
                    } catch {
                        inputDone = true
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                }

                if status == .error { break }
                if outBuffer.frameLength > 0 {
                    try? outFile.write(from: outBuffer)
                    if let chData = outBuffer.floatChannelData {
                        let n = Int(outBuffer.frameLength)
                        let ptr = chData[0]
                        var offset = 0
                        while offset < n {
                            let binIdx = min(targetPoints - 1, Int((writtenFrames + Int64(offset)) / framesPerBin))
                            let binEnd = min(n, offset + Int(framesPerBin))
                            var segPeak: Float = 0
                            vDSP_maxmgv(ptr.advanced(by: offset), 1, &segPeak, vDSP_Length(binEnd - offset))
                            peaks[binIdx] = max(peaks[binIdx], min(1.0, segPeak * 1.6))
                            offset = binEnd
                        }
                    }
                    writtenFrames += Int64(outBuffer.frameLength)
                }
                if status == .endOfStream { break }
            }
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            return []
        }

        if writtenFrames > 0, FileManager.default.fileExists(atPath: tmpURL.path) {
            try? FileManager.default.removeItem(at: cafURL)
            try? FileManager.default.moveItem(at: tmpURL, to: cafURL)
        } else {
            try? FileManager.default.removeItem(at: tmpURL)
        }
        if let encoded = try? JSONEncoder().encode(peaks) {
            try? encoded.write(to: peaksURL)
        }
        return peaks
    }

    private nonisolated static func extractPeaksFast(from file: AVAudioFile, targetPoints: Int) -> [Float] {
        let totalFrames = file.length
        guard totalFrames > 0 else { return [] }
        let framesPerSegment = max(1, totalFrames / Int64(targetPoints))
        let chunkSize = AVAudioFrameCount(min(framesPerSegment, 1024))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunkSize) else { return [] }

        var peaks: [Float] = []
        peaks.reserveCapacity(targetPoints)
        for i in 0..<targetPoints {
            file.framePosition = min(max(0, totalFrames - Int64(chunkSize)), Int64(i) * framesPerSegment)
            do {
                try file.read(into: buffer, frameCount: chunkSize)
                if let ch = buffer.floatChannelData, buffer.frameLength > 0 {
                    var maxAmp: Float = 0
                    vDSP_maxmgv(ch[0], 1, &maxAmp, vDSP_Length(buffer.frameLength))
                    peaks.append(min(1.0, maxAmp * 1.6))
                } else {
                    peaks.append(0)
                }
            } catch {
                peaks.append(0)
            }
        }
        return peaks
    }
}

// MARK: - Ring Buffer Lock-Free Multitrack Deck (Cero Drift Entre Stems)

private final class MultitrackDeck: @unchecked Sendable {
    let stemCount: Int
    let totalFrames: Int64
    let ringCapacity: Int = 131_072 // ~2.97s @ 44.1kHz (potencia de 2)
    let ringMask: Int64 = 131_071

    private let files: [AVAudioFile]
    private let leftBuffers: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private let rightBuffers: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private let targetGains: UnsafeMutablePointer<Float>
    private let currentGains: UnsafeMutablePointer<Float>
    private let peakLevels: UnsafeMutablePointer<Float>
    private let masterGainPtr: UnsafeMutablePointer<Float>
    private let readCursor: UnsafeMutablePointer<Int64>
    private let writeCursor: UnsafeMutablePointer<Int64>
    private let playingFlag: UnsafeMutablePointer<Int32>
    private let seekingFlag: UnsafeMutablePointer<Int32>
    private let shutdownFlag: UnsafeMutablePointer<Int32>
    private let stateLockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private let peakLockPtr: UnsafeMutablePointer<os_unfair_lock_s>

    // Transposición: los stems melódicos se mezclan por familia (un par de canales cada una) y pasan por
    // Signalsmith Stretch dentro de este mismo callback; click, guía y batería van directo. La librería
    // informa su latencia exacta L: la entrada se lee desde r + L y su salida coincide con el frame r.
    /// Grupo por stem: −1 = directo; 0…n−1 = par de canales del transpositor
    private let pitchGroupOf: UnsafeMutablePointer<Int32>
    private let appliedGains: UnsafeMutablePointer<Float>
    private let pitchActive: UnsafeMutablePointer<Int32>
    private let pitchNeedsReset: UnsafeMutablePointer<Int32>
    private var stretch: OpaquePointer?
    /// Latencia exacta del transpositor (fija mientras exista el deck)
    private var stretchLatency: Int64 = 0
    /// Ajuste fino manual en frames (positivo = melódicos antes); puede cambiar en marcha
    private var pitchTrim: Int64 = 0
    /// Adelanto con que se lee el bus melódico (también lo usa el lector para no pisar datos)
    private var pitchLatency: Int64 { stretchLatency + max(0, pitchTrim) }
    // Buffers de trabajo por canal (se reservan en setStretch con el motor detenido; el hilo de audio
    // nunca reserva memoria). Canal 2g = izquierdo del grupo g, 2g+1 = derecho.
    private static let pitchScratchFrames = 16_384
    private static let pitchSliceFrames = 4_096
    private var pitchGroupCount = 0
    private var pitchInStorage: UnsafeMutablePointer<Float>?
    private var pitchOutStorage: UnsafeMutablePointer<Float>?
    private var pitchInPtrs: UnsafeMutablePointer<UnsafePointer<Float>?>?
    private var pitchOutPtrs: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>?

    // Loop exacto: los cursores del ring son una línea de tiempo "virtual" que crece siempre;
    // cada vez que el lector vuelve al inicio del loop registra un segmento (virtual → frame de canción).
    private var loopStartFrame: Int64 = -1   // protegido por stateLock
    private var loopEndFrame: Int64 = -1     // protegido por stateLock
    private var writeSongFrame: Int64 = 0    // solo cola del lector
    private static let maxSegments = 16
    private var segVirtual = [Int64](repeating: 0, count: MultitrackDeck.maxSegments) // protegido por stateLock
    private var segSong = [Int64](repeating: 0, count: MultitrackDeck.maxSegments)
    private var segCount = 1

    private let readerQueue = DispatchQueue(label: "pulso.pcm.reader", qos: .userInteractive)
    private var readerTimer: DispatchSourceTimer?
    private let readBuffer: AVAudioPCMBuffer
    private let readChunkSize: AVAudioFrameCount = 8192
    private let targetBufferFill: Int64 = 88_200 // 2.0 segundos adelantados

    init(files: [AVAudioFile], totalFrames: AVAudioFramePosition) {
        self.files = files
        self.stemCount = files.count
        self.totalFrames = totalFrames

        self.leftBuffers = .allocate(capacity: stemCount)
        self.rightBuffers = .allocate(capacity: stemCount)
        for i in 0..<stemCount {
            let lPtr = UnsafeMutablePointer<Float>.allocate(capacity: ringCapacity)
            let rPtr = UnsafeMutablePointer<Float>.allocate(capacity: ringCapacity)
            lPtr.initialize(repeating: 0, count: ringCapacity)
            rPtr.initialize(repeating: 0, count: ringCapacity)
            leftBuffers.advanced(by: i).initialize(to: lPtr)
            rightBuffers.advanced(by: i).initialize(to: rPtr)
        }

        self.targetGains = .allocate(capacity: stemCount)
        self.targetGains.initialize(repeating: 1.0, count: stemCount)
        self.currentGains = .allocate(capacity: stemCount)
        self.currentGains.initialize(repeating: 1.0, count: stemCount)
        self.peakLevels = .allocate(capacity: stemCount + 1)
        self.peakLevels.initialize(repeating: 0.0, count: stemCount + 1)

        self.masterGainPtr = .allocate(capacity: 1)
        self.masterGainPtr.initialize(to: 1.0)
        self.readCursor = .allocate(capacity: 1)
        self.readCursor.initialize(to: 0)
        self.writeCursor = .allocate(capacity: 1)
        self.writeCursor.initialize(to: 0)
        self.playingFlag = .allocate(capacity: 1)
        self.playingFlag.initialize(to: 0)
        self.seekingFlag = .allocate(capacity: 1)
        self.seekingFlag.initialize(to: 0)
        self.shutdownFlag = .allocate(capacity: 1)
        self.shutdownFlag.initialize(to: 0)
        self.stateLockPtr = .allocate(capacity: 1)
        self.stateLockPtr.initialize(to: os_unfair_lock_s())
        self.peakLockPtr = .allocate(capacity: 1)
        self.peakLockPtr.initialize(to: os_unfair_lock_s())
        self.pitchGroupOf = .allocate(capacity: max(1, stemCount))
        self.pitchGroupOf.initialize(repeating: -1, count: max(1, stemCount))
        self.appliedGains = .allocate(capacity: max(1, stemCount))
        self.appliedGains.initialize(repeating: 0, count: max(1, stemCount))
        self.pitchActive = .allocate(capacity: 1)
        self.pitchActive.initialize(to: 0)
        self.pitchNeedsReset = .allocate(capacity: 1)
        self.pitchNeedsReset.initialize(to: 1)

        let fmt = AVAudioFormat(standardFormatWithSampleRate: MultitrackAudioEngine.sampleRate, channels: 2)!
        self.readBuffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: readChunkSize)!

        startReaderLoop()
    }

    deinit {
        for i in 0..<stemCount {
            leftBuffers[i].deallocate()
            rightBuffers[i].deallocate()
        }
        leftBuffers.deallocate()
        rightBuffers.deallocate()
        targetGains.deallocate()
        currentGains.deallocate()
        peakLevels.deallocate()
        masterGainPtr.deallocate()
        readCursor.deallocate()
        writeCursor.deallocate()
        playingFlag.deallocate()
        seekingFlag.deallocate()
        shutdownFlag.deallocate()
        stateLockPtr.deallocate()
        peakLockPtr.deallocate()
        pitchGroupOf.deallocate()
        appliedGains.deallocate()
        pitchActive.deallocate()
        pitchNeedsReset.deallocate()
        releasePitchBuffers()
    }

    private func releasePitchBuffers() {
        pitchInStorage?.deallocate()
        pitchOutStorage?.deallocate()
        pitchInPtrs?.deallocate()
        pitchOutPtrs?.deallocate()
        pitchInStorage = nil
        pitchOutStorage = nil
        pitchInPtrs = nil
        pitchOutPtrs = nil
        pitchGroupCount = 0
    }

    /// Vincula el transpositor de esta canción y el grupo de cada stem (con el motor detenido, antes de
    /// conectar el nodo): aquí se reservan los buffers por canal para que el hilo de audio no reserve nada
    func setStretch(_ s: OpaquePointer?, groups: [Int], groupCount: Int, latency: Int64, trim: Int64) {
        releasePitchBuffers()
        stretch = s
        stretchLatency = max(0, latency)
        pitchTrim = trim
        for i in 0..<stemCount {
            pitchGroupOf[i] = Int32(i < groups.count ? groups[i] : -1)
        }
        if s != nil && groupCount > 0 {
            let channels = groupCount * 2
            let inStorage = UnsafeMutablePointer<Float>.allocate(capacity: channels * Self.pitchScratchFrames)
            inStorage.initialize(repeating: 0, count: channels * Self.pitchScratchFrames)
            let outStorage = UnsafeMutablePointer<Float>.allocate(capacity: channels * Self.pitchSliceFrames)
            outStorage.initialize(repeating: 0, count: channels * Self.pitchSliceFrames)
            let inPtrs = UnsafeMutablePointer<UnsafePointer<Float>?>.allocate(capacity: channels)
            let outPtrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: channels)
            for c in 0..<channels {
                inPtrs[c] = UnsafePointer(inStorage.advanced(by: c * Self.pitchScratchFrames))
                outPtrs[c] = outStorage.advanced(by: c * Self.pitchSliceFrames)
            }
            pitchInStorage = inStorage
            pitchOutStorage = outStorage
            pitchInPtrs = inPtrs
            pitchOutPtrs = outPtrs
            pitchGroupCount = groupCount
        }
        pitchNeedsReset.pointee = 1
    }

    /// Ajuste fino en marcha: el bus melódico se realinea (outputSeek) en el siguiente bloque
    func setPitchTrim(_ frames: Int64) {
        pitchTrim = frames
        pitchNeedsReset.pointee = 1
    }

    // MARK: Loop exacto

    /// Define (o quita, con nil) la región de loop en frames de canción. El cambio se aplica reescribiendo
    /// solo lo que el lector adelantó, así que no hay corte ni salto audible.
    func setLoop(startFrame: Int64?, endFrame: Int64?) {
        os_unfair_lock_lock(stateLockPtr)
        if let s = startFrame, let e = endFrame, s >= 0, e > s + 1024 {
            loopStartFrame = s
            loopEndFrame = min(e, totalFrames)
        } else {
            loopStartFrame = -1
            loopEndFrame = -1
        }
        os_unfair_lock_unlock(stateLockPtr)
        readerQueue.async { [weak self] in
            self?.rewindWriterForLoopChange()
        }
    }

    /// Frame de canción que corresponde a una posición virtual del ring (stateLock tomado)
    private func songFrameLocked(atVirtual v: Int64) -> Int64 {
        var k = segCount - 1
        while k > 0 && segVirtual[k] > v { k -= 1 }
        return segSong[k] + (v - segVirtual[k])
    }

    /// Registra un salto del lector (stateLock tomado); descarta segmentos ya reproducidos
    private func appendSegmentLocked(virtual v: Int64, song s: Int64) {
        let r = readCursor.pointee
        while segCount > 1 && segVirtual[1] <= r {
            for k in 0..<(segCount - 1) {
                segVirtual[k] = segVirtual[k + 1]
                segSong[k] = segSong[k + 1]
            }
            segCount -= 1
        }
        if segCount == Self.maxSegments {
            for k in 0..<(segCount - 1) {
                segVirtual[k] = segVirtual[k + 1]
                segSong[k] = segSong[k + 1]
            }
            segCount -= 1
        }
        segVirtual[segCount] = v
        segSong[segCount] = s
        segCount += 1
    }

    /// Recorta lo escrito por delante del punto seguro y continúa con la nueva regla de loop (cola del lector)
    private func rewindWriterForLoopChange() {
        guard shutdownFlag.pointee == 0, seekingFlag.pointee == 0 else { return }
        os_unfair_lock_lock(stateLockPtr)
        let r = readCursor.pointee
        let w = writeCursor.pointee
        let ls = loopStartFrame
        let le = loopEndFrame
        // Margen que el audio puede estar leyendo ya (buffer en curso + adelanto del bus melódico)
        var newW = r + 16_384 + pitchLatency
        guard newW < w else {
            os_unfair_lock_unlock(stateLockPtr)
            return
        }
        let rSong = songFrameLocked(atVirtual: r)
        let hasJumpAhead = (0..<segCount).contains { segVirtual[$0] > r && segVirtual[$0] <= newW }
        var newSong = songFrameLocked(atVirtual: newW)
        if !hasJumpAhead, ls >= 0, rSong < le, newSong >= le {
            // El final del loop cae dentro del margen: cortar justo ahí para que la vuelta sea exacta
            newW = r + (le - rSong)
            newSong = le
        }
        while segCount > 1 && segVirtual[segCount - 1] >= newW { segCount -= 1 }
        writeCursor.pointee = newW
        os_unfair_lock_unlock(stateLockPtr)

        writeSongFrame = newSong
        for file in files {
            file.framePosition = min(max(0, newSong), file.length)
        }
        fillRingBufferIfNeeded()
    }

    /// Activa/desactiva la transposición y define qué stems pasan por el bus de tono
    func setPitch(active: Bool) {
        // Al activar, pre-calcular la salida del transpositor para que entre alineado y sin hueco
        if active && pitchActive.pointee == 0 {
            pitchNeedsReset.pointee = 1
        }
        pitchActive.pointee = active ? 1 : 0
    }

    func shutdown() {
        os_unfair_lock_lock(stateLockPtr)
        shutdownFlag.pointee = 1
        playingFlag.pointee = 0
        os_unfair_lock_unlock(stateLockPtr)
        readerTimer?.cancel()
        readerTimer = nil
    }

    /// Posición actual en frames de canción (traduce la línea virtual del ring si hubo vueltas de loop)
    func currentReadFrame() -> Int64 {
        os_unfair_lock_lock(stateLockPtr)
        let r = readCursor.pointee
        let song = songFrameLocked(atVirtual: r)
        os_unfair_lock_unlock(stateLockPtr)
        return song
    }

    func setTargetGain(index: Int, linear: Float) {
        guard index >= 0 && index < stemCount else { return }
        targetGains[index] = linear
    }

    func setMasterGain(_ linear: Float) {
        masterGainPtr.pointee = linear
    }

    func consumePeaks(stemIds: [String]) -> [String?: Float] {
        var result: [String?: Float] = [:]
        os_unfair_lock_lock(peakLockPtr)
        for i in 0..<min(stemCount, stemIds.count) {
            result[stemIds[i]] = peakLevels[i]
            peakLevels[i] = 0.0
        }
        result[nil] = peakLevels[stemCount]
        peakLevels[stemCount] = 0.0
        os_unfair_lock_unlock(peakLockPtr)
        return result
    }

    func play(fromFrame frame: AVAudioFramePosition) {
        os_unfair_lock_lock(stateLockPtr)
        seekingFlag.pointee = 1
        playingFlag.pointee = 0
        os_unfair_lock_unlock(stateLockPtr)
        readerQueue.async { [weak self] in
            guard let self = self, self.shutdownFlag.pointee == 0 else { return }
            self.resetAndPrefill(atFrame: frame)
            os_unfair_lock_lock(self.stateLockPtr)
            self.seekingFlag.pointee = 0
            self.playingFlag.pointee = 1
            os_unfair_lock_unlock(self.stateLockPtr)
        }
    }

    func seekPaused(toFrame frame: AVAudioFramePosition) {
        os_unfair_lock_lock(stateLockPtr)
        seekingFlag.pointee = 1
        playingFlag.pointee = 0
        os_unfair_lock_unlock(stateLockPtr)
        readerQueue.async { [weak self] in
            guard let self = self, self.shutdownFlag.pointee == 0 else { return }
            self.resetAndPrefill(atFrame: frame)
            os_unfair_lock_lock(self.stateLockPtr)
            self.seekingFlag.pointee = 0
            os_unfair_lock_unlock(self.stateLockPtr)
        }
    }

    func pause() {
        os_unfair_lock_lock(stateLockPtr)
        playingFlag.pointee = 0
        os_unfair_lock_unlock(stateLockPtr)
    }

    func stop() {
        os_unfair_lock_lock(stateLockPtr)
        playingFlag.pointee = 0
        seekingFlag.pointee = 1
        os_unfair_lock_unlock(stateLockPtr)
        readerQueue.async { [weak self] in
            guard let self = self, self.shutdownFlag.pointee == 0 else { return }
            self.resetAndPrefill(atFrame: 0)
            os_unfair_lock_lock(self.stateLockPtr)
            self.seekingFlag.pointee = 0
            os_unfair_lock_unlock(self.stateLockPtr)
        }
    }

    private func startReaderLoop() {
        let timer = DispatchSource.makeTimerSource(queue: readerQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(25))
        timer.setEventHandler { [weak self] in
            guard let self = self, self.shutdownFlag.pointee == 0, self.seekingFlag.pointee == 0 else { return }
            self.fillRingBufferIfNeeded()
        }
        readerTimer = timer
        timer.resume()
    }

    private func resetAndPrefill(atFrame frame: Int64) {
        let clamped = max(0, min(totalFrames, frame))
        os_unfair_lock_lock(stateLockPtr)
        readCursor.pointee = clamped
        writeCursor.pointee = clamped
        segVirtual[0] = clamped
        segSong[0] = clamped
        segCount = 1
        os_unfair_lock_unlock(stateLockPtr)
        writeSongFrame = clamped
        for file in files {
            file.framePosition = min(clamped, file.length)
        }
        // El bus melódico se realinea en el próximo render
        pitchNeedsReset.pointee = 1
        // Pre-llenar ~0.74s antes de liberar el audio para arranque instantáneo sin huecos
        let prefillTarget = clamped + 32_768
        while writeCursor.pointee < prefillTarget && shutdownFlag.pointee == 0 {
            if !writeOneChunk() { break }
        }
    }

    private func fillRingBufferIfNeeded() {
        os_unfair_lock_lock(stateLockPtr)
        let r = readCursor.pointee
        os_unfair_lock_unlock(stateLockPtr)
        while (writeCursor.pointee - r) < targetBufferFill && shutdownFlag.pointee == 0 {
            if !writeOneChunk() { break }
        }
    }

    @discardableResult
    private func writeOneChunk() -> Bool {
        let w = writeCursor.pointee
        os_unfair_lock_lock(stateLockPtr)
        let ls = loopStartFrame
        let le = loopEndFrame
        os_unfair_lock_unlock(stateLockPtr)

        // Con loop activo y antes de su final, el límite de lectura es el final del loop
        let looping = ls >= 0 && le > ls && writeSongFrame <= le
        var limit = looping ? le : totalFrames
        if writeSongFrame >= limit {
            guard looping else { return false }
            // Vuelta exacta al inicio del loop: el ring sigue continuo, sin hueco
            writeSongFrame = ls
            for file in files {
                file.framePosition = min(ls, file.length)
            }
            os_unfair_lock_lock(stateLockPtr)
            appendSegmentLocked(virtual: w, song: ls)
            os_unfair_lock_unlock(stateLockPtr)
            limit = le
        }
        let remainingSong = limit - writeSongFrame
        guard remainingSong > 0 else { return false }
        let chunk = Int(min(Int64(readChunkSize), remainingSong))
        writeSongFrame += Int64(chunk)
        let startSlot = Int(w & ringMask)
        let firstPart = min(chunk, ringCapacity - startSlot)
        let secondPart = chunk - firstPart

        for i in 0..<stemCount {
            let file = files[i]
            let dstL = leftBuffers[i]
            let dstR = rightBuffers[i]
            let fileRemaining = file.length - file.framePosition

            if fileRemaining > 0 {
                let toRead = AVAudioFrameCount(min(Int64(chunk), fileRemaining))
                readBuffer.frameLength = 0
                try? file.read(into: readBuffer, frameCount: toRead)
                let readCount = Int(readBuffer.frameLength)
                if let ch = readBuffer.floatChannelData, readCount > 0 {
                    let srcL = ch[0]
                    let srcR = readBuffer.format.channelCount > 1 ? ch[1] : ch[0]
                    let f1 = min(readCount, firstPart)
                    dstL.advanced(by: startSlot).update(from: srcL, count: f1)
                    dstR.advanced(by: startSlot).update(from: srcR, count: f1)
                    if readCount > f1 {
                        let rem = readCount - f1
                        dstL.update(from: srcL.advanced(by: f1), count: rem)
                        dstR.update(from: srcR.advanced(by: f1), count: rem)
                    }
                    // Rellenar con silencio si este stem terminó antes que la canción
                    if readCount < chunk {
                        zeroRingRange(dstL: dstL, dstR: dstR, startSlot: Int((w + Int64(readCount)) & ringMask), count: chunk - readCount)
                    }
                } else {
                    zeroRingRange(dstL: dstL, dstR: dstR, startSlot: startSlot, count: chunk)
                }
            } else {
                zeroRingRange(dstL: dstL, dstR: dstR, startSlot: startSlot, count: chunk)
            }
            _ = secondPart
        }

        os_unfair_lock_lock(stateLockPtr)
        writeCursor.pointee = w + Int64(chunk)
        os_unfair_lock_unlock(stateLockPtr)
        return true
    }

    private func zeroRingRange(dstL: UnsafeMutablePointer<Float>, dstR: UnsafeMutablePointer<Float>, startSlot: Int, count: Int) {
        let f1 = min(count, ringCapacity - startSlot)
        vDSP_vclr(dstL.advanced(by: startSlot), 1, vDSP_Length(f1))
        vDSP_vclr(dstR.advanced(by: startSlot), 1, vDSP_Length(f1))
        let f2 = count - f1
        if f2 > 0 {
            vDSP_vclr(dstL, 1, vDSP_Length(f2))
            vDSP_vclr(dstR, 1, vDSP_Length(f2))
        }
    }

    /// Suma un stem desde el frame indicado del ring buffer con su ganancia aplicada (hilo de audio)
    @inline(__always)
    private func mixStem(_ i: Int, fromFrame frame: Int64, count: Int, dstL: UnsafeMutablePointer<Float>, dstR: UnsafeMutablePointer<Float>?, logPeaks: Bool) {
        let g = appliedGains[i]
        guard g > 0.0001 else { return }
        let startSlot = Int(frame & ringMask)
        let firstPart = min(count, ringCapacity - startSlot)
        let secondPart = count - firstPart
        var gainVar = g
        let sL = leftBuffers[i]
        let sR = rightBuffers[i]
        vDSP_vsma(sL.advanced(by: startSlot), 1, &gainVar, dstL, 1, dstL, 1, vDSP_Length(firstPart))
        if let dstR = dstR {
            vDSP_vsma(sR.advanced(by: startSlot), 1, &gainVar, dstR, 1, dstR, 1, vDSP_Length(firstPart))
        }
        if secondPart > 0 {
            vDSP_vsma(sL, 1, &gainVar, dstL.advanced(by: firstPart), 1, dstL.advanced(by: firstPart), 1, vDSP_Length(secondPart))
            if let dstR = dstR {
                vDSP_vsma(sR, 1, &gainVar, dstR.advanced(by: firstPart), 1, dstR.advanced(by: firstPart), 1, vDSP_Length(secondPart))
            }
        }
        if logPeaks {
            var p1: Float = 0, p2: Float = 0
            vDSP_maxmgv(sL.advanced(by: startSlot), 1, &p1, vDSP_Length(firstPart))
            if secondPart > 0 {
                vDSP_maxmgv(sL, 1, &p2, vDSP_Length(secondPart))
            }
            let stemPeak = max(p1, p2) * g
            if stemPeak > peakLevels[i] { peakLevels[i] = stemPeak }
        }
    }

    /// Mezcla `count` frames desde `frame` de cada stem melódico en el par de canales de su grupo.
    /// Frames negativos (antes del inicio de la canción) quedan en silencio.
    @inline(__always)
    private func mixPitchedInput(fromFrame frame: Int64, count: Int, logPeaks: Bool) {
        guard let storage = pitchInStorage else { return }
        let channels = pitchGroupCount * 2
        for c in 0..<channels {
            vDSP_vclr(storage.advanced(by: c * Self.pitchScratchFrames), 1, vDSP_Length(count))
        }
        let skip = frame < 0 ? Int(min(Int64(count), -frame)) : 0
        guard skip < count else { return }
        for i in 0..<stemCount {
            let g = Int(pitchGroupOf[i])
            guard g >= 0 && g < pitchGroupCount else { continue }
            let dstL = storage.advanced(by: (2 * g) * Self.pitchScratchFrames + skip)
            let dstR = storage.advanced(by: (2 * g + 1) * Self.pitchScratchFrames + skip)
            mixStem(i, fromFrame: frame + Int64(skip), count: count - skip, dstL: dstL, dstR: dstR, logPeaks: logPeaks)
        }
    }

    /// Bus melódico transpuesto: entrada desde r + adelanto, salida alineada con el frame r (hilo de audio)
    private func renderPitchedBus(r: Int64, w: Int64, count: Int, outL: UnsafeMutablePointer<Float>,
                                  outR: UnsafeMutablePointer<Float>?, logPeaks: Bool) {
        guard let stretch = stretch, let inPtrs = pitchInPtrs, let outPtrs = pitchOutPtrs,
              let outStorage = pitchOutStorage, pitchGroupCount > 0 else { return }
        let latency = stretchLatency
        let readAhead = max(0, latency + pitchTrim)
        let latencyFrames = Int(latency)
        // Hacen falta datos escritos hasta r + adelanto + count; si no (final de canción), silencio y
        // realinear cuando vuelvan a estar
        guard latencyFrames <= Self.pitchScratchFrames, w - (r + readAhead) >= Int64(count) else {
            pitchNeedsReset.pointee = 1
            return
        }

        if pitchNeedsReset.pointee == 1 {
            // Pre-calcular la salida con la entrada previa [r + adelanto − L, r + adelanto): así el primer
            // bloque transpuesto ya sale alineado con r, sin hueco ni rampa
            mixPitchedInput(fromFrame: r + readAhead - latency, count: latencyFrames, logPeaks: false)
            pulso_stretch_output_seek(stretch, inPtrs, Int32(latencyFrames))
            pitchNeedsReset.pointee = 0
        }

        var done = 0
        while done < count {
            let n = min(Self.pitchSliceFrames, count - done)
            mixPitchedInput(fromFrame: r + readAhead + Int64(done), count: n, logPeaks: logPeaks)
            pulso_stretch_process(stretch, inPtrs, outPtrs, Int32(n))
            // Sumar la salida de cada grupo al bus estéreo
            for g in 0..<pitchGroupCount {
                let gL = outStorage.advanced(by: (2 * g) * Self.pitchSliceFrames)
                let gR = outStorage.advanced(by: (2 * g + 1) * Self.pitchSliceFrames)
                vDSP_vadd(gL, 1, outL.advanced(by: done), 1, outL.advanced(by: done), 1, vDSP_Length(n))
                if let outR = outR {
                    vDSP_vadd(gR, 1, outR.advanced(by: done), 1, outR.advanced(by: done), 1, vDSP_Length(n))
                }
            }
            done += n
        }
    }

    /// Protección contra saturación: sin efecto por debajo de −1 dBFS; por encima, curva suave hasta 1.0
    /// (evita el recorte duro que suena "a bocina rota" si la suma de stems pasa de 0 dBFS)
    @inline(__always)
    private func softClipIfNeeded(_ buffer: UnsafeMutablePointer<Float>, count: Int) {
        var peak: Float = 0
        vDSP_maxmgv(buffer, 1, &peak, vDSP_Length(count))
        guard peak > 0.89 else { return }
        let knee: Float = 0.89
        let range: Float = 1.0 - knee
        for i in 0..<count {
            let x = buffer[i]
            let a = abs(x)
            if a > knee {
                let shaped = knee + range * tanhf((a - knee) / range)
                buffer[i] = x < 0 ? -shaped : shaped
            }
        }
    }

    /// Callback de tiempo real: mezcla todos los stems en el mismo frame exacto usando vDSP SIMD
    func render(frameCount: AVAudioFrameCount, audioBufferList: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let count = Int(frameCount)
        let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
        guard let outL = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
        let outR = (abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil) ?? outL

        vDSP_vclr(outL, 1, vDSP_Length(count))
        if outR != outL {
            vDSP_vclr(outR, 1, vDSP_Length(count))
        }

        guard os_unfair_lock_trylock(stateLockPtr) else { return noErr }
        let isPlay = playingFlag.pointee == 1
        let isSeek = seekingFlag.pointee == 1
        let r = readCursor.pointee
        let w = writeCursor.pointee
        os_unfair_lock_unlock(stateLockPtr)

        guard isPlay, !isSeek, (w - r) >= Int64(count) else { return noErr }

        let canLogPeaks = os_unfair_lock_trylock(peakLockPtr)
        let dstR: UnsafeMutablePointer<Float>? = (outR != outL) ? outR : nil

        // Ganancias suavizadas una sola vez por ciclo (las usan ambos buses)
        for i in 0..<stemCount {
            let target = targetGains[i]
            let prev = currentGains[i]
            let g = prev + (target - prev) * 0.35
            currentGains[i] = abs(target - g) < 0.0001 ? target : g
            appliedGains[i] = g
        }

        let pitchOn = pitchActive.pointee == 1 && stretch != nil

        // Bus directo: todos los stems, o solo los excluidos de transposición (click, guía, batería)
        for i in 0..<stemCount {
            if pitchOn && pitchGroupOf[i] >= 0 { continue }
            mixStem(i, fromFrame: r, count: count, dstL: outL, dstR: dstR, logPeaks: canLogPeaks)
        }

        // Bus melódico transpuesto, sumado en el mismo bloque (sin nodos extra ni desfases entre nodos)
        if pitchOn {
            renderPitchedBus(r: r, w: w, count: count, outL: outL, outR: dstR, logPeaks: canLogPeaks)
        }

        var mGain = masterGainPtr.pointee
        if abs(mGain - 1.0) > 0.0001 {
            vDSP_vsmul(outL, 1, &mGain, outL, 1, vDSP_Length(count))
            if outR != outL {
                vDSP_vsmul(outR, 1, &mGain, outR, 1, vDSP_Length(count))
            }
        }

        if canLogPeaks {
            var mL: Float = 0, mR: Float = 0
            vDSP_maxmgv(outL, 1, &mL, vDSP_Length(count))
            if outR != outL {
                vDSP_maxmgv(outR, 1, &mR, vDSP_Length(count))
            }
            let mPeak = max(mL, mR)
            if mPeak > peakLevels[stemCount] { peakLevels[stemCount] = mPeak }
            os_unfair_lock_unlock(peakLockPtr)
        }

        softClipIfNeeded(outL, count: count)
        if outR != outL { softClipIfNeeded(outR, count: count) }

        os_unfair_lock_lock(stateLockPtr)
        if seekingFlag.pointee == 0 {
            readCursor.pointee = r + Int64(count)
        }
        os_unfair_lock_unlock(stateLockPtr)
        return noErr
    }
}
