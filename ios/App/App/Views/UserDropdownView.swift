import SwiftUI

/// Replica of `.user-dropdown` from PULSO Web
struct UserDropdownView: View {
    @ObservedObject var vm: ShowViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text(vm.currentUser.avatar)
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(PulsoTheme.onAmber)
                    .frame(width: 28, height: 28)
                    .background(PulsoTheme.amber)
                    .cornerRadius(14)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(vm.currentUser.username)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(PulsoTheme.ink)

                        Text(vm.currentUser.role.rawValue)
                            .font(.system(size: 8, weight: .black, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(PulsoTheme.purple)
                            .cornerRadius(3)
                    }

                    Text(vm.isLoggedIn ? "Conectado al servidor" : "Modo local / Desconectado")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(vm.isLoggedIn ? PulsoTheme.green : PulsoTheme.mut)
                }

                Spacer()
            }
            .padding(12)

            Divider().background(PulsoTheme.line)

            if !vm.isLoggedIn {
                // Item 1: Iniciar Sesión
                Button(action: {
                    vm.showingUserDropdown = false
                    vm.showingAuthModal = true
                }) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.right.to.line")
                            .font(.system(size: 12))
                            .foregroundColor(PulsoTheme.amber)
                        Text("Iniciar Sesión")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(PulsoTheme.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                // Item 2: Canjear Invitación
                Button(action: {
                    vm.showingUserDropdown = false
                    vm.showingAuthModal = true
                }) {
                    HStack(spacing: 10) {
                        Image(systemName: "ticket.fill")
                            .font(.system(size: 12))
                            .foregroundColor(PulsoTheme.amber)
                        Text("Canjear Invitación")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(PulsoTheme.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                Divider().background(PulsoTheme.line)
            }

            // Item 3: Tema Claro / Oscuro
            HStack(spacing: 10) {
                Image(systemName: vm.isDarkMode ? "moon.fill" : "sun.max.fill")
                    .font(.system(size: 12))
                    .foregroundColor(PulsoTheme.amber)
                Text(vm.isDarkMode ? "Tema oscuro" : "Tema claro")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(PulsoTheme.ink)
                Spacer()
                Toggle("", isOn: $vm.isDarkMode)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: PulsoTheme.amber))
                    .scaleEffect(0.8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            // Item 3b: PAN (Click y Guía a la derecha / ambos lados)
            HStack(spacing: 10) {
                Image(systemName: "headphones")
                    .font(.system(size: 12))
                    .foregroundColor(vm.isPanSplitEnabled ? PulsoTheme.amber : PulsoTheme.mut)
                VStack(alignment: .leading, spacing: 1) {
                    Text("PAN Click / Guía")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(PulsoTheme.ink)
                    Text(vm.isPanSplitEnabled ? "Click/Guía derecha · Música izq." : "Ambos lados (mono/estéreo)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(vm.isPanSplitEnabled ? PulsoTheme.amber : PulsoTheme.mut)
                }
                Spacer()
                Toggle("", isOn: $vm.isPanSplitEnabled)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: PulsoTheme.amber))
                    .scaleEffect(0.8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            // Borrar descargas: deja el dispositivo en cero (disponible para cualquier usuario)
            Divider().background(PulsoTheme.line)

            Button(action: {
                vm.showingUserDropdown = false
                vm.showingWipeModal = true
            }) {
                HStack(spacing: 10) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundColor(PulsoTheme.red)
                    Text("Borrar descargas")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(PulsoTheme.ink)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            // Item 4: Cerrar Sesión (if logged in)
            if vm.isLoggedIn {
                Divider().background(PulsoTheme.line)

                Button(action: {
                    vm.logout()
                    vm.showingUserDropdown = false
                }) {
                    HStack(spacing: 10) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 12))
                            .foregroundColor(PulsoTheme.red)
                        Text("Cerrar Sesión")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(PulsoTheme.red)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
        .frame(width: 240)
        .background(PulsoTheme.panel)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(PulsoTheme.border, lineWidth: 1)
        )
        .cornerRadius(10)
        .shadow(color: Color.black.opacity(0.6), radius: 16, x: 0, y: 8)
    }
}

/// Confirmación y resultado de "Borrar descargas" (modal propio: en iOS 16 los .alert apilados fallan)
struct WipeLocalDataModalView: View {
    @ObservedObject var vm: ShowViewModel
    @State private var resultMessage: String?

    var body: some View {
        ZStack {
            Color.black.opacity(0.75)
                .ignoresSafeArea()
                .onTapGesture { if !vm.isWipingLocalData { close() } }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: resultMessage == nil ? "trash" : "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(resultMessage == nil ? PulsoTheme.red : PulsoTheme.green)
                    Text(resultMessage == nil ? "BORRAR DESCARGAS" : "LIMPIEZA TERMINADA")
                        .font(.system(size: 14, weight: .black, design: .monospaced))
                        .foregroundColor(PulsoTheme.ink)
                    Spacer()
                }

                if let message = resultMessage {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundColor(PulsoTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Entendido") { close() }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(PulsoTheme.onAmber)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(PulsoTheme.amber)
                            .cornerRadius(6)
                    }
                } else {
                    Text("Se borran de este dispositivo todas las canciones descargadas o importadas, su caché de audio y la última setlist recordada de cada cuenta. La app queda en cero.")
                        .font(.system(size: 12))
                        .foregroundColor(PulsoTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("No se borra nada del servidor: tus setlists y canciones siguen ahí y se vuelven a descargar al elegirlas. Se conservan la sesión, el tema y el EQ del master.")
                        .font(.system(size: 11))
                        .foregroundColor(PulsoTheme.mut)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Spacer()
                        if vm.isWipingLocalData {
                            ProgressView()
                            Text("Borrando…")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(PulsoTheme.mut)
                        } else {
                            Button("Cancelar") { close() }
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(PulsoTheme.ink)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(PulsoTheme.raise)
                                .cornerRadius(6)
                            Button("Borrar todo") {
                                Task { resultMessage = await vm.wipeLocalData() }
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(PulsoTheme.red)
                            .cornerRadius(6)
                        }
                    }
                }
            }
            .padding(20)
            .frame(width: 380)
            .background(PulsoTheme.panel)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PulsoTheme.border, lineWidth: 1))
            .cornerRadius(12)
        }
    }

    private func close() {
        resultMessage = nil
        vm.showingWipeModal = false
    }
}
