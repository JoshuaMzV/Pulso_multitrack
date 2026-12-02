import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
