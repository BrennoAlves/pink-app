import AppKit
import SwiftUI

enum Fase: String {
    case parado, buscando, pensando, transcrevendo, gravando, ata, sucesso, erro

    var ativo: Bool { ![.parado, .sucesso, .erro].contains(self) }

    var frases: [String] {
        switch self {
        case .parado: return ["Manda.", "O que vamos tramar hoje?", "Tô de olho.", "Pode falar, eu guardo."]
        case .buscando: return ["Farejando o cofre...", "Revirando gavetas alheias...", "Interrogando as notas...", "Seguindo o rastro de queijo..."]
        case .pensando: return ["Tramando...", "Esfregando as patinhas...", "Calculando o próximo golpe...", "Consultando o conselho do mal..."]
        case .transcrevendo: return ["Decifrando seus resmungos...", "Traduzindo áudio de WhatsApp...", "Ouvindo de novo, pra ter certeza..."]
        case .gravando: return ["Tô ouvindo tudo. Hehehe.", "Gravando provas...", "Cada palavra vai pro dossiê..."]
        case .ata: return ["Montando o dossiê da reunião...", "Separando quem prometeu o quê..."]
        case .sucesso: return ["Guardado. Nunca mais esqueço.", "Muahaha, feito.", "Mais um segredo no cofre."]
        case .erro: return ["Argh! Deu ruim.", "Alguém sabotou meu plano.", "Hmpf. Tenta de novo."]
        }
    }
}

/// Estado compartilhado entre barra, ilha e mascote.
@MainActor
final class Estado: ObservableObject {
    static let shared = Estado()

    @Published private(set) var fase: Fase = .parado
    @Published private(set) var status: String = ""
    @Published var fala: String = "Manda."
    @Published var inicio: Date?
    @Published var progresso: Double?
    @Published var nivel: Float?
    @Published var resultadoCurto: String = ""
    @Published var visivelIlha = false
    @Published var tremer = 0
    @Published var pendenciasAbertas: Int?
    @Published var cobrarHoje: [Pendencia] = []
    @Published var modoAtual: Modo = .perguntar

    private var ultimaFrase: [Fase: String] = [:]
    private var rotacao: Timer?
    private var esconder: Timer?

    func sortear(_ f: Fase) -> String {
        let opcoes = f.frases.filter { $0 != ultimaFrase[f] }
        let s = opcoes.randomElement() ?? f.frases[0]
        ultimaFrase[f] = s
        return s
    }

    /// Muda a fase. Fases ativas mostram a ilha; sucesso e erro somem 3 s depois.
    func entrar(_ f: Fase, resultado: String? = nil) {
        let mudou = f != fase
        let vinhaAtivo = fase.ativo
        fase = f
        if mudou || status.isEmpty { status = sortear(f) }
        if let resultado { resultadoCurto = resultado }
        esconder?.invalidate()
        rotacao?.invalidate()
        switch f {
        case .parado:
            visivelIlha = false
            inicio = nil; progresso = nil; nivel = nil
        case .sucesso, .erro:
            fala = status
            progresso = nil; nivel = nil
            if f == .erro { tremer += 1 }
            visivelIlha = Prefs.shared.mostrarIlha
            esconder = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !Ilha.shared.expandida else { return }
                    self.entrar(.parado)
                }
            }
        default:
            // o cronômetro conta a operação inteira; gravar sempre começa do zero
            if (mudou && !vinhaAtivo) || (f == .gravando && mudou) || inicio == nil { inicio = Date() }
            fala = status
            visivelIlha = Prefs.shared.mostrarIlha
            rotacao = Timer.scheduledTimer(withTimeInterval: 3.2, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.fase.ativo else { return }
                    self.status = self.sortear(self.fase)
                    self.fala = self.status
                }
            }
        }
    }

    func falar(_ s: String) { fala = s }

    func erro(_ mensagem: String) {
        entrar(.erro, resultado: mensagem)
    }

    func atualizarPendencias() {
        Task {
            async let todas = Cerebro.abertas()
            async let hoje = Cerebro.abertas(hoje: true)
            let (t, h) = await (todas, hoje)
            self.pendenciasAbertas = t.erro == nil ? t.total : nil
            self.cobrarHoje = h.lista
            MenuBarra.shared.redesenhar()
        }
    }
}
