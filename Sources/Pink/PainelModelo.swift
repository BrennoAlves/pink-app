import AppKit
import SwiftUI

/// Aviso de uma operação que terminou mas pede atenção (vira erro na ilha).
struct Aviso: LocalizedError {
    let mensagem: String
    var errorDescription: String? { mensagem }
}

/// Ficha já com as citações lidas.
struct FichaLida: Equatable {
    var nome: String
    var quem: String
    var aberto: [String]
    var mudou: [String]
    var pauta: [String]
    var notas: [String]

    init(_ f: FichaIA) {
        nome = f.nome ?? ""
        let quem = Resposta.ler(linhas: [f.quem ?? ""])
        let aberto = Resposta.ler(linhas: f.aberto ?? [])
        let mudou = Resposta.ler(linhas: f.mudou ?? [])
        let pauta = Resposta.ler(linhas: f.pauta ?? [])
        self.quem = quem.linhas.first ?? ""
        self.aberto = aberto.linhas
        self.mudou = mudou.linhas
        self.pauta = pauta.linhas
        var vistas = Set<String>()
        notas = (quem.notas + aberto.notas + mudou.notas + pauta.notas).filter { vistas.insert($0.lowercased()).inserted }
    }
}

/// Modelo da barra de comando. É o dono de toda operação: começa, cancela a anterior, cuida das fases
/// da ilha e só deixa a operação mais recente mexer na tela. Cada modo de captura tem a sua Revisão.
@MainActor
final class PainelModelo: ObservableObject {
    static let shared = PainelModelo()

    let ia: ConsultaIA
    let cerebro: () -> Cerebro
    let estado: Estado
    /// Pede pra barra aparecer (ex. a revisão da nota de voz ficou pronta). Quem liga é o AppDelegate.
    var aoPedirPainel: () -> Void = {}

    init(ia: ConsultaIA = ClaudeCLI.shared, cerebro: @escaping () -> Cerebro = { .real }, estado: Estado? = nil) {
        self.ia = ia
        self.cerebro = cerebro
        self.estado = estado ?? .shared
    }

    @Published var texto = ""
    @Published var modo: Modo = .perguntar { didSet { if oldValue != modo { aoTrocarModo() } } }
    @Published var inicio = true
    @Published var selecao = 0
    @Published private(set) var rodando = false
    @Published var erro: String?
    @Published var foco = 0 // muda pra pedir foco na caixa
    @Published var alturaMax: CGFloat = 700

    // Perguntar
    @Published private(set) var resposta = Resposta.Lida(texto: "", notas: [])

    // Revisões: uma por modo de captura, nunca compartilhada
    @Published private(set) var revisoes: [Modo: Revisao] = [:]
    @Published private(set) var transcricoes: [Modo: String] = [:]
    @Published var colado = ""

    // Reunião
    @Published var anotacoesReuniao = ""
    /// Título dado quando a gravação começou (o texto da caixa pode mudar depois).
    private(set) var tituloReuniao = ""
    private var vozPorAtalho = false
    private var apertouEm: Date?

    // Ficha, Drive, Pendências
    @Published private(set) var ficha: FichaLida?
    @Published private(set) var drive: [DriveItem] = []
    @Published private(set) var buscouDrive = false
    @Published private(set) var pendencias: [Pendencia] = []
    @Published private(set) var carregandoPendencias = false
    @Published private(set) var rascunhos: [String: String] = [:]
    @Published private(set) var confirmando: String?
    @Published private(set) var cobradas: Set<String> = []

    private(set) var tarefa: Task<Void, Never>?
    private var operacao = 0
    /// Frase do desfecho quando a sorteada mentiria (separar itens não é guardar).
    private var fraseDoDesfecho: String?
    /// Último texto enviado; se a caixa ainda tem ele ao trocar de modo, limpa.
    private var textoEnviado = ""

    var gravador: Gravador { Gravador.shared }

    /// Voz e reunião vêm de gravação: a revisão mora na biblioteca (Reunioes), salva em disco.
    func revisao(_ m: Modo) -> Revisao? {
        if (m == .voz || m == .reuniao) && usaBiblioteca { return Reunioes.shared.revisaoRecente(tipo: m == .voz ? "voz" : "reuniao") }
        return revisoes[m]
    }
    /// Desligado nos testes (lá a revisão de voz e reunião fica só aqui).
    var usaBiblioteca = false

    /// Põe uma revisão pronta no modo dela. Cada modo de captura tem só a sua. Vai pro disco e cada edição também.
    func receber(_ r: Revisao, para m: Modo) {
        precondition(m.capturaItens, "só modo de captura tem revisão")
        revisoes[m] = r
        guard usaBiblioteca else { return }
        r.aoMudar = { [weak r] in if let r { Revisoes.salvar(r.salva(modo: m)) } }
        Revisoes.salvar(r.salva(modo: m))
    }

    /// Ao abrir o Pink: devolve pra cada modo a revisão que ficou esperando (Anotar e Colar; voz e reunião estão na biblioteca).
    func restaurarRevisoes() {
        usaBiblioteca = true
        for s in Revisoes.todas() where s.gravacao == nil {
            guard let m = Modo(rawValue: s.modo), m.capturaItens, revisoes[m] == nil else { continue }
            let r = Revisao.de(s)
            revisoes[m] = r
            r.aoMudar = { [weak r] in if let r { Revisoes.salvar(r.salva(modo: m)) } }
        }
    }

    // MARK: navegação

    func escolher(_ m: Modo) {
        modo = m
        inicio = false
        foco += 1
    }

    func proximoModo(_ passo: Int) {
        let n = Modo.allCases.count
        escolher(Modo(rawValue: (modo.rawValue + passo + n) % n)!)
    }

    func voltarInicio() {
        inicio = true
        selecao = modo.rawValue
    }

    /// A barra sumiu: volta pra lista, a não ser que tenha algo em andamento ou pra revisar.
    func aoEsconderPainel() {
        if !rodando && revisoes[modo] == nil && modo != .reuniao { voltarInicio() }
    }

    private func aoTrocarModo() {
        if !texto.isEmpty && texto == textoEnviado { texto = "" }
        erro = nil
        confirmando = nil
        if modo == .pendencias && pendencias.isEmpty { carregarPendencias() }
    }

    var cobrarHoje: [Pendencia] { estado.cobrarHoje }

    // MARK: enviar

    func enviar() {
        if inicio && texto.trimmingCharacters(in: .whitespaces).isEmpty {
            if let m = Modo(rawValue: selecao) { escolher(m) }
            else {
                let i = selecao - Modo.allCases.count
                if i < cobrarHoje.count { escolher(.pendencias); texto = cobrarHoje[i].titulo }
            }
            return
        }
        inicio = false
        textoEnviado = texto
        let t = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        switch modo {
        case .perguntar: guard !t.isEmpty else { return }; perguntar(t)
        case .anotar: guard !t.isEmpty else { return }; extrair(Prompts.anotar(t), para: .anotar, origem: t)
        case .voz: alternarVoz()
        case .reuniao: alternarReuniao()
        case .colar:
            let c = colado.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !c.isEmpty else { erro = "Cola a conversa na caixa grande."; return }
            extrair(Prompts.colar(c), para: .colar, origem: c)
        case .ficha: guard !t.isEmpty else { return }; montarFicha(t)
        case .drive: guard !t.isEmpty else { return }; buscarDrive(t)
        case .pendencias: carregarPendencias()
        }
    }

    // MARK: operações

    /// Roda uma operação longa. Cancela a anterior; só a mais recente mexe em `rodando`, `erro` e na ilha.
    /// `vivo()` diz se esta operação ainda é a atual (use antes de mexer na tela depois de um await).
    private func executar(_ fase: Fase, _ trabalho: @escaping (_ vivo: @escaping () -> Bool) async throws -> String) {
        tarefa?.cancel()
        operacao += 1
        let minha = operacao
        let vivo: () -> Bool = { [weak self] in self?.operacao == minha }
        erro = nil
        rodando = true
        fraseDoDesfecho = nil
        estado.entrar(fase)
        tarefa = Task {
            do {
                let r = try await trabalho(vivo)
                guard vivo() else { return }
                rodando = false
                estado.entrar(.sucesso, resultado: r, frase: fraseDoDesfecho)
            } catch {
                guard vivo() else { return }
                rodando = false
                if (error as? ErroIA) == .cancelado || error is CancellationError { estado.entrar(.parado); return }
                erro = error.localizedDescription
                estado.erro(error.localizedDescription)
            }
        }
    }

    func cancelar() {
        operacao += 1
        tarefa?.cancel()
        ia.cancelar()
        if gravador.gravando { gravador.cancelar() }
        rodando = false
        estado.entrar(.parado)
    }

    private func buscando(_ vivo: @escaping () -> Bool) -> (String) -> Void {
        { [weak self] _ in if vivo() { self?.estado.entrar(.buscando) } }
    }

    // MARK: 1 perguntar

    func perguntar(_ q: String) {
        resposta = Resposta.Lida(texto: "", notas: [])
        executar(.pensando) { [unowned self] vivo in
            let r = try await ia.rodar(Prompts.perguntar(q), aoTexto: { [weak self] t in
                guard let self, vivo() else { return }
                resposta = Resposta.ler(t)
                if estado.fase != .pensando { estado.entrar(.pensando) }
            }, aoFerramenta: buscando(vivo))
            let lida = Resposta.ler(r)
            if vivo() { resposta = lida }
            return lida.texto
        }
    }

    // MARK: 2 anotar / 5 colar

    func extrair(_ prompt: String, para m: Modo, origem: String) {
        revisoes[m] = nil
        executar(.pensando) { [unowned self] vivo in
            let r = try await ia.json(ItensIA.self, prompt, aoFerramenta: buscando(vivo))
            guard vivo() else { return "" }
            receber(Revisao(itens: r.itens, origem: origem), para: m)
            fraseDoDesfecho = "Pronto pra revisar. Nada gravado ainda."
            return "\(r.itens.count) itens pra revisar. Nada gravado ainda."
        }
    }

    /// GRAVA: só pelo botão "gravar selecionados" da revisão.
    func gravarSelecionados(_ r: Revisao) {
        if let base = r.gravacao, let g = Reunioes.shared.gravacao(base) {
            executar(.buscando) { _ in
                let falhas = await Reunioes.shared.gravar(g)
                if falhas > 0 { throw Aviso(mensagem: "\(falhas) itens precisam de atenção.") }
                return "Gravado no cérebro."
            }
            return
        }
        executar(.buscando) { [unowned self] _ in
            let falhas = await r.gravarSelecionados(em: cerebro())
            NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
            if falhas > 0 { throw Aviso(mensagem: "\(falhas) itens precisam de atenção.") }
            return "Gravado no cérebro."
        }
    }

    /// GRAVA um item só, pelos botões "é pessoa nova, criar" e "gravar como nova".
    func gravarUm(_ r: Revisao, _ id: UUID, criar: String? = nil, nova: Bool = false) {
        Task {
            if await r.gravarItem(id, criar: criar, nova: nova, em: cerebro()) == true {
                estado.entrar(.sucesso, resultado: "Gravado.")
                NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
            }
        }
    }

    func descartar(_ m: Modo) {
        if let r = revisao(m) {
            if let base = r.gravacao, let g = Reunioes.shared.gravacao(base) { Reunioes.shared.descartarRevisao(g) }
            else if usaBiblioteca { Revisoes.apagar(r.id.uuidString) }
        }
        revisoes[m] = nil
        transcricoes[m] = nil
        estado.falar("Joguei fora. Ninguém viu.")
    }

    // MARK: 3 voz

    func alternarVoz() {
        if gravador.gravando { pararVoz() } else { comecarVoz() }
    }

    func comecarVoz() {
        guard !gravador.gravando else { return }
        if usaBiblioteca { GravadorJanela.shared.comecar(tipo: .voz); return }
        Task {
            do {
                erro = nil
                try await gravador.comecar(sufixo: "voz", pedacos: false)
                estado.entrar(.gravando)
            } catch {
                erro = error.localizedDescription
                estado.erro(error.localizedDescription)
            }
        }
    }

    func pararVoz() {
        if usaBiblioteca { GravadorJanela.shared.parar(como: .voz); return }
        Task {
            guard let url = await gravador.parar() else { estado.entrar(.parado); return }
            processarVoz(url)
        }
    }

    /// Transcreve um áudio e manda pro mesmo fluxo do Anotar, numa revisão só da nota de voz.
    func processarVoz(_ url: URL) {
        if usaBiblioteca {
            escolher(.voz)
            texto = ""
            Reunioes.shared.registrar(audio: url, tipo: "voz", titulo: "", duracao: gravador.acumulado, marcas: gravador.marcas, anotacoes: "")
            return
        }
        escolher(.voz)
        texto = ""
        revisoes[.voz] = nil
        transcricoes[.voz] = ""
        executar(.transcrevendo) { [unowned self] vivo in
            let t = try await Transcricao.transcrever(url)
            guard vivo() else { return "" }
            transcricoes[.voz] = t
            guard !t.isEmpty else { throw Transcricao.Erro.falhou("Não ouvi nada nesse áudio.") }
            estado.entrar(.pensando)
            let r = try await ia.json(ItensIA.self, Prompts.anotar(t), aoFerramenta: buscando(vivo))
            guard vivo() else { return "" }
            receber(Revisao(itens: r.itens, origem: t), para: .voz)
            fraseDoDesfecho = "Pronto pra revisar. Nada gravado ainda."
            aoPedirPainel()
            return "\(r.itens.count) itens pra revisar. Nada gravado ainda."
        }
    }

    func vozApertou() {
        apertouEm = Date()
        if gravador.gravando && modo == .voz { pararVoz(); vozPorAtalho = false; apertouEm = nil; return }
        guard !gravador.gravando else { return }
        escolher(.voz)
        vozPorAtalho = true
        comecarVoz()
    }

    func vozSoltou() {
        guard vozPorAtalho, let a = apertouEm else { return }
        // toque rápido deixa gravando até apertar de novo; segurando, solta e para
        if Date().timeIntervalSince(a) > 0.45 { vozPorAtalho = false; pararVoz() }
    }

    // MARK: 4 reunião

    func alternarReuniao() {
        if gravador.gravando { encerrarReuniao() } else { comecarReuniao() }
    }

    func comecarReuniao() {
        tituloReuniao = texto.trimmingCharacters(in: .whitespaces)
        if usaBiblioteca {
            GravadorJanela.shared.comecar(tipo: .reuniao, titulo: tituloReuniao)
            return
        }
        Task {
            do {
                erro = nil
                revisoes[.reuniao] = nil
                transcricoes[.reuniao] = nil
                try await gravador.comecar(sufixo: "reuniao", pedacos: true)
                estado.entrar(.gravando)
            } catch {
                erro = error.localizedDescription
                estado.erro(error.localizedDescription)
            }
        }
    }

    /// Para a gravação (ou usa um arquivo pronto), transcreve e monta a ata pra revisar.
    func encerrarReuniao(arquivo: URL? = nil) {
        if arquivo != nil { tituloReuniao = texto.trimmingCharacters(in: .whitespaces) }
        if usaBiblioteca {
            if let arquivo {
                Reunioes.shared.registrar(audio: arquivo, tipo: "reuniao", titulo: tituloReuniao, duracao: 0, marcas: [], anotacoes: anotacoesReuniao)
            } else {
                GravadorJanela.shared.parar(como: .reuniao)
            }
            return
        }
        revisoes[.reuniao] = nil
        executar(.transcrevendo) { [unowned self] vivo in
            let gravado: URL? = arquivo == nil ? await gravador.parar() : arquivo
            guard let url = gravado else { throw ErroIA.cancelado }
            let t = try await Transcricao.transcrever(url)
            guard vivo() else { return "" }
            transcricoes[.reuniao] = t
            estado.entrar(.ata)
            let a = try await ia.json(AtaIA.self, Prompts.ata(titulo: tituloReuniao, transcricao: t, anotacoes: anotacoesReuniao),
                                      aoFerramenta: buscando(vivo))
            guard vivo() else { return "" }
            let ata = AtaRascunho(a, tituloDado: tituloReuniao, anotacoes: anotacoesReuniao, audio: url.lastPathComponent)
            receber(Revisao(itens: a.itens ?? [], ata: ata, origem: t), para: .reuniao)
            fraseDoDesfecho = "Pronto pra revisar. Nada gravado ainda."
            aoPedirPainel()
            return "Ata pronta pra revisar."
        }
    }

    // MARK: 6 ficha

    func montarFicha(_ q: String) {
        ficha = nil
        executar(.pensando) { [unowned self] vivo in
            let f = FichaLida(try await ia.json(FichaIA.self, Prompts.ficha(q), aoFerramenta: buscando(vivo)))
            guard vivo() else { return "" }
            ficha = f
            return f.quem.isEmpty ? "Ficha pronta." : f.quem
        }
    }

    // MARK: 7 drive

    func buscarDrive(_ termo: String) {
        executar(.buscando) { [unowned self] vivo in
            let r = await cerebro().drive(termo)
            guard vivo() else { return "" }
            if let e = r.erro { throw Aviso(mensagem: e) }
            drive = r.lista
            buscouDrive = true
            return "\(r.lista.count) arquivos."
        }
    }

    // MARK: 8 pendências

    /// Carrega a lista sem mexer na operação em andamento (é só leitura rápida).
    func carregarPendencias() {
        let hoje = texto.trimmingCharacters(in: .whitespaces).lowercased() == "hoje"
        carregandoPendencias = true
        Task {
            let r = await cerebro().abertas(hoje: hoje)
            pendencias = r.lista.filter(\.comOBrenno)
            carregandoPendencias = false
            if let e = r.erro { erro = e }
        }
    }

    var pendenciasFiltradas: [Pendencia] {
        let f = texto.trimmingCharacters(in: .whitespaces).lowercased()
        if f.isEmpty || f == "hoje" { return pendencias }
        return pendencias.filter { "\($0.titulo) \($0.com) \($0.proximo) \($0.id)".lowercased().contains(f) }
    }

    /// GRAVA: fato "cobrado pelo Brenno" na pendência, pelo botão cobrei.
    func cobrei(_ p: Pendencia) {
        Task {
            let r = await cerebro().marcarCobrado(p)
            if r.ok { cobradas.insert(p.id); estado.entrar(.sucesso, resultado: "Anotei que você cobrou.") }
            else { estado.erro(Self.texto(r)) }
        }
    }

    func rascunho(_ p: Pendencia) {
        rascunhos[p.id] = ""
        executar(.pensando) { [unowned self] vivo in
            let r = try await ia.rodar(Prompts.cobranca(p), aoTexto: { [weak self] t in
                if vivo() { self?.rascunhos[p.id] = t }
            }, aoFerramenta: buscando(vivo))
            let limpo = r.trimmingCharacters(in: .whitespacesAndNewlines)
            if vivo() { rascunhos[p.id] = limpo }
            return limpo
        }
    }

    /// GRAVA: só no segundo clique.
    func resolvida(_ p: Pendencia) {
        guard confirmando == p.id else { confirmando = p.id; return }
        confirmando = nil
        Task {
            let r = await cerebro().resolver(p)
            if r.ok {
                pendencias.removeAll { $0.id == p.id }
                estado.entrar(.sucesso, resultado: "Pendência fechada.")
                NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
            } else { estado.erro(Self.texto(r)) }
        }
    }

    // MARK: coisas pequenas

    func abrirNota(_ nome: String) {
        Task {
            if let p = await cerebro().caminho(daNota: nome) { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
            else { estado.falar("Não achei a nota \(nome).") }
        }
    }

    func copiar(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        estado.falar("Copiado. Você que manda, eu não.")
    }

    static func texto(_ r: ResultadoGravacao) -> String {
        switch r {
        case .gravado(let s), .parecida(let s), .erro(let s): return s
        case .notaNaoExiste(let c): return "Essa nota não existe. \(c)"
        }
    }
}
