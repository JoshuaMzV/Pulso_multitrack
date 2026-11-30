import Foundation
import Darwin

/// Diagnóstico de cierres sin Xcode: guarda en Documentos la salida de consola de la sesión (incluye el
/// mensaje exacto de los errores fatales de Swift, que el runtime escribe en stderr justo antes de cerrar),
/// las excepciones de Objective-C y las señales (accesos a memoria inválidos) con su pila de llamadas.
/// Al abrir de nuevo, si la sesión anterior terminó en un cierre, la app muestra el reporte para copiarlo.
enum CrashDiagnostics {
    private static let fileManager = FileManager.default
    private static var documents: URL { fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private static var currentURL: URL { documents.appendingPathComponent("pulso-sesion-actual.log") }
    private static var previousURL: URL { documents.appendingPathComponent("pulso-sesion-anterior.log") }

    /// Descriptor del registro para los manejadores de señales (solo funciones seguras dentro de ellos)
    private static var logFD: Int32 = -1
    /// Reporte de la sesión anterior si terminó en un cierre (se lee una vez al arrancar)
    private(set) static var pendingReport: String?

    /// Llamar lo antes posible al arrancar (AppDelegate)
    static func install() {
        // 1. La sesión anterior pasa a "anterior"; si terminó en cierre, se prepara el reporte
        if fileManager.fileExists(atPath: currentURL.path) {
            try? fileManager.removeItem(at: previousURL)
            try? fileManager.moveItem(at: currentURL, to: previousURL)
        }
        if let previous = try? String(contentsOf: previousURL, encoding: .utf8), looksLikeCrash(previous) {
            pendingReport = summarize(previous)
        }

        // 2. stdout y stderr de esta sesión al archivo (sin búfer, para no perder nada al cerrarse)
        fileManager.createFile(atPath: currentURL.path, contents: nil)
        _ = freopen(currentURL.path, "a", stdout)
        _ = freopen(currentURL.path, "a", stderr)
        setvbuf(stdout, nil, _IONBF, 0)
        setvbuf(stderr, nil, _IONBF, 0)
        logFD = fileno(stderr)

        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))"
        print("=== PULSO sesión \(Date()) · versión \(version) · iOS \(ProcessInfo.processInfo.operatingSystemVersionString) ===")

        // 3. Excepciones de Objective-C (UIKit/SwiftUI): nombre, motivo y pila
        NSSetUncaughtExceptionHandler { exception in
            print("!!! EXCEPCIÓN \(exception.name.rawValue): \(exception.reason ?? "sin motivo")")
            exception.callStackSymbols.prefix(40).forEach { print("    \($0)") }
        }

        // 4. Señales: errores fatales de Swift (SIGTRAP), abortos y accesos inválidos a memoria
        for sig in [SIGTRAP, SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE] {
            _ = signal(sig) { received in
                let fd = CrashDiagnostics.logFD
                if fd >= 0 {
                    let header = "!!! SEÑAL \(received) — pila de llamadas:\n"
                    header.withCString { _ = write(fd, $0, strlen($0)) }
                    var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
                    let count = backtrace(&frames, 64)
                    backtrace_symbols_fd(&frames, count, fd)
                }
                // Restaurar el comportamiento por defecto y volver a lanzar la señal para cerrar normal
                _ = signal(received, SIG_DFL)
                _ = raise(received)
            }
        }
    }

    /// Marca de lo que está haciendo la app (aparece en el reporte justo antes del cierre)
    static func mark(_ step: String) {
        print("[PULSO PASO] \(step)")
    }

    /// Marca solo la primera vez que ocurre (para el inicio del dibujo de cada bloque de la interfaz)
    private static var markedOnce = Set<String>()
    static func markOnce(_ step: String) {
        guard !markedOnce.contains(step) else { return }
        markedOnce.insert(step)
        mark(step)
    }

    /// Descarta el reporte pendiente (tras mostrarlo)
    static func clearPendingReport() {
        pendingReport = nil
        try? fileManager.removeItem(at: previousURL)
    }

    private static func looksLikeCrash(_ log: String) -> Bool {
        log.contains("Fatal error") || log.contains("!!! EXCEPCIÓN") || log.contains("!!! SEÑAL")
            || log.contains("Precondition failed") || log.contains("Assertion failed")
    }

    /// Las últimas líneas útiles: el error, la pila y los pasos previos
    private static func summarize(_ log: String) -> String {
        let lines = log.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let header = lines.first { $0.hasPrefix("=== PULSO sesión") } ?? ""
        let tail = lines.suffix(90)
        return ([header, "…"] + tail).joined(separator: "\n")
    }
}
