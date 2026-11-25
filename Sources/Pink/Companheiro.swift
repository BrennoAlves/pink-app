import AppKit
import Combine
import Foundation

/// Humor do mascote. Reflete o estado do cérebro e do Mac, nunca julga o Brenno.
enum Humor: String, CaseIterable {
    case atento, cochilando, toca, trabalhando, escutando, fuxiqueiro, atolado, satisfeito, apressado, festeiro, torcedor, emburrado

    /// Fase de animação do desenho.
    var fase: Fase {
        switch self {
        case .trabalhando: return .pensando
        case .escutando: return .gravando
        case .satisfeito, .festeiro: return .sucesso
        default: return .parado
        }
    }

    var frases: [String] {
        switch self {
        case .atento: return ["Tô de olho.", "Manda que eu guardo.", "Qual o golpe de hoje?", "Pode falar, ninguém escuta. Só eu."]
        case .cochilando: return ["Zzz...", "Só descansando os olhos.", "Acorda eu se precisar."]
        case .toca: return ["Tô na toca.", "Quieto, prometo."]
        case .trabalhando: return ["Mexendo nos papéis...", "Tramando aqui...", "Já já."]
        case .escutando: return ["Tô ouvindo tudo.", "Cada palavra vai pro dossiê."]
        case .fuxiqueiro: return ["Chegou fofoca nova.", "Tenho um bilhete pra você.", "Psiu. Novidade."]
        case .atolado: return ["Tô soterrado de papel.", "Essa pilha não para de crescer.", "Me ajuda a limpar essa mesa?"]
        case .satisfeito: return ["Hmm, uma a menos.", "Delícia de pendência resolvida.", "A pilha diminuiu. Gostei."]
        case .apressado: return ["Tá quase na hora!", "Corre que tá chegando."]
        case .festeiro: return ["Tem aniversário hoje!", "Bolo? Alguém falou bolo?"]
        case .torcedor: return ["Dia de Timão.", "Vai Corinthians!"]
        case .emburrado: return ["Hmpf.", "Tô de mal.", "Me expulsou, né."]
        }
    }
}

/// Um recado do mascote. Urgência 1 mexe a orelha, 2 espia, 3 desce da ilha.
struct Recado: Identifiable, Equatable {
    enum Acao: Equatable { case hoje, reuniao(String), caixa, pessoa(String), conversa, pendencias }
    var id = UUID()
    var tema: String
    var texto: String
    var urgencia = 1
    var acao: Acao?
    var rotuloAcao = "Ver"
}

/// O que entrou no cérebro hoje (fatos novos, de qualquer agente). Lê as linhas datadas de hoje nos Históricos.
enum Novidades {
    struct Linha: Identifiable, Equatable { var nota: String; var texto: String; var id: String { nota + texto } }

    nonisolated static func deHoje(cofre: String, dia: String = Hoje.iso, limite: Int = 80) -> [Linha] {
        var saida: [Linha] = []
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: cofre), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        for case let u as URL in en {
            if u.lastPathComponent == "_sistema" { en.skipDescendants(); continue }
            guard u.pathExtension == "md", let t = try? String(contentsOf: u, encoding: .utf8), t.contains("- \(dia) ·") else { continue }
            for l in t.split(separator: "\n") where l.hasPrefix("- \(dia) ·") {
                let texto = l.dropFirst("- \(dia) · ".count).trimmingCharacters(in: .whitespaces)
                if texto.hasPrefix("criada por importador") { continue }
                saida.append(Linha(nota: u.deletingPathExtension().lastPathComponent, texto: texto))
                if saida.count >= limite { return saida }
            }
        }
        return saida
    }
}

/// O cérebro do mascote: decide o humor, quando falar e o que esperar pro boletim.
/// Regras: até N aparições por dia sem ser chamado, boletim de manhã e no fim da tarde, quieto em chamada,
/// gravação ou tela cheia, Esc ou peteleco expulsa por 1 h, dois "agora não" no mesmo tema calam o tema por 7 dias.
@MainActor
final class Companheiro: ObservableObject {
    static let shared = Companheiro()

    @Published private(set) var humor: Humor = .atento
    @Published private(set) var recado: Recado?
    @Published private(set) var fila: [Recado] = []
    @Published private(set) var expulsoAte: Date?
    @Published private(set) var novidades: [Novidades.Linha] = []
    @Published private(set) var acessorios: [String] = []
    @Published var fala = ""

    private let d = UserDefaults.standard
    private var timer: Timer?
    private var sacola = Set<AnyCancellable>()
    private var satisfeitoAte: Date?
    private var ultimaAbertas: Int?
    private var vistas: Set<String> = []

    static let todosAcessorios = ["gravata", "tapa-olho", "cartola", "coroa"]

    func ligar() {
        acessorios = d.stringArray(forKey: "mascote.acessorios") ?? []
        vistas = Set(d.stringArray(forKey: "mascote.vistas.\(Hoje.iso)") ?? [])
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in Task { @MainActor in Companheiro.shared.avaliar() } }
        Estado.shared.$fase.sink { [weak self] _ in DispatchQueue.main.async { self?.avaliarHumor() } }.store(in: &sacola)
        Estado.shared.$pendenciasAbertas.sink { [weak self] n in DispatchQueue.main.async { self?.pendenciasMudaram(n) } }.store(in: &sacola)
        Reunioes.shared.aoFicarPronta = { [weak self] g in
            self?.avisar(Recado(tema: "gravacao", texto: g.ehReuniao ? "A ata de \(g.nomeVisivel) tá pronta pra revisar." : "Separei a sua nota de voz. Revisa?",
                               urgencia: 2, acao: .reuniao(g.base), rotuloAcao: "Revisar"))
        }
        avaliar()
    }

    // MARK: humor

    var quieto: Bool {
        if let e = expulsoAte, e > Date() { return true }
        return Gravador.shared.gravando || DetectorChamada.shared.microfoneEmUso || Companheiro.telaCheia()
    }

    /// Só pros ganchos de teste fotografarem cada humor.
    var humorForcado: Humor? { didSet { avaliarHumor() } }
    func recadoDeTeste(_ r: Recado?) { recado = r }

    func avaliarHumor() {
        if let f = humorForcado { if humor != f { humor = f; fala = sortearFrase(f) }; return }
        let e = Estado.shared
        var h: Humor = .atento
        if let x = expulsoAte, x > Date() { h = .emburrado }
        else if Gravador.shared.gravando { h = .escutando }
        else if DetectorChamada.shared.microfoneEmUso || Companheiro.telaCheia() { h = .toca }
        else if e.fase.ativo { h = .trabalhando }
        else if let s = satisfeitoAte, s > Date() { h = .satisfeito }
        else if Radar.shared.aniversarios.contains(where: { $0.faltam == 0 }) { h = .festeiro }
        else if diaDeJogo { h = .torcedor }
        else if !novidadesNaoVistas.isEmpty { h = .fuxiqueiro }
        else if (e.pendenciasAbertas ?? 0) > 40 || e.cobrarHoje.count > 8 { h = .atolado }
        else if Companheiro.parado() > 300 { h = .cochilando }
        if h != humor { humor = h; fala = sortearFrase(h) }
    }

    private var diaDeJogo: Bool {
        guard let f = Radar.shared.futebol, let l = f.lidoEm else { return false }
        return Calendar.current.isDateInToday(l) && f.ultimo.contains(Hoje.formatar(Date(), "dd/MM"))
    }

    var novidadesNaoVistas: [Novidades.Linha] { novidades.filter { !vistas.contains($0.id) } }

    func marcarNovidadesVistas() {
        vistas.formUnion(novidades.map(\.id))
        d.set(Array(vistas), forKey: "mascote.vistas.\(Hoje.iso)")
        avaliarHumor()
    }

    private func pendenciasMudaram(_ n: Int?) {
        if let a = ultimaAbertas, let n, n < a { satisfeitoAte = Date().addingTimeInterval(120) }
        ultimaAbertas = n
        avaliarHumor()
    }

    /// Resolveu uma pendência, aprovou uma sugestão, revisou uma ata: o mascote come.
    func alimentar() { satisfeitoAte = Date().addingTimeInterval(120); avaliarHumor() }

    // MARK: rotina

    func avaliar() {
        let cofre = Prefs.shared.cofre
        Task.detached {
            let n = Novidades.deHoje(cofre: cofre)
            await MainActor.run { Companheiro.shared.novidades = n; Companheiro.shared.avaliarHumor() }
        }
        avaliarHumor()
        boletimSePreciso()
        lembretes()
        crescer()
    }

    private func boletimSePreciso() {
        let h = Calendar.current.component(.hour, from: Date())
        for (rotulo, hora) in [("manha", Prefs.shared.boletimManha), ("tarde", Prefs.shared.boletimTarde)] where h >= hora {
            let chave = "boletim.\(rotulo).\(Hoje.iso)"
            guard !d.bool(forKey: chave), !(rotulo == "manha" && h >= Prefs.shared.boletimTarde) else { continue }
            d.set(true, forKey: chave)
            mostrar(Recado(tema: "boletim", texto: boletimTexto(manha: rotulo == "manha"), urgencia: 2, acao: .hoje, rotuloAcao: "Abrir o Hoje"), forcar: true)
        }
    }

    func boletimTexto(manha: Bool) -> String {
        let e = Estado.shared
        var partes: [String] = [manha ? "Bom dia, chefe." : "Fechando o dia."]
        if !e.cobrarHoje.isEmpty {
            let cobrar = e.cobrarHoje.filter(\.cobrarAgora).count
            let suas = e.cobrarHoje.count - cobrar
            if suas > 0 { partes.append(suas == 1 ? "1 coisa sua pra hoje." : "\(suas) coisas suas pra hoje.") }
            if cobrar > 0 { partes.append(cobrar == 1 ? "1 cobrança venceu." : "\(cobrar) cobranças venceram.") }
        }
        let esp = Reunioes.shared.esperando.count + Revisoes.todas().filter { $0.gravacao == nil }.count
        if esp > 0 { partes.append("\(esp) esperando revisão.") }
        if !novidadesNaoVistas.isEmpty { partes.append("\(novidadesNaoVistas.count) novidades no cérebro.") }
        if let a = Radar.shared.aniversarios.first { partes.append("Aniversário: \(a.nome), \(a.quando).") }
        if let f = Radar.shared.futebol, manha { partes.append(f.zoeira) }
        for r in fila.prefix(3) { partes.append(r.texto) }
        fila.removeAll()
        return partes.joined(separator: " ")
    }

    private func lembretes() {
        if let a = Radar.shared.aniversarios.first(where: { $0.faltam == 0 }) {
            avisar(Recado(tema: "aniversario-\(a.nome)", texto: "Hoje é aniversário de \(a.nome). Quer um rascunho de parabéns no seu jeito?",
                          urgencia: 2, acao: .pessoa(a.nome), rotuloAcao: "Ver \(a.nome)"))
        }
        let n = novidadesNaoVistas.count
        if n >= 5 {
            avisar(Recado(tema: "novidades", texto: "Entraram \(n) coisas novas no cérebro hoje.", urgencia: 1, acao: .hoje, rotuloAcao: "Ver"))
        }
        if let f = Radar.shared.futebol, let l = f.lidoEm, Date().timeIntervalSince(l) < 3 * 3600, f.resultado != "" {
            avisar(Recado(tema: "futebol-\(f.ultimo)", texto: f.zoeira, urgencia: 1))
        }
    }

    // MARK: falar ou guardar

    /// Recado espontâneo: respeita o orçamento do dia, o silêncio e os temas calados. Senão espera o boletim.
    func avisar(_ r: Recado) {
        let chave = "recado.\(r.tema).\(Hoje.iso)"
        guard !d.bool(forKey: chave), !temaCalado(r.tema) else { return }
        d.set(true, forKey: chave)
        if r.urgencia < 3 && (quieto || usadosHoje >= Prefs.shared.avisosPorDia) {
            if !fila.contains(where: { $0.tema == r.tema }) { fila.append(r) }
            return
        }
        usadosHoje += 1
        mostrar(r)
    }

    private func mostrar(_ r: Recado, forcar: Bool = false) {
        if quieto && !forcar && r.urgencia < 3 { fila.append(r); return }
        recado = r
        if Prefs.shared.mascote { Mascote.shared.atualizar() }
        else { Estado.shared.falar(r.texto) }
    }

    func fecharRecado() { recado = nil }

    /// "Agora não": dois no mesmo tema calam o tema por 7 dias.
    func agoraNao() {
        guard let r = recado else { return }
        let base = r.tema.components(separatedBy: "-").first ?? r.tema
        let k = "ignorado.\(base)"
        let n = d.integer(forKey: k) + 1
        d.set(n, forKey: k)
        if n >= 2 {
            d.set(Date().addingTimeInterval(7 * 86400), forKey: "calado.\(base)")
            d.set(0, forKey: k)
            fala = "Tá bom, não falo mais disso por uma semana. Hmpf."
        }
        recado = nil
    }

    func temaCalado(_ tema: String) -> Bool {
        let base = tema.components(separatedBy: "-").first ?? tema
        guard let ate = d.object(forKey: "calado.\(base)") as? Date else { return false }
        return ate > Date()
    }

    private var usadosHoje: Int {
        get { d.integer(forKey: "recados.usados.\(Hoje.iso)") }
        set { d.set(newValue, forKey: "recados.usados.\(Hoje.iso)") }
    }

    /// Esc ou peteleco: some por 1 hora e volta emburrado.
    func expulsar() {
        expulsoAte = Date().addingTimeInterval(3600)
        recado = nil
        Mascote.shared.atualizar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3601) { [weak self] in
            self?.expulsoAte = nil
            self?.fala = "Voltei. Sentiu falta?"
            Mascote.shared.atualizar()
            self?.avaliarHumor()
        }
    }

    // MARK: a fala na janela do app

    /// O que o Pink diz na lateral da janela: muda com a tela e com o que tem pra fazer.
    func falaDaJanela(_ s: Secao) -> String {
        let e = Estado.shared
        let dia = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 0
        func uma(_ opcoes: [String]) -> String { opcoes[dia % opcoes.count] }
        if let x = expulsoAte, x > Date() { return "Hmpf. Me expulsou e agora quer papo." }
        switch s {
        case .hoje:
            let h = Calendar.current.component(.hour, from: Date())
            let oi = h < 12 ? "Bom dia, chefe." : (h < 18 ? "Boa tarde, chefe." : "Boa noite, chefe.")
            let n = e.cobrarHoje.count
            let cobrar = e.cobrarHoje.filter(\.cobrarAgora).count
            if cobrar > 0 {
                return oi + " " + uma(["\(cobrar) te devendo resposta. Bora infernizar?", "Tem \(cobrar) na lista negra de hoje.",
                                        "\(cobrar) pra cobrar. Adoro ver gente suando."])
            }
            if n > 0 {
                return oi + " " + uma(["\(n) coisas suas pra hoje. Eu só aponto.", "Tem \(n) com o seu nome hoje.", "\(n) pra hoje. A bola tá com você."])
            }
            return oi + " " + uma(["Ninguém pra cobrar. Que tédio.", "Dia limpo. Desconfio.", "Nada pegando fogo. Por enquanto."])
        case .reunioes:
            let n = Reunioes.shared.esperando.count
            if let g = Reunioes.shared.lista.first(where: { Reunioes.shared.processando.contains($0.base) }) {
                return g.situacao == .transcrevendo ? "Decifrando os resmungos da reunião..." : "Separando quem prometeu o quê..."
            }
            if n > 0 { return n == 1 ? "Tem um dossiê esperando a sua canetada." : "\(n) dossiês esperando a sua canetada." }
            return uma(["Tudo que eu ouvi tá guardado aqui.", "Meu arquivo de provas.", "Grava que eu escuto tudo."])
        case .caixa:
            return uma(["Papelada. Assina ou rasga.", "Nada entra no cofre sem a sua bênção.", "Você manda, eu guardo."])
        case .conversa:
            return uma(["Fala. Ninguém escuta, só eu.", "Pergunta que eu sei de tudo.", "Desembucha."])
        case .pessoas:
            return uma(["Sei de todo mundo. Pergunta.", "Minhas fichas. Uma por vítima.", "Quem a gente vai estudar hoje?"])
        case .historico:
            return uma(["Tudo que eu fiz. Dá pra desfazer.", "Meu livro de crimes.", "Aqui ninguém apaga rastro. Só você."])
        }
    }

    // MARK: bordões

    /// Sorteia uma frase do humor sem repetir a mesma em 14 dias.
    func sortearFrase(_ h: Humor) -> String {
        var usadas = d.dictionary(forKey: "frases.usadas") as? [String: Date] ?? [:]
        let limite = Date().addingTimeInterval(-14 * 86400)
        usadas = usadas.filter { $0.value > limite }
        let livres = h.frases.filter { usadas[$0] == nil }
        let f = (livres.isEmpty ? h.frases : livres).randomElement() ?? ""
        usadas[f] = Date()
        d.set(usadas, forKey: "frases.usadas")
        return f
    }

    // MARK: Tamagotchi

    /// Toda segunda olha a semana: se a caixa de revisão não tem nada parado há mais de 7 dias, ganha um acessório.
    /// Nunca perde o que ganhou.
    private func crescer() {
        let cal = Calendar.current
        guard cal.component(.weekday, from: Date()) == 2 else { return }
        let semana = "\(cal.component(.yearForWeekOfYear, from: Date()))-\(cal.component(.weekOfYear, from: Date()))"
        guard d.string(forKey: "mascote.semana") != semana else { return }
        d.set(semana, forKey: "mascote.semana")
        let velhas = Revisoes.todas().filter { $0.criada < Date().addingTimeInterval(-7 * 86400) }.count
        guard velhas == 0, let novo = Companheiro.todosAcessorios.first(where: { !acessorios.contains($0) }) else { return }
        acessorios.append(novo)
        d.set(acessorios, forKey: "mascote.acessorios")
        mostrar(Recado(tema: "acessorio", texto: "Semana limpa. Ganhei \(novo == "tapa-olho" ? "tapa-olho" : "uma \(novo)"). Chique demais.", urgencia: 1), forcar: false)
    }

    // MARK: o Mac

    /// Segundos desde a última tecla ou mexida no mouse.
    nonisolated static func parado() -> Double {
        [CGEventType.keyDown, .mouseMoved, .leftMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    /// Tem algum app em tela cheia na tela principal (vídeo, apresentação)?
    static func telaCheia() -> Bool {
        guard let tela = NSScreen.screens.first?.frame,
              let lista = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let meu = ProcessInfo.processInfo.processIdentifier
        for w in lista {
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? Int32) != meu,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            if (b["Width"] ?? 0) >= tela.width && (b["Height"] ?? 0) >= tela.height { return true }
        }
        return false
    }
}
