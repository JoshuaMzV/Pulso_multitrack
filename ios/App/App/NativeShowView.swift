import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CoreImage.CIFilterBuiltins
import AVFoundation

/// Root View combining Header and Modern Show or Mixer mode
struct PulsoRootView: View {
    @StateObject private var vm = ShowViewModel()
    /// Reporte del cierre anterior (si lo hubo), para copiarlo y enviarlo
    @State private var crashReport: String? = CrashDiagnostics.pendingReport

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // App Header (Transport, Time, Bars, Mode Switcher)
                AppHeaderView(vm: vm)
                    // Aviso de setlists (en otra vista que el aviso de cierre: iOS 16 no siempre muestra
                    // dos .alert colocados sobre la misma vista)
                    .alert("Setlists", isPresented: Binding(
                        get: { vm.setlistNotice != nil },
                        set: { if !$0 { vm.setlistNotice = nil } }
                    )) {
                        // Solo cuando el aviso es por una setlist del equipo que este usuario no puede editar
                        if !vm.setlist.isEditable {
                            Button("Guardar como mía") {
                                vm.setlistNotice = nil
                                vm.saveAsPersonalCopy()
                            }
                        }
                        Button("Entendido", role: .cancel) { vm.setlistNotice = nil }
                    } message: {
                        Text(vm.setlistNotice ?? "")
                    }

                // Content View (SHOW or EDICIÓN)
                if vm.mode == .show {
                    ModernShowView(vm: vm)
                } else {
                    EditionView(vm: vm)
                }
            }

            // Cloud Catalog Modal ("CATÁLOGO DE MULTITRACKS EN LA NUBE")
            if vm.showingCloudCatalogModal {
                CloudCatalogModalView(vm: vm)
                    .transition(.opacity)
            }

            // Add Song Choice Modal (Nube vs Local)
            if vm.showingAddSongModal {
                AddSongChoiceModalView(vm: vm)
                    .transition(.opacity)
            }

            // Setlist Selector Modal ("SETLISTS EN SERVIDOR")
            if vm.showingSetlistSelectorModal {
                SetlistSelectorModalView(vm: vm)
                    .transition(.opacity)
            }

            // Upload Song Wizard Modal ("SUBIR NUEVA CANCIÓN AL SERVIDOR")
            if vm.showingUploadSongWizard {
                UploadSongModalView(vm: vm)
                    .transition(.opacity)
            }

            // Transpose Modal ("TRANSPONER CANCIÓN")
            if vm.showingTransposeDialog {
                TransposeDialogView(vm: vm, isPresented: $vm.showingTransposeDialog)
                    .transition(.opacity)
            }

            // Panel de EQ (stem o master)
            if let eqStem = vm.eqEditingStemId {
                EQPanelView(vm: vm, stemId: eqStem)
                    .transition(.opacity)
            }

            // Borrar descargas (dejar el dispositivo en cero)
            if vm.showingWipeModal {
                WipeLocalDataModalView(vm: vm)
                    .transition(.opacity)
            }

            // Auth Modal ("ACCESO PULSO")
            if vm.showingAuthModal {
                AuthModalView(vm: vm)
                    .transition(.opacity)
            }

            // Redundancy A/B Modal
            if vm.showRedundancyModal {
                RedundancyModalView(vm: vm)
                    .transition(.opacity)
            }
        }
        .fileImporter(
            isPresented: $vm.showingLocalFilePicker,
            allowedContentTypes: [.zip, .audio],
            allowsMultipleSelection: true
        ) { result in
            vm.handleLocalFilesImported(result)
        }
        .animation(.easeInOut(duration: 0.2), value: vm.showingAuthModal)
        .animation(.easeInOut(duration: 0.2), value: vm.showingCloudCatalogModal)
        .animation(.easeInOut(duration: 0.2), value: vm.showingAddSongModal)
        .animation(.easeInOut(duration: 0.2), value: vm.showingSetlistSelectorModal)
        .animation(.easeInOut(duration: 0.2), value: vm.showingUploadSongWizard)
        .animation(.easeInOut(duration: 0.2), value: vm.showingTransposeDialog)
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .background(PulsoTheme.bg.ignoresSafeArea())
        // Esta vista vive dentro de un UIHostingController hijo: `.preferredColorScheme` no llega a la
        // ventana en ese caso, así que el tema se aplica también directamente a las ventanas de la app
        .onAppear { Self.applyInterfaceStyle(dark: vm.isDarkMode) }
        .alert("La app se cerró inesperadamente", isPresented: Binding(
            get: { crashReport != nil },
            set: { if !$0 { crashReport = nil; CrashDiagnostics.clearPendingReport() } }
        )) {
            Button("Copiar reporte") {
                UIPasteboard.general.string = crashReport
                crashReport = nil
                CrashDiagnostics.clearPendingReport()
            }
            Button("Cerrar", role: .cancel) {
                crashReport = nil
                CrashDiagnostics.clearPendingReport()
            }
        } message: {
            Text("Se guardó el motivo del cierre. Pulsa «Copiar reporte» y pégalo en el chat para corregirlo.")
        }
        .onChange(of: vm.isDarkMode) { dark in Self.applyInterfaceStyle(dark: dark) }
    }

    /// Fuerza claro/oscuro en todas las ventanas (incluye colores dinámicos de UIKit y controles del sistema)
    static func applyInterfaceStyle(dark: Bool) {
        let style: UIUserInterfaceStyle = dark ? .dark : .light
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

/// Root UIViewController for iOS SceneDelegate
final class NativeShowView: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.dynamic(dark: 0x111111, light: 0xF5F3EB)

        let hosting = UIHostingController(rootView: PulsoRootView())
        addChild(hosting)
        view.addSubview(hosting.view)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hosting.didMove(toParent: self)
    }

    override var prefersStatusBarHidden: Bool { true }
}

// MARK: - Modal de Redundancia A/B + QR

struct RedundancyModalView: View {
    @ObservedObject var vm: ShowViewModel
    @State private var codeInput: String = ""
    @State private var showingScanner: Bool = false
    @State private var selectedSectionIdx: Int = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.68)
                .ignoresSafeArea()
                .onTapGesture { vm.showRedundancyModal = false }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Redundancia A/B en vivo")
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundColor(PulsoTheme.ink)
                    Spacer()
                    Button(action: { vm.showRedundancyModal = false }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(PulsoTheme.textDim)
                            .padding(6)
                    }
                }

                Text("Carga la misma canción en ambos equipos (misma cuenta o grupo). Crea sala en el Principal o escanea/escribe el código en el Respaldo.")
                    .font(.system(size: 12))
                    .foregroundColor(PulsoTheme.textDim)

                HStack(spacing: 8) {
                    TextField("Código (ej. A1B2C3)", text: $codeInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .padding(8)
                        .background(PulsoTheme.blackBox)
                        .cornerRadius(6)
                        .foregroundColor(PulsoTheme.ink)

                    Button("Crear") { vm.createRedundancyRoom() }
                        .buttonStyle(.borderedProminent)
                        .tint(PulsoTheme.amber)

                    Button("Unirse") { vm.joinRedundancyRoom(rawCode: codeInput) }
                        .buttonStyle(.bordered)

                    Button(action: { showingScanner.toggle() }) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 16, weight: .bold))
                    }
                    .buttonStyle(.bordered)
                }

                if showingScanner {
                    QRScannerView { raw in
                        showingScanner = false
                        codeInput = raw
                        vm.joinRedundancyRoom(rawCode: raw)
                    }
                    .frame(height: 170)
                    .cornerRadius(8)
                    .clipped()
                }

                if vm.isRedundancyLinked, let qrImage = generateQRCode(from: "PULSO:AB:\(vm.redundancyCode)") {
                    HStack(spacing: 14) {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 112, height: 112)
                            .background(Color.white)
                            .cornerRadius(6)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("CÓDIGO DE SALA")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(PulsoTheme.textDim)
                            Text(vm.redundancyCode)
                                .font(.system(size: 24, weight: .heavy, design: .monospaced))
                                .foregroundColor(PulsoTheme.amber)
                            Text(vm.redundancyStatus)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(PulsoTheme.ink)
                        }
                    }
                } else {
                    Text(vm.redundancyStatus)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(PulsoTheme.textDim)
                }

                if vm.isRedundancyLinked {
                    Text(vm.redundancyIsAudioActive
                         ? "🔊 SALIDA ACTIVA (sonando en PA y audífonos)"
                         : "🔇 RESPALDO SILENCIOSO (reproduciendo sin salida)")
                        .font(.system(size: 12.5, weight: .heavy))
                        .foregroundColor(vm.redundancyIsAudioActive ? Color.green : PulsoTheme.amber)

                    HStack(spacing: 8) {
                        Button("Iniciar ambos") { vm.redundancyStart() }
                            .buttonStyle(.borderedProminent)
                            .tint(PulsoTheme.amber)
                            .disabled(!vm.redundancyIsAudioActive || !vm.redundancyConnected || vm.redundancyPlaying)

                        Button("Detener") { vm.redundancyStop() }
                            .buttonStyle(.bordered)
                            .disabled(!vm.redundancyIsAudioActive || !vm.redundancyPlaying)

                        Button("Switch A↔B") { vm.redundancyTakeover() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.blue)
                            .disabled(!vm.redundancyConnected)
                    }

                    Toggle("Auto-respaldo si se cae el equipo activo", isOn: Binding(
                        get: { vm.redundancyAutoFailover },
                        set: { vm.setRedundancyAutoFailover($0) }
                    ))
                    .font(.system(size: 12))
                    .foregroundColor(PulsoTheme.ink)

                    if !vm.currentSong.sections.isEmpty {
                        HStack(spacing: 8) {
                            Picker("Sección", selection: $selectedSectionIdx) {
                                ForEach(vm.currentSong.sections.indices, id: \.self) { idx in
                                    Text(vm.currentSong.sections[idx].name).tag(idx)
                                }
                            }
                            .pickerStyle(.menu)

                            Button("Programar salto") { vm.redundancyJump(sectionIndex: selectedSectionIdx) }
                                .buttonStyle(.bordered)
                                .disabled(!vm.redundancyIsAudioActive || !vm.redundancyConnected || !vm.isPlaying)

                            Spacer()

                            Button("Desvincular") { vm.leaveRedundancyRoom() }
                                .buttonStyle(.bordered)
                                .foregroundColor(.red)
                        }
                    } else {
                        Button("Desvincular") { vm.leaveRedundancyRoom() }
                            .buttonStyle(.bordered)
                            .foregroundColor(.red)
                    }
                }

                if let err = vm.redundancyError {
                    Text(err)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.red)
                }
            }
            .padding(18)
            .frame(maxWidth: 460)
            .background(PulsoTheme.raise)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PulsoTheme.line2, lineWidth: 1))
            .cornerRadius(12)
            .padding(20)
        }
        .onAppear {
            if codeInput.isEmpty && !vm.redundancyCode.isEmpty {
                codeInput = vm.redundancyCode
            }
        }
    }

    func generateQRCode(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgimg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgimg)
    }
}

struct QRScannerView: UIViewControllerRepresentable {
    let onScanned: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScanned: onScanned) }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        let session = AVCaptureSession()
        context.coordinator.session = session

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return controller
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(context.coordinator, queue: DispatchQueue.main)
            output.metadataObjectTypes = [.qr]
        }

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = CGRect(x: 0, y: 0, width: 420, height: 170)
        preview.videoGravity = .resizeAspectFill
        controller.view.layer.addSublayer(preview)

        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coordinator) {
        coordinator.session?.stopRunning()
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let onScanned: (String) -> Void
        var session: AVCaptureSession?
        private var didScan = false

        init(onScanned: @escaping (String) -> Void) { self.onScanned = onScanned }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !didScan,
                  let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = obj.stringValue else { return }
            didScan = true
            session?.stopRunning()
            onScanned(value)
        }
    }
}
