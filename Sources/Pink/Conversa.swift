import AVFoundation
import Foundation

struct Mensagem: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var deMim: Bool
    var texto: String
    var notas: [String] = []
    var quando = Date()
}

/// Bate-papo de ida e volta com o Pink sobre o cérebro. Lembra a conversa (fica em disco),
/// responde em texto e, se o Brenno quiser, em voz. "Guardar" manda um trecho pro Anotar, que passa pela revisão.
@MainActor
final class Conversa: ObservableObject {
    static let shared = Conversa()

    @Published private(set) var mensagens: [Mensagem] = []
    @Published var texto = ""
    @Published private(set) var pensando = false
    @Published private(set) var parcial = ""
    @Published private(set) var ouvindo = false
    @Published var erro: String?

    private let ia: ConsultaIA
    private let voz = AVSpeechSynthesizer()
    private var url: URL { Armazem.pasta.appendingPathComponent("conversa.json") }

    init(ia: ConsultaIA = ClaudeCLI()) {
        self.ia = ia
        mensagens = Armazem.ler([Mensagem].self, url) ?? []
    }

    private func salvar() { Armazem.escrever(Array(mensagens.suffix(300)), url) }

    func enviar(_ t: String? = nil) {
        let q = (t ?? texto).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !pensando else { return }
        texto = ""
        erro = nil
        mensagens.append(Mensagem(deMim: true, texto: q))
        salvar()
        pensando = true
        parcial = ""
        let prompt = Conversa.prompt(q, historico: Array(mensagens.dropLast().suffix(12)))
        Task {
            defer { pensando = false; parcial = "" }
            do {
                let r = try await ia.rodar(prompt, aoTexto: { [weak self] t in self?.parcial = Resposta.ler(t).texto }, aoFerramenta: { _ in })
                let lida = Resposta.ler(r)
                mensagens.append(Mensagem(deMim: false, texto: lida.texto, notas: lida.notas))
                salvar()
                if Prefs.shared.falarRespostas { falar(lida.texto) }
            } catch {
                if (error as? ErroIA) != .cancelado { erro = error.localizedDescription }
            }
        }
    }

    func cancelar() { ia.cancelar(); pensando = false }

    func limpar() { mensagens = []; salvar() }

    /// Manda o trecho pro Anotar: vira fatos e pendências pra revisar, nada grava sozinho.
    func guardar(_ m: Mensagem) {
        let p = PainelModelo.shared
        p.escolher(.anotar)
        p.extrair(Prompts.anotar(m.texto), para: .anotar, origem: m.texto)
        Painel.shared.mostrar(.anotar)
    }

    func falar(_ t: String) {
        voz.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: t)
        u.voice = AVSpeechSynthesisVoice(language: "pt-BR")
        voz.speak(u)
    }

    // MARK: segurar e falar

    func comecarFala() {
        guard !Gravador.shared.gravando else { return }
        Task {
            do {
                try await Gravador.shared.comecar(sufixo: "conversa", pedacos: false)
                ouvindo = true
                Estado.shared.entrar(.gravando)
            } catch { erro = error.localizedDescription }
        }
    }

    func pararFala() {
        guard ouvindo else { return }
        ouvindo = false
        Task {
            guard let u = await Gravador.shared.parar() else { return }
            Estado.shared.entrar(.transcrevendo)
            do {
                let t = try await Transcricao.transcrever(u)
                // a fala da conversa não precisa ficar guardada
                for ext in ["m4a", "txt", "trechos.json"] {
                    try? FileManager.default.removeItem(at: u.deletingPathExtension().appendingPathExtension(ext))
                }
                Estado.shared.entrar(.parado)
                if !t.isEmpty { enviar(t) }
            } catch {
                erro = error.localizedDescription
                Estado.shared.erro(error.localizedDescription)
            }
        }
    }

    static func prompt(_ q: String, historico: [Mensagem]) -> String {
        let antes = historico.map { "\($0.deMim ? "Brenno" : "Pink"): \($0.texto)" }.joined(separator: "\n")
        return """
        Você está numa conversa com o Brenno. Responda a última fala dele, curto e no jeito dele, usando o cérebro quando precisar.
        Se ele falar de uma pessoa, comece pela relação e pelo clima de agora (seção Comigo).
        \(Resposta.pedidoFontes)

        \(antes.isEmpty ? "" : "Conversa até aqui\n<<<\n\(antes)\n>>>\n")
        Brenno agora: \(q)
        """
    }
}
