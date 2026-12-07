import AppKit
import UserNotifications

/// Notificação do macOS com botão "Gravar" quando uma chamada começa. Aparece por cima até de tela cheia,
/// onde a ilha não aparece.
@MainActor
enum Notificacoes {
    static let categoria = "chamada"

    final class Delegado: NSObject, UNUserNotificationCenterDelegate {
        nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
                                                withCompletionHandler feito: @escaping () -> Void) {
            let acao = r.actionIdentifier
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Ilha.shared.chamadaAcabou()
                    if acao == "gravar" || acao == UNNotificationDefaultActionIdentifier {
                        GravadorJanela.shared.comecar(tipo: .reuniao)
                    }
                }
            }
            feito()
        }

        nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                                withCompletionHandler feito: @escaping (UNNotificationPresentationOptions) -> Void) {
            feito([.banner, .sound])
        }
    }

    static let delegado = Delegado()

    static func ligar() {
        let c = UNUserNotificationCenter.current()
        c.delegate = delegado
        let gravar = UNNotificationAction(identifier: "gravar", title: "Gravar", options: [])
        let nao = UNNotificationAction(identifier: "agora-nao", title: "Agora não", options: [])
        c.setNotificationCategories([UNNotificationCategory(identifier: categoria, actions: [gravar, nao], intentIdentifiers: [])])
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func chamada(_ app: String?) {
        let n = UNMutableNotificationContent()
        n.title = app.map { "Chamada no \($0)" } ?? "Chamada começou"
        n.body = "Quer que eu grave e monte a ata? Eu fico quietinho ouvindo."
        n.categoryIdentifier = categoria
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "chamada", content: n, trigger: nil))
    }

    static func limpar() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["chamada"])
    }
}
