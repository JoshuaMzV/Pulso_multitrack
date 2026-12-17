import SwiftUI
import Combine
import CryptoKit

enum PulsoViewMode {
    case show
    case edition
}

enum ShowSubmode {
    case stage // Modern hero & arranger (Image 1)
    case mixer // Stems mixer console (Image 2)
}

enum UserRole: String {
    case admin = "ADMIN"
    case leader = "LÍDER"
    case subleader = "SUBLÍDER"
    case musician = "MÚSICO"
    case guest = "INVITADO"

    static func from(backendRole: String) -> UserRole {
        switch backendRole.lowercased() {
        case "admin": return .admin
        case "director", "lider", "líder": return .leader
        case "subleader", "sublider", "sublíder": return .subleader
        case "user", "miembro", "musico", "músico": return .musician
        default: return .guest
        }
    }
}

struct UserProfile {
    var username: String
    var role: UserRole
    var avatar: String
    /// Grupo / equipo de alabanza al que pertenece
    var groupName: String? = nil

    /// Admin, líder o sublíder: crean y editan setlists del equipo
    var canManageTeamSetlists: Bool { role == .admin || role == .leader || role == .subleader }

    init(username: String, role: UserRole, avatar: String, groupName: String? = nil) {
        self.username = username
        self.role = role
        self.avatar = avatar
        self.groupName = groupName
    }

    init(server: ServerUser) {
        self.init(username: server.username, role: server.userRole, avatar: server.avatar, groupName: server.group_name)
    }

    static let `default` = UserProfile(username: "admin_josh", role: .admin, avatar: "AD")
}

final class MusicalPosition: ObservableObject {
    @Published private(set) var beatIndex = 0
    @Published var beatsPerBar = 4
    var bar: Int { beatIndex / beatsPerBar + 1 }
    var beat: Int { beatIndex % beatsPerBar + 1 }

    func update(_ index: Int) {
        if beatIndex != index { beatIndex = index }
    }
}

@MainActor
final class ShowViewModel: ObservableObject {
    // Mode
    @Published var mode: PulsoViewMode = .show
    @Published var showSubmode: ShowSubmode = .stage

    // Authentication State & Modal
    @Published var currentUser: UserProfile = .default
    @Published var isLoggedIn: Bool = true
    @Published var showingAuthModal: Bool = false
    @Published var showingUserDropdown: Bool = false
    /// Tema: oscuro (escenario) o claro (ensayos, paleta de la web). Se recuerda en el dispositivo.
    @Published var isDarkMode: Bool = UserDefaults.standard.object(forKey: "pulso.darkMode") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isDarkMode, forKey: "pulso.darkMode") }
    }
    /// PAN Split: Click y Guía solo a la derecha (R), música solo a la izquierda (L)
    @Published var isPanSplitEnabled: Bool = MultitrackAudioEngine.shared.panSplitEnabled {
        didSet { MultitrackAudioEngine.shared.setPanSplit(isPanSplitEnabled) }
    }

    // Dialogs & Modals
    @Published var showingAddSongModal: Bool = false
    @Published var showingCloudCatalogModal: Bool = false
    @Published var showingArrangerPanel: Bool = false
    @Published var showingTransposeDialog: Bool = false
    @Published var showingSetlistSelectorModal: Bool = false
    @Published var showingLocalFilePicker: Bool = false
    @Published var showingUploadSongWizard: Bool = false
    @Published var showingWipeModal: Bool = false

    // Setlists del Servidor
    @Published var availableSetlists: [SetlistItem] = []
    @Published var isLoadingSetlists: Bool = false
    @Published var isSavingSetlist: Bool = false
    @Published var setlistSavedSuccess: Bool = false
    /// Aviso tras guardar (p. ej. setlists del equipo que un miembro no puede modificar)
    @Published var setlistNotice: String?

    // Cloud Catalog & Downloads
    @Published var cloudCatalog: [CloudSong] = []
    @Published var isLoadingCatalog: Bool = false
    @Published var isDownloadingSong: Bool = false
    @Published var downloadProgress: [String: Double] = [:]
    @Published var downloadedSongIds: Set<String> = []

    // Setlist & Song
    // Arranca sin setlist: cada usuario elige una de las suyas (nada de setlists de ejemplo o de otra cuenta)
    @Published var setlist: SetlistItem = MockSongData.emptySetlist
    @Published var currentSong: SongItem = MockSongData.emptySong
    @Published var nextSong: SongItem? = nil
    /// Hay una setlist real elegida (no el estado vacío inicial)
    var hasActiveSetlist: Bool { setlist.id != MockSongData.emptySetlistId }
    /// "Borrar descargas" en curso
    @Published var isWipingLocalData: Bool = false

    // Playback State (currentSeconds sin @Published para evitar re-render masivo en 60-120fps)
    @Published var isPlaying: Bool = false
    let musicalPosition = MusicalPosition()
    var currentBar: Int { musicalPosition.bar }
    @Published var activeSectionIndex: Int = 0
    @Published var loopSection: Bool = false
    private var fallbackSeconds: Double = 0.0


    var currentSeconds: Double {
        get {
            MultitrackAudioEngine.shared.hasLoadedTracks
                ? MultitrackAudioEngine.shared.liveSeconds
                : fallbackSeconds
        }
        set {
            fallbackSeconds = newValue
        }
    }

    // Master & Pad
    @Published var masterDb: Float = 0.0 {
        didSet {
            MultitrackAudioEngine.shared.setMasterDb(masterDb)
        }
    }
    @Published var padActive: Bool = false
    @Published var padKey: String = "Bb"
    /// Stem cuyo EQ se está editando ("master" para el master; nil = panel cerrado)
    @Published var eqEditingStemId: String?
    /// EQ del master: se guarda en el dispositivo (como la web lo guarda por salida de audio)
    @Published var masterEQ: EQSettings = ShowViewModel.loadMasterEQ()
    private static let masterEQKey = "pulso.masterEQ.v1"
    /// Ajuste fino de sincronía del tono en ms (positivo = melódicos antes)
    @Published var pitchSyncTrimMs: Double = MultitrackAudioEngine.shared.pitchSyncTrimMs

    // Stems for active song
    @Published var stems: [StemItem] = []
    @Published var selectedTrackId: String = "guide"

    // Server Configuration
    @Published var serverURL: String = BackendAPIService.shared.baseURL {
        didSet {
            BackendAPIService.shared.baseURL = serverURL
        }
    }

    // Timer for simulation / playhead if no audio hardware connected yet
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var prewarmTask: Task<Void, Never>?

    /// Precarga PCM de las canciones descargadas del setlist (empezando por las siguientes a la activa),
    /// una a la vez y con prioridad baja. Se cancela al cambiar de canción para no robar CPU a la carga activa.
    func schedulePrewarm() {
        prewarmTask?.cancel()
        let songs = setlist.songs
        guard let currentIdx = songs.firstIndex(where: { $0.id == currentSong.id }), songs.count > 1 else { return }
        let ordered = (1..<songs.count).map { songs[(currentIdx + $0) % songs.count] }
        let targets = ordered
            .filter { isSongDownloaded($0) }
            .map { (folder: $0.folderName, stems: $0.stems) }
        guard !targets.isEmpty else { return }

        prewarmTask = Task.detached(priority: .utility) {
            for target in targets {
                if Task.isCancelled { return }
                await MultitrackAudioEngine.prewarmSongCache(folderName: target.folder, stems: target.stems)
            }
        }
    }

    private var beatDuration: Double {
        let unit = Int(currentSong.timeSignature.split(separator: "/").last ?? "4") ?? 4
        return 60 / max(1, currentSong.bpm) * 4 / Double(max(1, unit))
    }
    private var barDuration: Double { beatDuration * Double(musicalPosition.beatsPerBar) }
    var timelineBarSpan: Double { max(0.001, currentSong.durationSeconds / barDuration) }
    @Published var transportMessage: String?

    func isSongDownloaded(_ song: SongItem) -> Bool {
        downloadedSongIds.contains(song.id)
    }

    func refreshDownloadedSongsCache() {
        var ids = Set<String>()
        // La canción activa cuenta como descargada si el motor ya la cargó o si sus stems están en disco
        // (la carga del motor es asíncrona: hasLoadedTracks llega tarde y no debe ocultar el estado real).
        if MultitrackAudioEngine.shared.hasLoadedTracks || currentSong.isDownloadedLocally {
            ids.insert(currentSong.id)
        }
        for s in setlist.songs where s.id != currentSong.id && s.isDownloadedLocally {
            ids.insert(s.id)
        }
        if ids != downloadedSongIds {
            downloadedSongIds = ids
        }
    }

    func formattedPlaybackTime(at seconds: Double) -> String {
        let s = Int(max(0, seconds))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    var formattedPlaybackTime: String {
        formattedPlaybackTime(at: currentSeconds)
    }

    var formattedTotalDuration: String {
        let s = Int(max(0, currentSong.durationSeconds))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    // MARK: - Cuadro principal de Show

    /// Índice de la sección que suena en `seconds` (nil = fuera de todas las secciones)
    func sectionIndex(at seconds: Double) -> Int? {
        let bar = Int(max(0, seconds) / max(0.001, barDuration)) + 1
        return currentSong.sections.lastIndex { bar >= $0.startBar && bar < $0.startBar + $0.lengthBars }
    }

    /// Cuenta regresiva de la sección actual, como la web: "0:11" para que termine el INTRO, luego la
    /// siguiente sección. Fuera de las secciones, lo que falta de canción.
    func formattedSectionRemaining(at seconds: Double) -> String {
        let remaining: Double
        if let idx = sectionIndex(at: seconds) {
            let sec = currentSong.sections[idx]
            let end = Double(sec.startBar - 1 + sec.lengthBars) * barDuration
            remaining = min(end, currentSong.durationSeconds) - seconds
        } else {
            remaining = currentSong.durationSeconds - seconds
        }
        let total = Int(max(0, remaining.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Texto de la sección siguiente ("→ SIGUE VERSO" / "→ FIN")
    func nextSectionLabel(at seconds: Double) -> String {
        guard let idx = sectionIndex(at: seconds) else { return "" }
        let next = idx + 1
        return currentSong.sections.indices.contains(next) ? "→ SIGUE \(currentSong.sections[next].name)" : "→ FIN"
    }

    /// URL de la portada (absoluta o relativa al servidor)
    func coverURL(for song: SongItem) -> URL? {
        guard let raw = song.coverUrl?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if let absolute = URL(string: raw), absolute.scheme != nil { return absolute }
        guard let base = URL(string: BackendAPIService.shared.baseURL) else { return nil }
        return URL(string: raw.replacingOccurrences(of: " ", with: "%20"), relativeTo: base)?.absoluteURL
    }

    var formattedRemainingTime: String {
        let rem = max(0, currentSong.durationSeconds - currentSeconds)
        let s = Int(rem)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    init() {
        // Sincronizar duración real detectada desde archivos de audio en disco
        MultitrackAudioEngine.shared.onSongDurationDetected = { [weak self] detectedDuration in
            guard let self = self else { return }
            self.currentSong.durationSeconds = detectedDuration
        }
        // Refrescar el estado de descarga cuando el motor termina (o falla) la carga asíncrona
        MultitrackAudioEngine.shared.$hasLoadedTracks
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] loaded in
                self?.refreshDownloadedSongsCache()
                // Con la canción activa ya sonando, preparar las demás en segundo plano y armar la siguiente
                if loaded {
                    self?.schedulePrewarm()
                    self?.armNextIfNeeded()
                }
            }
            .store(in: &cancellables)
        // Cambio de canción: traspaso automático hecho por el motor, o fin sin traspaso ("Con pausa")
        MultitrackAudioEngine.shared.onAutoAdvance = { [weak self] in
            self?.adoptAutoAdvancedSong()
        }
        MultitrackAudioEngine.shared.onSongEnded = { [weak self] in
            self?.handleSongEnded()
        }
        MultitrackAudioEngine.shared.setMasterEQ(masterEQ)
        // Las setlists se cargan cuando se confirma la sesión (dependen del usuario y su rol)
        self.checkSessionWithBackend()
    }

    func selectTrack(id: String) {
        selectedTrackId = id
    }

    func loadSong(_ song: SongItem, checkDownload: Bool = true) {
        let loadedSong = applySongState(song)
        self.currentSeconds = 0.0
        stopPositionTimer()
        musicalPosition.update(0)
        self.activeSectionIndex = 0
        self.isPlaying = false

        // Cargar pistas en el motor nativo multitrack (la precarga se pausa y se reanuda al terminar)
        prewarmTask?.cancel()
        // El tono guardado de la canción se aplica cuando el motor termina de cargarla
        MultitrackAudioEngine.shared.setTranspose(semitones: transposeSemitones)
        syncLoopRegion()
        MultitrackAudioEngine.shared.loadSongTracks(
            folderName: loadedSong.folderName,
            stems: loadedSong.stems,
            duration: loadedSong.durationSeconds,
            eq: loadedSong.eqByStem
        )
        loadSongDownloadCheck(loadedSong, checkDownload: checkDownload)
    }

    /// Estado de UI de una canción (secciones, stems, tono, posición en el setlist), sin tocar el audio.
    /// Lo usan la carga normal y la adopción tras un traspaso automático.
    @discardableResult
    private func applySongState(_ song: SongItem) -> SongItem {
        var loadedSong = song

        // Asegurar que las secciones y stems nunca estén vacíos
        if loadedSong.sections.isEmpty {
            let lowerTitle = loadedSong.title.lowercased()
            if lowerTitle.contains("danzare") || loadedSong.id.contains("danzare") {
                loadedSong.sections = MockSongData.danzareSections
                if loadedSong.stems.isEmpty { loadedSong.stems = MockSongData.danzareStems }
            } else if lowerTitle.contains("se oye") || loadedSong.id.contains("se_oye") {
                loadedSong.sections = MockSongData.seOyeSections
                if loadedSong.stems.isEmpty { loadedSong.stems = MockSongData.seOyeStems }
            } else {
                loadedSong.sections = [
                    SectionItem(id: 0, name: "INTRO", startBar: 1, lengthBars: 8, colorHex: "#3B82F6"),
                    SectionItem(id: 1, name: "VERSO", startBar: 9, lengthBars: 8, colorHex: "#14B8A6"),
                    SectionItem(id: 2, name: "CORO", startBar: 17, lengthBars: 8, colorHex: "#EF4444"),
                    SectionItem(id: 3, name: "PUENTE", startBar: 25, lengthBars: 8, colorHex: "#8B5CF6"),
                    SectionItem(id: 4, name: "FINAL", startBar: 33, lengthBars: 8, colorHex: "#6B7280")
                ]
            }
        } else if loadedSong.stems.isEmpty {
            let lowerTitle = loadedSong.title.lowercased()
            if lowerTitle.contains("danzare") || loadedSong.id.contains("danzare") {
                loadedSong.stems = MockSongData.danzareStems
            } else if lowerTitle.contains("se oye") || loadedSong.id.contains("se_oye") {
                loadedSong.stems = MockSongData.seOyeStems
            }
        }

        if !loadedSong.sections.isEmpty {
            let sorted = loadedSong.sections.sorted { $0.startBar < $1.startBar }
            loadedSong.sections = sorted.enumerated().map { index, sec in
                SectionItem(id: index, name: sec.name, startBar: sec.startBar, lengthBars: sec.lengthBars, colorHex: sec.colorHex)
            }
        }

        musicalPosition.beatsPerBar = max(1, Int(loadedSong.timeSignature.split(separator: "/").first ?? "4") ?? 4)
        self.currentSong = loadedSong
        self.stems = loadedSong.stems
        self.padKey = loadedSong.transposeKey.map(MusicalKey.root(of:)) ?? MusicalKey.root(of: loadedSong.key)

        let idx = setlist.songs.firstIndex(where: { $0.id == loadedSong.id }) ?? 0
        setlist.currentIndex = idx
        if idx + 1 < setlist.songs.count {
            nextSong = setlist.songs[idx + 1]
        } else {
            nextSong = nil
        }
        return loadedSong
    }

    private func loadSongDownloadCheck(_ loadedSong: SongItem, checkDownload: Bool) {

        // Si la canción no tiene stems descargados localmente, descargarlos automáticamente.
        // Se decide por disco: hasLoadedTracks siempre es false aquí porque la carga del motor es asíncrona,
        // y usarlo provocaba una "re-descarga" fantasma (0→100%) y una segunda carga del motor.
        refreshDownloadedSongsCache()
        if checkDownload && !isSongDownloaded(loadedSong) {
            verifyAndDownloadStemsIfNeeded(for: loadedSong)
        }
    }

    // MARK: - Setlists del Servidor

    func loadSetlistsFromBackend() {
        isLoadingSetlists = true
        Task {
            do {
                let fetched = try await BackendAPIService.shared.fetchSetlists()
                self.availableSetlists = fetched
                self.isLoadingSetlists = false

                // Solo mantener la setlist si ya fue elegida manualmente en esta sesión; al iniciar queda vacía
                if let match = fetched.first(where: { $0.id == self.setlist.id }) {
                    let keepId = self.currentSong.id
                    self.setlist = match
                    if let song = match.songs.first(where: { $0.id == keepId }) ?? match.songs.first {
                        self.loadSong(song)
                    }
                } else {
                    self.clearActiveSetlist()
                }
            } catch {
                print("[PULSO SETLISTS] Error cargando setlists: \(error)")
                self.isLoadingSetlists = false
            }
        }
    }

    func switchSetlist(to newSetlist: SetlistItem) {
        openSetlist(newSetlist)
        self.showingSetlistSelectorModal = false
    }

    /// Abre una setlist y la recuerda para este usuario en este dispositivo
    private func openSetlist(_ newSetlist: SetlistItem) {
        if newSetlist.songs.isEmpty {
            clearActiveSetlist()
        }
        self.setlist = newSetlist
        rememberedSetlistId = newSetlist.id
        if let first = newSetlist.songs.first {
            self.loadSong(first)
        }
    }

    private var rememberedSetlistKey: String { "pulso.lastSetlist.\(currentUser.username)" }

    /// Última setlist elegida por el usuario actual (por cuenta, para no mostrarle la de otro)
    private var rememberedSetlistId: String? {
        get { UserDefaults.standard.string(forKey: rememberedSetlistKey) }
        set { UserDefaults.standard.set(newValue, forKey: rememberedSetlistKey) }
    }

    /// Vuelve al estado vacío: sin setlist, sin canción y con el motor descargado
    func clearActiveSetlist() {
        prewarmTask?.cancel()
        stopPositionTimer()
        isPlaying = false
        loopSection = false
        MultitrackAudioEngine.shared.unloadSong()
        setlist = MockSongData.emptySetlist
        currentSong = MockSongData.emptySong
        nextSong = nil
        stems = []
        activeSectionIndex = 0
        currentSeconds = 0
        musicalPosition.update(0)
        transportMessage = nil
        refreshDownloadedSongsCache()
    }

    /// Descarga todas las canciones de una setlist para uso offline en el dispositivo
    func downloadSetlistOffline(_ s: SetlistItem) {
        let pending = s.songs.filter { !$0.isDownloadedLocally }
        guard !pending.isEmpty else { return }
        setlistNotice = "Descargando \(pending.count) canciones de «\(s.name)»..."
        for song in pending {
            if let cloudSong = cloudCatalog.first(where: {
                $0.id == song.id || $0.title.lowercased() == song.title.lowercased()
            }) {
                downloadAndAddSong(cloudSong)
            }
        }
    }

    /// Borra todas las canciones y setlists guardadas localmente en el dispositivo (sin tocar la nube)
    func clearAllDeviceData() {
        for song in setlist.songs where song.isDownloadedLocally {
            deleteSongLocalCache(for: song)
        }
        for sl in availableSetlists {
            for song in sl.songs where song.isDownloadedLocally {
                deleteSongLocalCache(for: song)
            }
        }
        availableSetlists = []
        UserDefaults.standard.removeObject(forKey: rememberedSetlistKey)
        clearActiveSetlist()
        setlistNotice = "Datos locales borrados del dispositivo (la nube no fue modificada)."
    }

    /// Para agregar canciones hace falta una setlist elegida; si no, avisa y abre el selector
    private func requireActiveSetlist() -> Bool {
        guard !hasActiveSetlist else { return true }
        showingCloudCatalogModal = false
        showingAddSongModal = false
        setlistNotice = "Primero elige o crea una setlist para agregar canciones."
        showingSetlistSelectorModal = true
        return false
    }

    /// Crea una setlist. Líder/sublíder/admin: del equipo salvo `personal`; miembro: siempre personal.
    func createNewSetlist(name: String, description: String = "", personal: Bool = false) {
        let newId = "setlist-\(Int(Date().timeIntervalSince1970 * 1000))"
        var newSetlist = SetlistItem(
            id: newId,
            name: name,
            description: description.isEmpty ? nil : description,
            songs: []
        )
        newSetlist.scope = (currentUser.canManageTeamSetlists && !personal) ? "team" : "personal"
        newSetlist.can_edit = true
        self.availableSetlists.append(newSetlist)
        openSetlist(newSetlist)
        self.showingSetlistSelectorModal = false
        Task {
            await self.saveSetlistsToBackend()
        }
    }

    /// Copia la setlist actual como personal (para un miembro que quiere ajustar una del equipo)
    func saveAsPersonalCopy() {
        var copy = setlist
        copy = SetlistItem(
            id: "setlist-\(Int(Date().timeIntervalSince1970 * 1000))",
            name: "\(setlist.name) (mía)",
            description: setlist.description,
            songs: setlist.songs,
            currentIndex: setlist.currentIndex
        )
        copy.scope = "personal"
        copy.can_edit = true
        copy.owner_name = currentUser.username
        // La original del equipo se queda como estaba en el servidor
        if let original = availableSetlists.first(where: { $0.id == setlist.id }), !original.isEditable {
            setlist = original
        }
        availableSetlists.append(copy)
        setlist = copy
        rememberedSetlistId = copy.id
        Task { await saveSetlistsToBackend() }
    }

    func saveSetlistsToBackend() async {
        isSavingSetlist = true
        setlistSavedSuccess = false

        // Actualizar el setlist actual dentro de availableSetlists (el estado vacío nunca se guarda)
        if let idx = availableSetlists.firstIndex(where: { $0.id == setlist.id }) {
            availableSetlists[idx] = setlist
        } else if hasActiveSetlist {
            availableSetlists.append(setlist)
        }

        do {
            let skipped = try await BackendAPIService.shared.saveSetlists(availableSetlists)
            isSavingSetlist = false
            setlistSavedSuccess = skipped.isEmpty
            if !skipped.isEmpty {
                setlistNotice = "No tienes permiso para modificar: " + skipped.joined(separator: ", ")
                    + ". Son setlists del equipo: solo el líder puede cambiarlas. Usa «Guardar como mía» para tener tu propia copia."
            }

            // Ocultar mensaje de guardado tras 2.5s
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                self.setlistSavedSuccess = false
            }
        } catch {
            print("[PULSO SETLISTS] Error guardando setlists en servidor: \(error)")
            isSavingSetlist = false
        }
    }

    func moveSong(from source: IndexSet, to destination: Int) {
        setlist.songs.move(fromOffsets: source, toOffset: destination)
    }

    func cycleTransition(for songId: String) {
        guard let idx = setlist.songs.firstIndex(where: { $0.id == songId }) else { return }
        let modes = TransitionMode.allCases
        let currentMode = setlist.songs[idx].transition
        let nextIdx = (modes.firstIndex(of: currentMode)! + 1) % modes.count
        setlist.songs[idx].transition = modes[nextIdx]
        // Si cambió el modo de la canción activa, rearmar (o desarmar) la siguiente
        if songId == currentSong.id {
            currentSong.transition = modes[nextIdx]
            armNextIfNeeded()
        }
    }

    // MARK: - EQ

    /// EQ actual de un stem (o del master)
    func eqSettings(for stemId: String) -> EQSettings {
        stemId == "master" ? masterEQ : currentSong.eq(for: stemId)
    }

    /// Aplica en vivo y guarda en la canción (`song.mix[stem].eq`, mismo formato que la web).
    /// Se sube al servidor con el botón Guardar del setlist.
    func setEQ(_ settings: EQSettings, for stemId: String) {
        let clean = settings.clamped()
        if stemId == "master" {
            masterEQ = clean
            MultitrackAudioEngine.shared.setMasterEQ(clean)
            if let data = try? JSONEncoder().encode(clean) {
                UserDefaults.standard.set(data, forKey: Self.masterEQKey)
            }
            return
        }
        var entry = currentSong.mix[stemId] ?? SongMixEntry()
        entry.eq = clean
        currentSong.mix[stemId] = entry
        if let idx = setlist.songs.firstIndex(where: { $0.id == currentSong.id }) {
            setlist.songs[idx].mix[stemId] = entry
        }
        MultitrackAudioEngine.shared.setStemEQ(stemId: stemId, settings: clean)
    }

    func resetEQ(for stemId: String) {
        setEQ(EQSettings.neutral(master: stemId == "master"), for: stemId)
    }

    private static func loadMasterEQ() -> EQSettings {
        guard let data = UserDefaults.standard.data(forKey: masterEQKey),
              let saved = try? JSONDecoder().decode(EQSettings.self, from: data),
              saved.bands.count == 6 else { return EQSettings.neutral(master: true) }
        return saved.clamped()
    }

    // MARK: - Cambio de canción automático

    /// Arma en el motor la siguiente canción si el modo de la actual es "Al terminar" o "Traslape".
    /// Con "Con pausa", loop activo o la siguiente sin descargar, se desarma.
    func armNextIfNeeded() {
        let engine = MultitrackAudioEngine.shared
        let mode = setlist.songs.first(where: { $0.id == currentSong.id })?.transition ?? currentSong.transition
        guard engine.hasLoadedTracks, !loopSection, mode != .stop,
              let next = nextSong, !next.stems.isEmpty, isSongDownloaded(next) else {
            engine.cancelNext()
            return
        }
        let semitones = next.transposeKey.map { MusicalKey.offset(from: next.key, to: $0) } ?? 0
        engine.prepareNext(folderName: next.folderName, stems: next.stems, eq: next.eqByStem,
                           semitones: semitones, fades: mode == .overlap)
    }

    /// El motor ya hizo el traspaso de audio: actualizar la UI a la nueva canción sin recargar pistas
    private func adoptAutoAdvancedSong() {
        guard let next = nextSong else { return }
        applySongState(next)
        musicalPosition.update(0)
        activeSectionIndex = 0
        loopSection = false
        refreshDownloadedSongsCache()
        armNextIfNeeded()
    }

    /// La canción terminó sin traspaso: "Con pausa" (o siguiente no lista) pasa a la siguiente y espera Play
    private func handleSongEnded() {
        if let next = nextSong {
            loadSong(next)
        } else {
            stop()
        }
    }

    func addSection(name: String, colorHex: String = "#3B82F6", startBar: Int? = nil, lengthBars: Int = 8) {
        let bar: Int
        if let sb = startBar {
            bar = max(1, sb)
        } else {
            bar = currentSong.sections.map { $0.startBar + $0.lengthBars }.max() ?? 1
        }
        let nextId = (currentSong.sections.map { $0.id }.max() ?? -1) + 1
        let newSec = SectionItem(
            id: nextId,
            name: name,
            startBar: bar,
            lengthBars: lengthBars,
            colorHex: colorHex
        )
        currentSong.sections.append(newSec)
        normalizeSections()
    }

    func removeSection(id: Int) {
        currentSong.sections.removeAll { $0.id == id }
        normalizeSections()
    }

    /// Cambia inicio y largo de una sección (arranger editable) y devuelve su id tras reordenar
    @discardableResult
    func updateSectionBounds(id: Int, startBar: Int, lengthBars: Int) -> Int? {
        guard let i = currentSong.sections.firstIndex(where: { $0.id == id }) else { return nil }
        let name = currentSong.sections[i].name
        let color = currentSong.sections[i].colorHex
        let start = max(1, startBar)
        currentSong.sections[i].startBar = start
        currentSong.sections[i].lengthBars = max(1, lengthBars)
        normalizeSections()
        return currentSong.sections.firstIndex { $0.startBar == start && $0.name == name && $0.colorHex == color }
    }

    /// Ordena las secciones por compás y renumera sus ids (el resto de la app usa id = posición),
    /// guarda en el setlist (se sube con Guardar) y recoloca la sección activa y el loop
    private func normalizeSections() {
        let sorted = currentSong.sections.sorted { $0.startBar < $1.startBar }
        currentSong.sections = sorted.enumerated().map { index, sec in
            SectionItem(id: index, name: sec.name, startBar: sec.startBar, lengthBars: sec.lengthBars, colorHex: sec.colorHex)
        }
        if let idx = setlist.songs.firstIndex(where: { $0.id == currentSong.id }) {
            setlist.songs[idx].sections = currentSong.sections
        }
        activeSectionIndex = sectionIndex(at: currentSeconds) ?? min(activeSectionIndex, max(0, currentSong.sections.count - 1))
        syncLoopRegion()
        objectWillChange.send()
    }

    // MARK: - Navigation

    func nextSongAction() {
        guard let next = nextSong else { return }
        loadSong(next)
    }

    func prevSongAction() {
        let prevIndex = setlist.currentIndex - 1
        guard prevIndex >= 0 && prevIndex < setlist.songs.count else { return }
        loadSong(setlist.songs[prevIndex])
    }

    // MARK: - Transport

    func togglePlayPause() {
        guard hasActiveSetlist else {
            transportMessage = "Elige una setlist para empezar."
            return
        }
        if !isPlaying && isRedundancyLinked && redundancyConnected && redundancyIsAudioActive && !redundancyPlaying {
            redundancyStart()
            return
        }
        performLocalTogglePlayPause()
    }

    private func performLocalTogglePlayPause() {
        if MultitrackAudioEngine.shared.hasLoadedTracks {
            if isPlaying {
                MultitrackAudioEngine.shared.pause()
                isPlaying = false
                stopPositionTimer()
            } else {
                MultitrackAudioEngine.shared.play()
                isPlaying = MultitrackAudioEngine.shared.isPlaying
                if isPlaying { startPositionTimer() }
            }
        } else {
            transportMessage = "Faltan pistas de esta canción: " + MultitrackAudioEngine.shared.missingTracks.joined(separator: ", ")
        }
    }

    func stop(fromRedundancy: Bool = false) {
        let shouldNotifyRedundancy = !fromRedundancy && isRedundancyLinked && redundancyIsAudioActive && redundancyPlaying
        isPlaying = false
        fallbackSeconds = 0.0
        musicalPosition.update(0)
        activeSectionIndex = 0
        MultitrackAudioEngine.shared.stop()
        stopPositionTimer()
        if shouldNotifyRedundancy {
            Task {
                if let res = try? await sendRedundancy(action: "stop", code: redundancyActiveCode) {
                    await handleRedundancyResponse(res)
                }
            }
        }
    }

    func jumpToSection(index: Int) {
        guard currentSong.sections.indices.contains(index) else { return }
        activeSectionIndex = index
        let sec = currentSong.sections[index]
        seek(to: Double(sec.startBar - 1) * barDuration)
    }

    func seek(to seconds: Double) {
        let clamped = max(0.0, min(currentSong.durationSeconds, seconds))
        currentSeconds = clamped
        let totalBeats = max(0.0, clamped / beatDuration)
        musicalPosition.update(Int(totalBeats))

        for (idx, sec) in currentSong.sections.enumerated() {
            if currentBar >= sec.startBar && currentBar < (sec.startBar + sec.lengthBars) {
                activeSectionIndex = idx
                break
            }
        }

        if MultitrackAudioEngine.shared.hasLoadedTracks {
            MultitrackAudioEngine.shared.seek(to: clamped)
        }
        syncLoopRegion()
        objectWillChange.send()
    }

    func toggleLoop() {
        loopSection.toggle()
        syncLoopRegion()
        // Con loop activo no hay traspaso automático (igual que en la web)
        armNextIfNeeded()
    }

    /// Con el loop activo, el motor repite la sección actual a nivel de muestra (sin temporizador ni seek)
    private func syncLoopRegion() {
        guard loopSection, currentSong.sections.indices.contains(activeSectionIndex) else {
            MultitrackAudioEngine.shared.setLoop(start: nil, end: nil)
            return
        }
        let sec = currentSong.sections[activeSectionIndex]
        let start = Double(sec.startBar - 1) * barDuration
        let end = min(currentSong.durationSeconds, Double(sec.startBar - 1 + sec.lengthBars) * barDuration)
        MultitrackAudioEngine.shared.setLoop(start: start, end: end)
    }

    func toggleShowMixer() {
        showSubmode = (showSubmode == .stage) ? .mixer : .stage
    }

    // MARK: - Transposición

    /// Nota raíz original de la canción activa
    var originalRootKey: String { MusicalKey.root(of: currentSong.key) }

    /// Nota raíz que está sonando (transpuesta u original)
    var soundingRootKey: String { currentSong.transposeKey.map(MusicalKey.root(of:)) ?? originalRootKey }

    /// Tonalidad para mostrar en badges, conservando el modo menor de la original ("Em" → "F#m")
    var displayKey: String {
        guard currentSong.transposeKey != nil else { return currentSong.key }
        return soundingRootKey + (MusicalKey.isMinor(currentSong.key) ? "m" : "")
    }

    var isTransposed: Bool { currentSong.transposeKey != nil }

    var transposeSemitones: Int {
        guard let target = currentSong.transposeKey else { return 0 }
        return MusicalKey.offset(from: currentSong.key, to: target)
    }

    /// Transpone la canción activa a `note` sin cambiar el tempo. Elegir la nota original quita la transposición.
    /// Mueve el ajuste fino de sincronía en pasos de ms y lo aplica en vivo
    func nudgePitchSync(by deltaMs: Double) {
        MultitrackAudioEngine.shared.setPitchSyncTrim(ms: pitchSyncTrimMs + deltaMs)
        pitchSyncTrimMs = MultitrackAudioEngine.shared.pitchSyncTrimMs
    }

    func resetPitchSync() {
        MultitrackAudioEngine.shared.setPitchSyncTrim(ms: 0)
        pitchSyncTrimMs = 0
    }

    func selectTransposeKey(_ note: String) {
        let isOriginal = MusicalKey.noteIndex(note) == MusicalKey.noteIndex(currentSong.key)
        let target: String? = isOriginal ? nil : MusicalKey.root(of: note)
        currentSong.transposeKey = target
        if let idx = setlist.songs.firstIndex(where: { $0.id == currentSong.id }) {
            setlist.songs[idx].transposeKey = target
        }
        padKey = soundingRootKey
        MultitrackAudioEngine.shared.setTranspose(semitones: transposeSemitones)
    }

    // MARK: - Mixer Actions

    func setStemDb(id: String, db: Float) {
        guard let idx = stems.firstIndex(where: { $0.id == id }) else { return }
        stems[idx].gainDb = db
        let soloActive = stems.contains(where: { $0.solo })
        MultitrackAudioEngine.shared.updateVolume(stem: stems[idx], soloActive: soloActive)
    }

    func toggleMute(id: String) {
        guard let idx = stems.firstIndex(where: { $0.id == id }) else { return }
        stems[idx].muted.toggle()
        let soloActive = stems.contains(where: { $0.solo })
        MultitrackAudioEngine.shared.updateVolume(stem: stems[idx], soloActive: soloActive)
    }

    func toggleSolo(id: String) {
        guard let idx = stems.firstIndex(where: { $0.id == id }) else { return }
        stems[idx].solo.toggle()
        let soloActive = stems.contains(where: { $0.solo })
        for stem in stems {
            MultitrackAudioEngine.shared.updateVolume(stem: stem, soloActive: soloActive)
        }
    }

    func toggleBus(id: String) {
        guard let idx = stems.firstIndex(where: { $0.id == id }) else { return }
        stems[idx].bus = stems[idx].bus == 0 ? 1 : 0
    }

    func togglePad() {
        padActive.toggle()
    }

    // MARK: - Auth Actions

    func checkSessionWithBackend() {
        Task {
            do {
                if let serverUser = try await BackendAPIService.shared.checkSession() {
                    self.currentUser = UserProfile(server: serverUser)
                    self.isLoggedIn = true
                    self.loadSetlistsFromBackend()
                } else if !BackendAPIService.shared.isAuthenticated {
                    self.isLoggedIn = false
                    self.currentUser = UserProfile(username: "invitado", role: .guest, avatar: "IN")
                    self.availableSetlists = []
                    self.clearActiveSetlist()
                }
            } catch {
                print("[PULSO API] Error comprobando sesión previa: \(error)")
            }
        }
    }

    func loginWithBackend(username: String, password: String) async throws {
        let serverUser = try await BackendAPIService.shared.login(username: username, password: password)
        // Nada de la cuenta anterior: las setlists visibles dependen del usuario y su rol
        clearActiveSetlist()
        availableSetlists = []
        self.currentUser = UserProfile(server: serverUser)
        loadSetlistsFromBackend()
        self.isLoggedIn = true
    }

    func registerWithBackend(username: String, password: String, inviteCode: String) async throws {
        let serverUser = try await BackendAPIService.shared.register(
            username: username,
            password: password,
            inviteCode: inviteCode
        )
        clearActiveSetlist()
        availableSetlists = []
        self.currentUser = UserProfile(server: serverUser)
        loadSetlistsFromBackend()
        self.isLoggedIn = true
    }

    func login(username: String) {
        let initial = username.prefix(2).uppercased()
        currentUser = UserProfile(username: username, role: .admin, avatar: initial.isEmpty ? "US" : initial)
        isLoggedIn = true
    }

    func logout() {
        Task {
            await BackendAPIService.shared.logout()
        }
        currentUser = UserProfile(username: "invitado", role: .guest, avatar: "IN")
        isLoggedIn = false
        availableSetlists = []
        clearActiveSetlist()
    }

    // MARK: - Cloud Catalog & Song Downloading

    /// Deja el dispositivo en cero: borra todas las canciones descargadas o importadas, su caché PCM,
    /// los temporales y la última setlist recordada de cada cuenta. No toca el servidor (setlists y
    /// canciones siguen ahí para volver a descargarlas), ni la sesión, el tema o el EQ del master.
    /// Devuelve un resumen para mostrar al usuario.
    func wipeLocalData() async -> String {
        guard !isDownloadingSong else {
            return "Hay descargas en curso. Espera a que terminen y vuelve a intentarlo."
        }
        isWipingLocalData = true
        clearActiveSetlist()

        let songsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Songs")
        let tmpDir = FileManager.default.temporaryDirectory
        let freedBytes: Int64 = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            func size(of url: URL) -> Int64 {
                guard let items = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: []) else { return 0 }
                var total: Int64 = 0
                for case let file as URL in items {
                    total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
                return total
            }
            var total = size(of: songsDir)
            try? fm.removeItem(at: songsDir)
            for item in (try? fm.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil)) ?? [] {
                total += size(of: item)
                try? fm.removeItem(at: item)
            }
            return total
        }.value

        URLCache.shared.removeAllCachedResponses()
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("pulso.lastSetlist.") {
            defaults.removeObject(forKey: key)
        }
        downloadProgress = [:]
        downloadedSongIds = []
        refreshDownloadedSongsCache()
        isWipingLocalData = false

        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return "Listo: se liberaron \(formatter.string(fromByteCount: freedBytes)). Elige una setlist y las canciones se volverán a descargar."
    }

    /// Elimina los archivos de audio descargados localmente para permitir su re-descarga limpia (sin borrar la canción del setlist)
    func deleteSongLocalCache(for song: SongItem) {
        let docDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let candidateFolder = song.folderName
        let cleanTitle = song.title.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "/", with: "_")

        let candidatePaths = [
            docDir.appendingPathComponent("Songs").appendingPathComponent(candidateFolder),
            docDir.appendingPathComponent("Songs").appendingPathComponent(cleanTitle),
            docDir.appendingPathComponent("Songs").appendingPathComponent(song.id)
        ]

        for path in candidatePaths {
            if FileManager.default.fileExists(atPath: path.path) {
                try? FileManager.default.removeItem(at: path)
            }
        }

        if currentSong.id == song.id {
            MultitrackAudioEngine.shared.stop()
            MultitrackAudioEngine.shared.loadSongTracks(folderName: song.folderName, stems: [], duration: song.durationSeconds)
        }

        downloadProgress[song.id] = nil
        refreshDownloadedSongsCache()
        objectWillChange.send()
    }

    /// Carga el catálogo de canciones disponibles en el servidor
    func loadCloudCatalog() async {
        isLoadingCatalog = true
        do {
            let songs = try await BackendAPIService.shared.fetchCatalog()
            self.cloudCatalog = songs
            self.isLoadingCatalog = false
        } catch {
            print("Error cargando catálogo en la nube: \(error)")
            self.isLoadingCatalog = false
        }
    }

    // MARK: - Núcleo único de descarga

    /// Stem pendiente de descarga, común al catálogo y al setlist
    private struct StemDownloadJob {
        let filename: String
        let remote: URL
    }

    /// Cola serializada: una petición nueva espera a la anterior en lugar de descartarse
    private var downloadChain: Task<Void, Never>?
    private var queuedDownloadIds: Set<String> = []

    /// Encola una descarga identificada por `key`; ignora duplicados ya en cola.
    /// `progressKeys` incluye todos los ids con que las vistas consultan el progreso (catálogo y setlist).
    private func enqueueDownload(key: String, progressKeys: [String], _ work: @escaping @MainActor () async -> Void) {
        guard !queuedDownloadIds.contains(key) else { return }
        queuedDownloadIds.insert(key)
        isDownloadingSong = true
        for k in progressKeys where downloadProgress[k] == nil { downloadProgress[k] = 0.0 }

        let previous = downloadChain
        downloadChain = Task { [weak self] in
            await previous?.value
            guard let self = self else { return }
            await work()
            self.queuedDownloadIds.remove(key)
            for k in progressKeys { self.downloadProgress[k] = nil }
            self.isDownloadingSong = !self.queuedDownloadIds.isEmpty
            self.refreshDownloadedSongsCache()
        }
    }

    /// URL remota de un stem: enlace explícito del servidor, `songs/<folder>/<filename>` para subidas recientes o `songs/extracted`
    private func remoteStemURL(link: String?, folderName: String, filename: String) throws -> URL {
        guard let base = URL(string: BackendAPIService.shared.baseURL) else { throw APIError.invalidURL }
        if let link = link, !link.isEmpty {
            guard let resolved = URL(string: link.replacingOccurrences(of: " ", with: "%20"), relativeTo: base) else {
                throw APIError.invalidURL
            }
            return resolved.absoluteURL
        }
        let cleanFile = filename.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanFile.hasPrefix("stems/") {
            return base.appendingPathComponent("songs").appendingPathComponent(folderName).appendingPathComponent(cleanFile)
        }
        return base.appendingPathComponent("songs/extracted").appendingPathComponent(folderName).appendingPathComponent(cleanFile)
    }

    /// Descarga los stems que falten en disco. Un fallo individual no aborta la canción;
    /// solo se marca como completa si todos los stems quedaron en disco. Devuelve cuántos fallaron.
    @discardableResult
    private func downloadStemFiles(_ jobs: [StemDownloadJob], into songDir: URL, progressKeys: [String]) async throws -> Int {
        try FileManager.default.createDirectory(at: songDir, withIntermediateDirectories: true)
        var dirValues = URLResourceValues()
        dirValues.isExcludedFromBackup = true
        var mutableSongDir = songDir
        try? mutableSongDir.setResourceValues(dirValues)
        let rootPath = songDir.standardizedFileURL.path + "/"
        let total = Double(max(jobs.count, 1))
        var failures = 0
        var completed = 0
        var pending: [(job: StemDownloadJob, local: URL)] = []

        for job in jobs {
            let local = songDir.appendingPathComponent(job.filename)
            guard local.standardizedFileURL.path.hasPrefix(rootPath) else {
                failures += 1
                completed += 1
                continue
            }
            let size = (try? local.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > 1024 {
                completed += 1
            } else {
                pending.append((job, local))
            }
        }
        if completed > 0 {
            let progress = Double(completed) / total
            for k in progressKeys { downloadProgress[k] = progress }
        }

        let maxConcurrent = 2
        await withTaskGroup(of: Bool.self) { group in
            var nextIdx = 0
            let initial = min(maxConcurrent, pending.count)
            for _ in 0..<initial {
                let item = pending[nextIdx]
                nextIdx += 1
                group.addTask {
                    await Self.downloadStemWithRetry(from: item.job.remote, to: item.local, filename: item.job.filename)
                }
            }

            for await ok in group {
                if !ok { failures += 1 }
                completed += 1
                let progress = Double(completed) / total
                for k in progressKeys { downloadProgress[k] = progress }
                if nextIdx < pending.count {
                    let item = pending[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        await Self.downloadStemWithRetry(from: item.job.remote, to: item.local, filename: item.job.filename)
                    }
                }
            }
        }

        if failures == 0 && !jobs.isEmpty {
            SongItem.markDownloadComplete(at: songDir)
        }
        return failures
    }

    private static func stemColorHex(for category: String) -> String {
        switch category {
        case "click": return "#9297A0"
        case "guide": return "#F0A028"
        case "drums": return "#FF4B33"
        case "bass": return "#3DDC84"
        case "keys", "piano": return "#4DA6FF"
        case "pad": return "#B388FF"
        case "guitars": return "#FFBE55"
        default: return "#C3C7CC"
        }
    }

    private nonisolated static func downloadStemWithRetry(from remote: URL, to local: URL, filename: String, maxAttempts: Int = 4) async -> Bool {
        for attempt in 1...maxAttempts {
            do {
                try await BackendAPIService.shared.downloadStem(from: remote, to: local)
                return true
            } catch let err as BackendAPIService.StemDownloadError {
                print("[PULSO DESCARGA] Intento \(attempt)/\(maxAttempts) falló para \(filename): \(err)")
                if attempt < maxAttempts {
                    let waitSec: Double
                    switch err {
                    case .retryable(_, let retryAfter, _):
                        waitSec = retryAfter
                    case .invalidFileSize:
                        waitSec = Double(attempt) * 1.0
                    }
                    try? await Task.sleep(nanoseconds: UInt64(waitSec * 1_000_000_000))
                }
            } catch {
                print("[PULSO DESCARGA] Intento \(attempt)/\(maxAttempts) falló para \(filename): \(error)")
                if attempt < maxAttempts {
                    let delayNs = UInt64(attempt) * 1_000_000_000
                    try? await Task.sleep(nanoseconds: delayNs)
                }
            }
        }
        return false
    }

    private func setlistIndex(matching id: String, title: String) -> Int? {
        let lower = title.lowercased()
        return setlist.songs.firstIndex(where: { $0.id == id || $0.title.lowercased() == lower })
    }

    // MARK: - Descargas públicas

    /// Descarga los stems de una canción del catálogo y la agrega (o actualiza) en el setlist activo
    func downloadAndAddSong(_ cloudSong: CloudSong) {
        guard requireActiveSetlist() else { return }
        let selectionAtStart = currentSong.id
        let matchedId = setlistIndex(matching: cloudSong.id, title: cloudSong.title).map { setlist.songs[$0].id }
        let progressKeys = Array(Set([cloudSong.id, matchedId].compactMap { $0 }))

        enqueueDownload(key: cloudSong.id, progressKeys: progressKeys) { [weak self] in
            guard let self = self else { return }
            do {
                let docDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let folderName = cloudSong.extractedFolder ?? (!cloudSong.id.isEmpty ? cloudSong.id : cloudSong.title.replacingOccurrences(of: " ", with: "_"))
                let songDir = docDir.appendingPathComponent("Songs").appendingPathComponent(folderName)

                // Los stems marcados como inexistentes en el servidor no se piden (evita 404 y descargas "incompletas")
                let stemsList = (cloudSong.stems ?? []).filter { $0.existsOnServer != false }
                var jobs: [StemDownloadJob] = []
                var downloadedStems: [StemItem] = []
                for stem in stemsList {
                    let stemName = stem.filename ?? stem.original ?? "\(stem.label ?? stem.id).wav"
                    jobs.append(StemDownloadJob(
                        filename: stemName,
                        remote: try self.remoteStemURL(link: stem.url, folderName: folderName, filename: stemName)
                    ))
                    let cat = (stem.category ?? "other").lowercased()
                    downloadedStems.append(StemItem(
                        id: stem.id,
                        label: stem.label ?? stem.id.uppercased(),
                        category: cat,
                        colorHex: Self.stemColorHex(for: cat),
                        bus: (cat == "click" || cat == "guide") ? 1 : 0,
                        gainDb: 0.0,
                        filename: stemName,
                        original: stem.original ?? stemName,
                        url: stem.url
                    ))
                }

                let failures = try await self.downloadStemFiles(jobs, into: songDir, progressKeys: progressKeys)
                if failures > 0 {
                    if failures == jobs.count {
                        self.transportMessage = "No se pudieron descargar las pistas de «\(cloudSong.title)» desde el servidor."
                    } else {
                        self.transportMessage = "Descarga incompleta (\(jobs.count - failures) de \(jobs.count)) en «\(cloudSong.title)». Reintenta para bajar lo que falta."
                    }
                    return
                }

                // Obtener o inferir secciones correspondientes
                let songSections: [SectionItem]
                let lowerTitle = cloudSong.title.lowercased()
                if lowerTitle.contains("se oye") || cloudSong.id.contains("se_oye") {
                    songSections = MockSongData.seOyeSections
                } else if lowerTitle.contains("danzare") || cloudSong.id.contains("danzare") {
                    songSections = MockSongData.danzareSections
                } else {
                    songSections = [
                        SectionItem(id: 0, name: "INTRO", startBar: 1, lengthBars: 8, colorHex: "#3B82F6"),
                        SectionItem(id: 1, name: "VERSO", startBar: 9, lengthBars: 8, colorHex: "#10B981"),
                        SectionItem(id: 2, name: "CORO", startBar: 17, lengthBars: 8, colorHex: "#EF4444")
                    ]
                }

                let existingIndex = self.setlistIndex(matching: cloudSong.id, title: cloudSong.title)
                let readySong: SongItem
                if let index = existingIndex {
                    // Ya estaba en el setlist: conservar sus datos y mezcla, actualizar carpeta y archivos
                    var saved = self.setlist.songs[index]
                    let previousStems = saved.stems
                    saved.folderId = folderName
                    saved.stems = downloadedStems.map { downloaded in
                        guard var stem = previousStems.first(where: { $0.id == downloaded.id }) else { return downloaded }
                        stem.filename = downloaded.filename
                        stem.original = downloaded.original
                        return stem
                    }
                    self.setlist.songs[index] = saved
                    readySong = saved
                } else {
                    // Duración provisional: el motor la corrige al detectar la real (onSongDurationDetected)
                    let newSong = SongItem(
                        id: cloudSong.id,
                        title: cloudSong.title,
                        artist: cloudSong.artist ?? "Desconocido",
                        bpm: cloudSong.bpm ?? 120.0,
                        key: cloudSong.key ?? "C",
                        timeSignature: cloudSong.timeSignature ?? cloudSong.signature ?? "4/4",
                        durationSeconds: 265.0,
                        stems: downloadedStems,
                        sections: songSections,
                        coverUrl: cloudSong.cover,
                        folderId: folderName
                    )
                    self.setlist.songs.append(newSong)
                    readySong = newSong
                }

                // Cargar en el motor si es la canción activa o si el usuario no ha cambiado desde que la pidió
                let isCurrent = self.currentSong.id == readySong.id
                    || self.currentSong.title.lowercased() == readySong.title.lowercased()
                if isCurrent || self.currentSong.id == selectionAtStart {
                    self.loadSong(readySong, checkDownload: false)
                } else if MultitrackAudioEngine.shared.hasLoadedTracks {
                    // Incluir la canción recién descargada en la precarga de fondo
                    self.refreshDownloadedSongsCache()
                    self.schedulePrewarm()
                }
            } catch {
                print("[PULSO DESCARGA] Error descargando canción: \(error)")
            }
        }
    }

    /// Verifica si los stems de la canción están en el almacenamiento local; si no, los descarga del servidor
    func verifyAndDownloadStemsIfNeeded(for song: SongItem) {
        if song.id == currentSong.id && MultitrackAudioEngine.shared.hasLoadedTracks { return }

        Task {
            if self.cloudCatalog.isEmpty {
                await self.loadCloudCatalog()
            }

            if let cloudSong = self.cloudCatalog.first(where: {
                $0.id == song.id || $0.title.lowercased() == song.title.lowercased()
            }) {
                self.downloadAndAddSong(cloudSong)
                return
            }

            // Sin entrada en el catálogo: descargar según la lista de stems de la propia canción
            self.enqueueDownload(key: song.id, progressKeys: [song.id]) { [weak self] in
                guard let self = self else { return }
                let docDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let folderName = song.folderName
                let songDir = docDir.appendingPathComponent("Songs").appendingPathComponent(folderName)
                let jobs: [StemDownloadJob] = song.stems.compactMap { stem in
                    let filename = stem.filename ?? stem.original ?? "\(stem.label).wav"
                    guard let remote = try? self.remoteStemURL(link: stem.url, folderName: folderName, filename: filename) else { return nil }
                    return StemDownloadJob(filename: filename, remote: remote)
                }
                do {
                    try await self.downloadStemFiles(jobs, into: songDir, progressKeys: [song.id])
                } catch {
                    print("[PULSO DESCARGA] Error descargando \(song.title): \(error)")
                }
                if self.currentSong.id == song.id {
                    self.loadSong(self.currentSong, checkDownload: false)
                }
            }
        }
    }

    // MARK: - Importador Local de Archivos (ZIP / Audio)

    func handleLocalFilesImported(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            guard !urls.isEmpty, requireActiveSetlist() else { return }

            for url in urls {
                guard url.startAccessingSecurityScopedResource() else { continue }
                defer { url.stopAccessingSecurityScopedResource() }

                let ext = url.pathExtension.lowercased()
                let fileName = url.deletingPathExtension().lastPathComponent
                let cleanTitle = fileName.replacingOccurrences(of: "_", with: " ").capitalized

                let docDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let folderName = fileName.replacingOccurrences(of: " ", with: "_")
                let songDir = docDir.appendingPathComponent("Songs").appendingPathComponent(folderName)
                try FileManager.default.createDirectory(at: songDir, withIntermediateDirectories: true)

                if ext == "zip" {
                    let zipData = try Data(contentsOf: url)
                    let audioNames = NativeZipInspector.extractAudioFilenames(from: zipData)
                    var importedStems: [StemItem] = []

                    if !audioNames.isEmpty {
                        for (idx, name) in audioNames.enumerated() {
                            let classification = NativeZipInspector.autoClassify(filename: name)
                            let colorHex: String
                            switch classification.category {
                            case "click": colorHex = "#9297A0"
                            case "guide": colorHex = "#F0A028"
                            case "drums": colorHex = "#FF4B33"
                            case "bass": colorHex = "#3DDC84"
                            case "keys": colorHex = "#4DA6FF"
                            case "pad": colorHex = "#B388FF"
                            case "guitars": colorHex = "#FFBE55"
                            case "vocals": colorHex = "#EC4899"
                            default: colorHex = "#C3C7CC"
                            }

                            let destAudioURL = songDir.appendingPathComponent(name)
                            if !FileManager.default.fileExists(atPath: destAudioURL.path) {
                                FileManager.default.createFile(atPath: destAudioURL.path, contents: Data(), attributes: nil)
                            }

                            importedStems.append(StemItem(
                                id: "local_\(idx)_\(classification.label.lowercased())",
                                label: classification.label,
                                category: classification.category,
                                colorHex: colorHex,
                                bus: classification.bus,
                                gainDb: 0.0
                            ))
                        }
                    }

                    let newLocalSong = SongItem(
                        id: "local_\(Int(Date().timeIntervalSince1970))",
                        title: cleanTitle,
                        artist: "Local (iPad)",
                        bpm: 120.0,
                        key: "C",
                        timeSignature: "4/4",
                        durationSeconds: 240.0,
                        stems: importedStems.isEmpty ? MockSongData.song1.stems : importedStems,
                        sections: [
                            SectionItem(id: 1, name: "INTRO", startBar: 1, lengthBars: 8, color: PulsoTheme.amber),
                            SectionItem(id: 2, name: "VERSO", startBar: 9, lengthBars: 8, color: Color(hexString: "#26a69a")),
                            SectionItem(id: 3, name: "CORO", startBar: 17, lengthBars: 8, color: Color(hexString: "#ef5350"))
                        ]
                    )

                    self.setlist.songs.append(newLocalSong)
                    self.loadSong(newLocalSong)
                } else if ["mp3", "wav", "flac", "m4a", "aac"].contains(ext) {
                    let destURL = songDir.appendingPathComponent(url.lastPathComponent)
                    if FileManager.default.fileExists(atPath: destURL.path) {
                        try? FileManager.default.removeItem(at: destURL)
                    }
                    try FileManager.default.copyItem(at: url, to: destURL)

                    let classification = NativeZipInspector.autoClassify(filename: url.lastPathComponent)
                    let newStem = StemItem(
                        id: classification.label.lowercased(),
                        label: classification.label,
                        category: classification.category,
                        colorHex: "#F0A028",
                        bus: classification.bus,
                        gainDb: 0.0
                    )

                    let newLocalSong = SongItem(
                        id: "local_\(Int(Date().timeIntervalSince1970))",
                        title: cleanTitle,
                        artist: "Local (iPad)",
                        bpm: 120.0,
                        key: "C",
                        timeSignature: "4/4",
                        durationSeconds: 200.0,
                        stems: [newStem],
                        sections: [
                            SectionItem(id: 1, name: "INTRO", startBar: 1, lengthBars: 8, color: PulsoTheme.amber),
                            SectionItem(id: 2, name: "VERSO", startBar: 9, lengthBars: 8, color: Color(hexString: "#26a69a"))
                        ]
                    )

                    self.setlist.songs.append(newLocalSong)
                    self.loadSong(newLocalSong)
                }
            }
        } catch {
            print("[PULSO LOCAL] Error importando archivos: \(error)")
        }
    }

    // MARK: - Low-Frequency Musical Bar/Section Sync (Sin mutar stems/RMS)

    private func startPositionTimer() {
        timer?.invalidate()
        let ticker = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMusicalPosition() }
        }
        timer = ticker
        RunLoop.main.add(ticker, forMode: .common)
    }

    private func updateMusicalPosition() {
        guard isPlaying else { return }
        let nowSec = currentSeconds

        // Con pistas cargadas el fin de canción lo decide el motor (traspaso u onSongEnded); esto es solo
        // el respaldo de la simulación sin audio
        if nowSec >= currentSong.durationSeconds && !MultitrackAudioEngine.shared.hasLoadedTracks {
            stop()
            return
        }

        let totalBeats = Int(nowSec / beatDuration)
        let newBar = (totalBeats / musicalPosition.beatsPerBar) + 1
        musicalPosition.update(totalBeats)

        // Active section tracking (solo publica si cambia de sección)
        for (idx, sec) in currentSong.sections.enumerated().reversed() {
            if newBar >= sec.startBar {
                if activeSectionIndex != idx {
                    activeSectionIndex = idx
                }
                // Sin pistas cargadas no hay loop del motor: respaldo con salto por temporizador
                if loopSection && newBar >= (sec.startBar + sec.lengthBars)
                    && !MultitrackAudioEngine.shared.hasLoadedTracks {
                    jumpToSection(index: idx)
                }
                break
            }
        }
    }

    private func stopPositionTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Redundancia A/B

    @Published var showRedundancyModal: Bool = false
    @Published var redundancyCode: String = ""
    @Published var redundancyConnected: Bool = false
    @Published var redundancyIsPrimary: Bool = true
    @Published var redundancyIsAudioActive: Bool = true
    @Published var redundancyAutoFailover: Bool = true
    @Published var redundancyPlaying: Bool = false
    @Published var redundancyStatus: String = "Sin vincular."
    @Published var redundancyError: String? = nil

    private var redundancyDeviceId: String = UUID().uuidString
    private var redundancyActiveCode: String = ""
    private var redundancyPollTask: Task<Void, Never>?
    private var redundancyStartWorkItem: DispatchWorkItem?
    private var redundancyJumpWorkItem: DispatchWorkItem?
    private var redundancyBestRttMs: Double = .infinity
    private var redundancyServerOffsetMs: Double = 0
    private var redundancyEpoch: Int = 0
    private var redundancyStartMs: Int64? = nil
    private var redundancyStartLocalMs: Double = 0
    private var redundancyLastJumpSeq: Int = 0
    private var redundancyWasPlaying: Bool = false
    private var redundancyBoundSongId: String = ""
    private var redundancyAutoClosedModal: Bool = false

    var isRedundancyLinked: Bool {
        !redundancyActiveCode.isEmpty
    }

    private func computeRedundancyFingerprint(for song: SongItem) -> String {
        let normTitle = (song.title.isEmpty ? song.id : song.title).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let bpmRounded = (song.bpm * 100).rounded() / 100
        let bpmNum: Any = bpmRounded.truncatingRemainder(dividingBy: 1) == 0 ? Int(bpmRounded) : bpmRounded
        let manifest: [Any] = [normTitle, bpmNum, transposeSemitones]
        let data = (try? JSONSerialization.data(withJSONObject: manifest, options: [])) ?? Data()
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func parseRedundancyCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "PULSO:AB:", options: .caseInsensitive) {
            return String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return trimmed.lowercased()
    }

    func createRedundancyRoom() {
        Task { await pairRedundancy(action: "create", code: "") }
    }

    func joinRedundancyRoom(rawCode: String) {
        let parsed = parseRedundancyCode(rawCode)
        guard !parsed.isEmpty else {
            redundancyError = "Escribe o escanea un código de sala."
            return
        }
        Task { await pairRedundancy(action: "join", code: parsed) }
    }

    func leaveRedundancyRoom() {
        redundancyPollTask?.cancel()
        redundancyPollTask = nil
        redundancyStartWorkItem?.cancel()
        redundancyStartWorkItem = nil
        redundancyJumpWorkItem?.cancel()
        redundancyJumpWorkItem = nil
        redundancyActiveCode = ""
        redundancyConnected = false
        redundancyPlaying = false
        redundancyIsAudioActive = true
        redundancyStatus = "Sala desvinculada."
        redundancyError = nil
        MultitrackAudioEngine.shared.setRedundancyAudioActive(true)
    }

    private func pairRedundancy(action: String, code: String) async {
        guard hasActiveSetlist, MultitrackAudioEngine.shared.hasLoadedTracks, !isPlaying else {
            redundancyError = "Carga una canción y detén el audio antes de vincular."
            return
        }
        redundancyError = nil
        redundancyDeviceId = UUID().uuidString
        redundancyBestRttMs = .infinity
        redundancyEpoch = 0
        redundancyStartMs = nil
        redundancyLastJumpSeq = 0
        redundancyWasPlaying = false
        redundancyAutoClosedModal = false
        redundancyBoundSongId = currentSong.id

        do {
            let res = try await sendRedundancy(action: action, code: code)
            redundancyActiveCode = res.code
            redundancyCode = res.code.uppercased()
            await handleRedundancyResponse(res)
            startRedundancyPolling()
        } catch {
            redundancyError = error.localizedDescription
        }
    }

    private func startRedundancyPolling() {
        redundancyPollTask?.cancel()
        let activeCode = redundancyActiveCode
        redundancyPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled, self.redundancyActiveCode == activeCode else { break }
                do {
                    let res = try await self.sendRedundancy(action: "poll", code: activeCode)
                    await self.handleRedundancyResponse(res)
                } catch {
                    self.redundancyError = error.localizedDescription
                }
            }
        }
    }

    private func sendRedundancy(action: String, code: String, extra: [String: Any] = [:]) async throws -> BackendAPIService.RedundancyResponseDTO {
        let sent = ProcessInfo.processInfo.systemUptime * 1000.0
        let fp = computeRedundancyFingerprint(for: currentSong)
        let res = try await BackendAPIService.shared.postRedundancy(
            action: action,
            code: code,
            device: redundancyDeviceId,
            fingerprint: fp,
            songId: currentSong.id,
            extra: extra
        )
        let received = ProcessInfo.processInfo.systemUptime * 1000.0
        let rtt = received - sent
        if rtt < redundancyBestRttMs {
            redundancyBestRttMs = rtt
            redundancyServerOffsetMs = Double(res.now) - (sent + received) / 2.0
        }
        return res
    }

    private func handleRedundancyResponse(_ res: BackendAPIService.RedundancyResponseDTO) async {
        let active = res.isAudioActive ?? res.primary
        if active && currentSong.id != redundancyBoundSongId && !redundancyBoundSongId.isEmpty {
            redundancyBoundSongId = currentSong.id
            _ = try? await sendRedundancy(action: "song", code: res.code)
            return
        }

        MultitrackAudioEngine.shared.setRedundancyAudioActive(active)
        redundancyIsAudioActive = active
        redundancyIsPrimary = res.primary
        redundancyConnected = res.connected
        redundancyPlaying = res.playing ?? false
        if let auto = res.autoFailover { redundancyAutoFailover = auto }

        let roleText = res.primary ? "Principal" : "Respaldo"
        let linkText = res.connected ? "Vinculado" : "Esperando al otro equipo..."
        redundancyStatus = "\(roleText) · \(linkText)"

        if res.connected && !redundancyAutoClosedModal {
            redundancyAutoClosedModal = true
            showRedundancyModal = false
        }

        let newEpoch = res.epoch ?? 1
        if newEpoch != redundancyEpoch {
            redundancyEpoch = newEpoch
            redundancyStartMs = nil
            redundancyLastJumpSeq = 0
            redundancyStartWorkItem?.cancel()
            redundancyJumpWorkItem?.cancel()
        }

        if !redundancyPlaying && isPlaying && redundancyWasPlaying {
            stop(fromRedundancy: true)
        }
        redundancyWasPlaying = redundancyPlaying

        if redundancyPlaying, let serverStart = res.start, redundancyStartMs == nil {
            redundancyStartMs = serverStart
            let localStartMs = Double(serverStart) - redundancyServerOffsetMs
            redundancyStartLocalMs = localStartMs
            let nowMs = ProcessInfo.processInfo.systemUptime * 1000.0
            let delaySec = max(0.0, (localStartMs - nowMs) / 1000.0)
            if !isPlaying {
                redundancyStartWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.redundancyActiveCode == res.code, !self.isPlaying else { return }
                    self.stop(fromRedundancy: true)
                    self.performLocalTogglePlayPause()
                }
                redundancyStartWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delaySec, execute: work)
            }
        }

        if let jump = res.jump, jump.seq > redundancyLastJumpSeq {
            if !active && !(res.ack ?? false) {
                _ = try? await sendRedundancy(action: "ack", code: res.code, extra: ["seq": jump.seq])
            }
            if active || (res.ack ?? false) {
                if let secIdx = Int(jump.sectionId), currentSong.sections.indices.contains(secIdx) {
                    redundancyLastJumpSeq = jump.seq
                    let stepMs = (60.0 / max(1.0, currentSong.bpm) / 4.0) * 1000.0
                    let targetMs = redundancyStartLocalMs + Double(jump.executeAt) * stepMs
                    let nowMs = ProcessInfo.processInfo.systemUptime * 1000.0
                    let delaySec = max(0.0, (targetMs - nowMs) / 1000.0)
                    redundancyJumpWorkItem?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        guard let self, self.redundancyActiveCode == res.code, self.isPlaying else { return }
                        self.jumpToSection(index: secIdx)
                    }
                    redundancyJumpWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + delaySec, execute: work)
                }
            }
        }
    }

    func redundancyStart() {
        guard isRedundancyLinked else { return }
        Task {
            do {
                let res = try await sendRedundancy(action: "start", code: redundancyActiveCode, extra: ["position16ths": 0.0])
                await handleRedundancyResponse(res)
            } catch { redundancyError = error.localizedDescription }
        }
    }

    func redundancyStop() {
        guard isRedundancyLinked else { return }
        stop()
        Task {
            do {
                let res = try await sendRedundancy(action: "stop", code: redundancyActiveCode)
                await handleRedundancyResponse(res)
            } catch { redundancyError = error.localizedDescription }
        }
    }

    func redundancyTakeover() {
        guard isRedundancyLinked else { return }
        Task {
            do {
                let res = try await sendRedundancy(action: "takeover", code: redundancyActiveCode)
                await handleRedundancyResponse(res)
            } catch { redundancyError = error.localizedDescription }
        }
    }

    func redundancyJump(sectionIndex: Int) {
        guard isRedundancyLinked, isPlaying else { return }
        let stepMs = (60.0 / max(1.0, currentSong.bpm) / 4.0) * 1000.0
        let nowMs = ProcessInfo.processInfo.systemUptime * 1000.0
        let elapsedMs = max(0.0, nowMs - redundancyStartLocalMs)
        let executeAt = Int(ceil((elapsedMs + 3000.0) / (stepMs * 16.0)) * 16.0)
        Task {
            do {
                let res = try await sendRedundancy(
                    action: "jump",
                    code: redundancyActiveCode,
                    extra: [
                        "tickMs": stepMs,
                        "command": [
                            "executeAt": executeAt,
                            "songId": currentSong.id,
                            "sectionId": String(sectionIndex)
                        ]
                    ]
                )
                await handleRedundancyResponse(res)
            } catch { redundancyError = error.localizedDescription }
        }
    }

    func setRedundancyAutoFailover(_ enabled: Bool) {
        redundancyAutoFailover = enabled
        guard isRedundancyLinked else { return }
        Task {
            do {
                let res = try await sendRedundancy(action: "config", code: redundancyActiveCode, extra: ["autoFailover": enabled])
                await handleRedundancyResponse(res)
            } catch { redundancyError = error.localizedDescription }
        }
    }
}
