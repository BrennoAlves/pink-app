import AppKit
import AVFoundation

/// O Pink só precisa do Microfone. O macOS só põe o app na lista de Ajustes depois que ele pede,
/// então o Pink pede sozinho ao abrir e mostra o caminho quando foi negado.
@MainActor
final class Permissoes: ObservableObject {
    static let shared = Permissoes()

    enum Situacao { case liberado, naoPedido, negado }

    @Published private(set) var microfone: Situacao = .naoPedido

    func atualizar() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microfone = .liberado
        case .notDetermined: microfone = .naoPedido
        default: microfone = .negado
        }
    }

    /// Chamado ao abrir o app: se nunca pediu, pede agora.
    func pedirSeNuncaPediu() {
        atualizar()
        if microfone == .naoPedido { pedirMicrofone() }
    }

    func pedirMicrofone() {
        atualizar()
        switch microfone {
        case .liberado: return
        case .negado: abrirAjustesMicrofone()
        case .naoPedido:
            NSApp.activate(ignoringOtherApps: true)
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                Task { @MainActor in
                    self.atualizar()
                    Estado.shared.falar(ok ? "Agora eu ouço tudo. Hehehe." : "Sem microfone eu fico surdo. Libera nos Ajustes.")
                }
            }
        }
    }

    /// O macOS guarda a permissão em memória enquanto o app está aberto; depois de liberar nos Ajustes
    /// o Pink precisa reabrir pra enxergar.
    func reabrir() {
        let caminho = Bundle.main.bundlePath.replacingOccurrences(of: "'", with: "'\\''")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.6; /usr/bin/open '\(caminho)'"]
        try? p.run()
        NSApp.terminate(nil)
    }

    func abrirAjustesMicrofone() {
        let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        NSWorkspace.shared.open(u)
    }

    var texto: String {
        switch microfone {
        case .liberado: return "liberado"
        case .naoPedido: return "ainda não pedido"
        case .negado: return "negado, libere nos Ajustes"
        }
    }
}
