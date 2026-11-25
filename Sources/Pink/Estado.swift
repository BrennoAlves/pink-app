import Foundation

enum Fase: String {
    case parado, buscando, pensando, transcrevendo, gravando, ata, sucesso, erro

    var ativo: Bool { ![.parado, .sucesso, .erro].contains(self) }

    var frases: [String] {
        switch self {
        case .parado: return ["Manda.", "O que vamos tramar hoje?", "Tô de olho.", "Pode falar, eu guardo."]
        case .buscando: return ["Farejando o cofre...", "Revirando gavetas alheias...", "Interrogando as notas...", "Seguindo o rastro de queijo..."]
        case .pensando: return ["Tramando...", "Esfregando as patinhas...", "Calculando o próximo golpe...", "Consultando o conselho do mal..."]
        case .transcrevendo: return ["Decifrando seus resmungos...", "Traduzindo áudio de WhatsApp...", "Ouvindo de novo, pra ter certeza..."]
        case .gravando: return ["Tô ouvindo tudo. Hehehe.", "Gravando provas...", "Cada palavra vai pro dossiê...", "Espionando...",
                                "Montando o dossiê...", "Anotando quem prometeu o quê...", "Orelhas em pé...", "Isso vai ser usado contra eles..."]
        case .ata: return ["Montando o dossiê da reunião...", "Separando quem prometeu o quê..."]
        case .sucesso: return ["Guardado. Nunca mais esqueço.", "Muahaha, feito.", "Mais um segredo no cofre."]
        case .erro: return ["Argh! Deu ruim.", "Alguém sabotou meu plano.", "Hmpf. Tenta de novo."]
        }
    }
}

/// O que o Pink está fazendo agora, pra ilha, mascote, rodapé e menu observarem.
/// Só publica: não chama janela nenhuma. Quem muda a fase é o dono da operação (PainelModelo).
@MainActor
final class Estado: ObservableObject {
    static let shared = Estado()

    @Published private(set) var fase: Fase = .parado
    @Published private(set) var status: String = ""
    @Published var fala: String = "Manda."
    @Published private(set) var inicio: Date?
    @Published var progresso: Double?
    @Published private(set) var resultadoCurto: String = ""
    @Published private(set) var tremer = 0
    @Published private(set) var pendenciasAbertas: Int?
    @Published private(set) var cobrarHoje: [Pendencia] = []
    /// "Com outras pessoas": nil até alguém abrir a seção. Fora de todo contador.
    @Published private(set) var comOutras: [GrupoEsperando]?
    @Published private(set) var carregandoComOutras = false

    /// Diz se tem gravação rodando (o AppDelegate liga no Gravador). Enquanto grava, "parado" volta pra "gravando",
    /// pra ilha continuar com as frases de espião.
    var gravandoAgora: () -> Bool = { false }

    /// Quanto sucesso e erro ficam na tela antes de voltar a parado.
    var duracaoDesfecho: TimeInterval = 3

    private var ultimaFrase: [Fase: String] = [:]
    private var rotacao: Timer?
    /// Cada entrar() ganha uma geração; o timer de "voltar a parado" só age se ninguém entrou depois.
    private var geracao = 0

    func sortear(_ f: Fase) -> String {
        let opcoes = f.frases.filter { $0 != ultimaFrase[f] }
        let s = opcoes.randomElement() ?? f.frases[0]
        ultimaFrase[f] = s
        return s
    }

    /// Muda a fase. Sucesso e erro voltam sozinhos a parado depois de `duracaoDesfecho`.
    /// `frase` troca a frase sorteada (ex. "Pronto pra revisar." quando nada foi gravado ainda).
    func entrar(_ f0: Fase, resultado: String? = nil, frase: String? = nil) {
        let f: Fase = (f0 == .parado && gravandoAgora()) ? .gravando : f0
        let mudou = f != fase
        let vinhaAtivo = fase.ativo
        fase = f
        geracao += 1
        let minha = geracao
        if let frase { status = frase } else if mudou || status.isEmpty { status = sortear(f) }
        if let resultado { resultadoCurto = resultado }
        rotacao?.invalidate()
        switch f {
        case .parado:
            inicio = nil; progresso = nil
        case .sucesso, .erro:
            fala = status
            progresso = nil
            if f == .erro { tremer += 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + duracaoDesfecho) { [weak self] in
                guard let self, self.geracao == minha else { return }
                self.entrar(.parado)
            }
        default:
            // o cronômetro conta a operação inteira; gravar sempre começa do zero
            if (mudou && !vinhaAtivo) || (f == .gravando && mudou) || inicio == nil { inicio = Date() }
            fala = status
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

    func erro(_ mensagem: String) { entrar(.erro, resultado: mensagem) }

    func atualizarPendencias(_ cerebro: Cerebro = .real) {
        Task {
            async let todas = cerebro.abertas()
            async let hoje = cerebro.abertas(hoje: true)
            let (t, h) = await (todas, hoje)
            pendenciasAbertas = t.erro == nil ? t.total : nil
            // só o que é com o Brenno, mesmo se o script mudar
            cobrarHoje = h.lista.filter(\.comOBrenno)
            if comOutras != nil { carregarComOutras(cerebro) }
        }
    }

    func carregarComOutras(_ cerebro: Cerebro = .real) {
        carregandoComOutras = true
        Task {
            let r = await cerebro.esperando()
            comOutras = r.erro == nil ? r.grupos : (comOutras ?? [])
            carregandoComOutras = false
        }
    }
}
