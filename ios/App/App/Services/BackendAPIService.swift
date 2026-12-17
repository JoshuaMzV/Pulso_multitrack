import Foundation

// MARK: - Server Response Models

struct ServerUser: Codable {
    let id: Int
    let username: String
    let role: String
    let grupo_id: String?
    let group_name: String?
    /// "leader", "subleader" o "member" dentro de su grupo
    let leadership_level: String?

    /// El servidor manda role "user" para líderes y miembros; el liderazgo viene en `leadership_level`
    var userRole: UserRole {
        let base = UserRole.from(backendRole: role)
        guard base != .admin else { return .admin }
        if let level = leadership_level?.lowercased() {
            if level == "leader" { return .leader }
            if level == "subleader" { return .subleader }
        }
        return base == .guest ? .guest : .musician
    }

    var avatar: String {
        let trimmed = username.trimmingCharacters(in: .whitespaces)
        let prefix = trimmed.prefix(2).uppercased()
        return prefix.isEmpty ? "US" : prefix
    }
}

struct AuthResponse: Codable {
    let status: String?
    let message: String?
    let token: String?
    let user: ServerUser?
    let error: String?
}

struct AuthMeResponse: Codable {
    let authenticated: Bool
    let user: ServerUser?
}

struct CloudSongStem: Codable, Identifiable {
    let id: String
    let original: String?
    let filename: String?
    let label: String?
    let category: String?
    let url: String?
    let existsOnServer: Bool?
}

struct CloudSong: Codable, Identifiable {
    let id: String
    let title: String
    let artist: String?
    let timeSignature: String?
    let signature: String?
    let bpm: Double?
    let key: String?
    let filename: String?
    let downloadUrl: String?
    let cover: String?
    let extractedFolder: String?
    let stems: [CloudSongStem]?
    let date: String?
}

struct CloudCatalogResponse: Codable {
    let status: String?
    let service: String?
    let songs: [CloudSong]?
}

// MARK: - API Error

enum APIError: LocalizedError {
    case invalidURL
    case serverError(String)
    case networkError(Error)
    case unauthorized
    case decodingError

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "La URL del servidor no es válida."
        case .serverError(let message):
            return message
        case .networkError(let error):
            return "Error de red: \(error.localizedDescription)"
        case .unauthorized:
            return "Sesión no válida o expirada."
        case .decodingError:
            return "Respuesta del servidor no comprensible."
        }
    }
}

// MARK: - Backend API Service

final class BackendAPIService {
    static let shared = BackendAPIService()

    private let defaults = UserDefaults.standard
    private let tokenKey = "pulso_auth_token"
    private let serverURLKey = "pulso_server_url"

    private init() {}

    static let defaultURL = "https://stems.tld-list.lat"

    /// Base URL of the backend API (configurable)
    var baseURL: String {
        get {
            defaults.string(forKey: serverURLKey) ?? Self.defaultURL
        }
        set {
            var cleaned = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.hasSuffix("/") {
                cleaned.removeLast()
            }
            defaults.set(cleaned, forKey: serverURLKey)
        }
    }

    /// Active session token
    var authToken: String? {
        get {
            defaults.string(forKey: tokenKey)
        }
        set {
            if let token = newValue {
                defaults.set(token, forKey: tokenKey)
            } else {
                defaults.removeObject(forKey: tokenKey)
            }
        }
    }

    var isAuthenticated: Bool {
        authToken != nil
    }

    // MARK: - Authentication Methods

    /// Inicia sesión con credenciales
    func login(username: String, password: String) async throws -> ServerUser {
        guard let url = URL(string: "\(baseURL)/api/auth/login") else {
            throw APIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "username": username.trimmingCharacters(in: .whitespaces),
            "password": password
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await performRequest(request)

        if let httpRes = response as? HTTPURLResponse, httpRes.statusCode >= 400 {
            let errorMsg = parseErrorMessage(from: data) ?? "Credenciales inválidas."
            throw APIError.serverError(errorMsg)
        }

        do {
            let authRes = try JSONDecoder().decode(AuthResponse.self, from: data)
            if let token = authRes.token {
                self.authToken = token
            }
            guard let user = authRes.user else {
                throw APIError.serverError("No se recibieron datos de usuario.")
            }
            return user
        } catch {
            throw APIError.decodingError
        }
    }

    /// Registra usuario mediante código de invitación
    func register(username: String, password: String, inviteCode: String) async throws -> ServerUser {
        guard let url = URL(string: "\(baseURL)/api/auth/register") else {
            throw APIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "username": username.trimmingCharacters(in: .whitespaces),
            "password": password,
            "invite_code": inviteCode.trimmingCharacters(in: .whitespaces).uppercased()
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await performRequest(request)

        if let httpRes = response as? HTTPURLResponse, httpRes.statusCode >= 400 {
            let errorMsg = parseErrorMessage(from: data) ?? "Error al registrar usuario."
            throw APIError.serverError(errorMsg)
        }

        do {
            let authRes = try JSONDecoder().decode(AuthResponse.self, from: data)
            if let token = authRes.token {
                self.authToken = token
            }
            guard let user = authRes.user else {
                throw APIError.serverError("No se recibieron datos de usuario.")
            }
            return user
        } catch {
            throw APIError.decodingError
        }
    }

    /// Verifica la sesión activa actual con el servidor
    func checkSession() async throws -> ServerUser? {
        guard let token = authToken, !token.isEmpty else {
            return nil
        }
        guard let url = URL(string: "\(baseURL)/api/auth/me") else {
            throw APIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await performRequest(request)

        guard let httpRes = response as? HTTPURLResponse, httpRes.statusCode == 200 else {
            self.authToken = nil
            return nil
        }

        if let meRes = try? JSONDecoder().decode(AuthMeResponse.self, from: data),
           meRes.authenticated, let user = meRes.user {
            return user
        } else {
            self.authToken = nil
            return nil
        }
    }

    /// Cierra la sesión activa
    func logout() async {
        if let token = authToken, let url = URL(string: "\(baseURL)/api/auth/logout") {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            _ = try? await performRequest(request)
        }
        self.authToken = nil
    }

    // MARK: - Cloud Catalog & Song Download Methods

    /// Obtiene el catálogo de canciones disponibles en la nube
    func fetchCatalog() async throws -> [CloudSong] {
        guard let url = URL(string: "\(baseURL)/api/songs") else {
            throw APIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await performRequest(request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.serverError("Error al obtener canciones del servidor")
        }

        // 1. Intentar decodificar como array directo de CloudSong
        if let list = try? JSONDecoder().decode([CloudSong].self, from: data) {
            return list
        }

        // 2. Intentar decodificar como objeto catálogo { "songs": [...] }
        if let cat = try? JSONDecoder().decode(CloudCatalogResponse.self, from: data), let songs = cat.songs {
            return songs
        }

        // 3. Fallback directo a /catalog.json
        if let catUrl = URL(string: "\(baseURL)/catalog.json") {
            let catReq = URLRequest(url: catUrl)
            if let (catData, _) = try? await performRequest(catReq),
               let cat = try? JSONDecoder().decode(CloudCatalogResponse.self, from: catData),
               let songs = cat.songs {
                return songs
            }
        }
        return []
    }

    /// Descarga un stem individual directamente al directorio local de la canción
    private lazy var stemDownloadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    enum StemDownloadError: Error {
        case retryable(statusCode: Int, retryAfter: TimeInterval, message: String)
        case invalidFileSize(expected: Int64, actual: Int64)
    }

    func downloadStem(from remoteURL: URL, to destinationURL: URL) async throws {
        let (tempURL, response) = try await stemDownloadSession.download(from: remoteURL)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.serverError("Respuesta inválida (\(remoteURL.lastPathComponent))")
        }
        if http.statusCode == 503 || http.statusCode == 429 || (500...599).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: tempURL)
            let retryAfter = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 5.0
            throw StemDownloadError.retryable(
                statusCode: http.statusCode,
                retryAfter: max(1.0, retryAfter),
                message: "HTTP \(http.statusCode) en \(remoteURL.lastPathComponent)"
            )
        }
        guard (200...299).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw APIError.serverError("Error HTTP \(http.statusCode) al descargar \(remoteURL.lastPathComponent)")
        }
        let actualSize = Int64((try? tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let expectedSize = http.expectedContentLength
        if expectedSize > 0 && actualSize != expectedSize {
            try? FileManager.default.removeItem(at: tempURL)
            throw StemDownloadError.invalidFileSize(expected: expectedSize, actual: actualSize)
        }
        let folder = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try? FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: destinationURL)
    }

    // MARK: - Setlists API

    /// Obtiene las setlists disponibles para la cuenta activa en el servidor
    func fetchSetlists() async throws -> [SetlistItem] {
        guard let url = URL(string: "\(baseURL)/api/setlists") else {
            throw APIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await performRequest(request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let msg = parseErrorMessage(from: data) ?? "Error al cargar setlists del servidor"
            throw APIError.serverError(msg)
        }
        return try JSONDecoder().decode([SetlistItem].self, from: data)
    }

    /// Guarda las setlists en el servidor
    @discardableResult
    func saveSetlists(_ setlists: [SetlistItem]) async throws -> [String] {
        guard let url = URL(string: "\(baseURL)/api/setlists") else {
            throw APIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(setlists)
        let (data, response) = try await performRequest(request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let msg = parseErrorMessage(from: data) ?? "Error al guardar setlists en el servidor"
            throw APIError.serverError(msg)
        }
        // Setlists que el servidor no modificó por falta de permiso (p. ej. del equipo, siendo miembro)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let skipped = json["skipped"] as? [String] {
            return skipped
        }
        return []
    }

    // MARK: - Multitrack Upload API

    /// Sube un archivo .zip de multitrack con sus metadatos y mapeo de stems al servidor (usa chunks de 8 MB si pesa > 8 MB)
    func uploadSong(
        title: String,
        artist: String,
        bpm: Double,
        key: String,
        zipData: Data,
        zipFilename: String,
        coverData: Data? = nil,
        stemsMappingJson: String? = nil
    ) async throws -> CloudSong {
        struct UploadResponse: Codable {
            let status: String?
            let message: String?
            let song: CloudSong?
        }

        let chunkSize = 8 * 1024 * 1024
        if zipData.count > chunkSize {
            let uploadId = "ios_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6))"
            let totalChunks = Int(ceil(Double(zipData.count) / Double(chunkSize)))
            guard let chunkUrl = URL(string: "\(baseURL)/api/upload-chunk") else {
                throw APIError.invalidURL
            }
            var lastData = Data()
            for idx in 0..<totalChunks {
                let start = idx * chunkSize
                let end = min(start + chunkSize, zipData.count)
                let slice = zipData.subdata(in: start..<end)
                let boundary = "Boundary-\(UUID().uuidString)"
                var req = URLRequest(url: chunkUrl)
                req.httpMethod = "POST"
                req.timeoutInterval = 300.0
                req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

                var body = Data()
                func addField(_ name: String, _ value: String) {
                    body.append("--\(boundary)\r\n".data(using: .utf8)!)
                    body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
                    body.append("\(value)\r\n".data(using: .utf8)!)
                }
                addField("uploadId", uploadId)
                addField("chunkIndex", String(idx))
                addField("totalChunks", String(totalChunks))
                if idx == totalChunks - 1 {
                    addField("title", title)
                    addField("artist", artist)
                    addField("bpm", String(bpm))
                    addField("key", key)
                    if let mapping = stemsMappingJson { addField("stems", mapping) }
                    if let cover = coverData {
                        body.append("--\(boundary)\r\n".data(using: .utf8)!)
                        body.append("Content-Disposition: form-data; name=\"cover\"; filename=\"cover.jpg\"\r\n".data(using: .utf8)!)
                        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
                        body.append(cover)
                        body.append("\r\n".data(using: .utf8)!)
                    }
                }
                body.append("--\(boundary)\r\n".data(using: .utf8)!)
                body.append("Content-Disposition: form-data; name=\"chunk\"; filename=\"part_\(idx)\"\r\n".data(using: .utf8)!)
                body.append("Content-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
                body.append(slice)
                body.append("\r\n".data(using: .utf8)!)
                body.append("--\(boundary)--\r\n".data(using: .utf8)!)
                req.httpBody = body

                let (data, response) = try await performRequest(req)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    let msg = parseErrorMessage(from: data) ?? "Error en fragmento \(idx + 1)/\(totalChunks)"
                    throw APIError.serverError(msg)
                }
                lastData = data
            }
            if let upRes = try? JSONDecoder().decode(UploadResponse.self, from: lastData), let song = upRes.song {
                return song
            }
            return try JSONDecoder().decode(CloudSong.self, from: lastData)
        }

        guard let url = URL(string: "\(baseURL)/api/upload") else {
            throw APIError.invalidURL
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 300.0 // 5 minutos para subidas grandes
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()

        func addFormField(name: String, value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        addFormField(name: "title", value: title)
        addFormField(name: "artist", value: artist)
        addFormField(name: "bpm", value: String(bpm))
        addFormField(name: "key", value: key)
        if let mapping = stemsMappingJson {
            addFormField(name: "stems", value: mapping)
        }

        if let cover = coverData {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"cover\"; filename=\"cover.jpg\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
            body.append(cover)
            body.append("\r\n".data(using: .utf8)!)
        }

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(zipFilename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/zip\r\n\r\n".data(using: .utf8)!)
        body.append(zipData)
        body.append("\r\n".data(using: .utf8)!)

        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response) = try await performRequest(request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let msg = parseErrorMessage(from: data) ?? "Error al subir multitrack al servidor"
            throw APIError.serverError(msg)
        }

        if let upRes = try? JSONDecoder().decode(UploadResponse.self, from: data), let song = upRes.song {
            return song
        }
        return try JSONDecoder().decode(CloudSong.self, from: data)
    }

    // MARK: - Internal HTTP Helper

    private func performRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var req = request
        if req.timeoutInterval == 60.0 {
            req.timeoutInterval = 15.0
        }

        if req.value(forHTTPHeaderField: "Authorization") == nil, let token = authToken {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            return try await URLSession.shared.data(for: req)
        } catch {
            throw APIError.networkError(error)
        }
    }

    private func parseErrorMessage(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? String {
            return error
        }
        return nil
    }

    // MARK: - Redundancia A/B

    struct RedundancyJumpDTO: Codable {
        let sessionId: String
        let type: String
        let seq: Int
        let executeAt: Int
        let songId: String
        let sectionId: String
    }

    struct RedundancyResponseDTO: Codable {
        let code: String
        let primary: Bool
        let connected: Bool
        let now: Int64
        let start: Int64?
        let startPos: Double?
        let playing: Bool?
        let jump: RedundancyJumpDTO?
        let ack: Bool?
        let activeRole: String?
        let isAudioActive: Bool?
        let autoFailover: Bool?
        let epoch: Int?
        let songId: String?
        let fingerprint: String?
    }

    func postRedundancy(
        action: String,
        code: String,
        device: String,
        fingerprint: String,
        songId: String,
        extra: [String: Any] = [:]
    ) async throws -> RedundancyResponseDTO {
        guard let url = URL(string: "\(baseURL)/api/redundancy") else {
            throw APIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: Any] = [
            "action": action,
            "code": code,
            "device": device,
            "fingerprint": fingerprint,
            "songId": songId
        ]
        for (k, v) in extra {
            payload[k] = v
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await performRequest(req)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.serverError("Respuesta inválida del servidor")
        }
        guard http.statusCode == 200 else {
            let msg = parseErrorMessage(from: data) ?? "Error HTTP \(http.statusCode)"
            throw APIError.serverError(msg)
        }
        return try JSONDecoder().decode(RedundancyResponseDTO.self, from: data)
    }
}
