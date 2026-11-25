import AppKit
import Combine
import Foundation

/// Biblioteca de gravações e o caminho de cada uma até o cérebro: transcrever, montar a ata (ou os itens da
/// nota de voz), esperar a revisão do Brenno e gravar. Roda por fora da barra: perguntar outra coisa no meio
/// não cancela a ata, e cada etapa fica salva em disco (fechar o Pink não perde nada).
@MainActor
final class Reunioes: ObservableObject {
    static let shared = Reunioes()

    @Published private(set) var lista: [Gravacao] = []
    /// Revisões abertas na tela, por base da gravação.
    @Published private(set) var abertas: [String: Revisao] = [:]
    /// Bases sendo processadas agora.
    @Published private(set) var processando: Set<String> = []

    /// Uma IA só pra montar atas e outra pras perguntas da tela: uma não cancela a outra.
    private let iaAta: ConsultaIA
    private let iaTela: ConsultaIA
    private let cerebro: () -> Cerebro
    /// Avisa quem mostra (mascote, barra) que uma revisão ficou pronta.
    var aoFicarPronta: (Gravacao) -> Void = { _ in }

    init(iaAta: ConsultaIA = ClaudeCLI(), iaTela: ConsultaIA = ClaudeCLI(), cerebro: @escaping () -> Cerebro = { .real }) {
        self.iaAta = iaAta
        self.iaTela = iaTela
        self.cerebro = cerebro
    }

    /// `retomar`: ao abrir o Pink, o que estava transcrevendo ou montando quando ele fechou continua sozinho,
    /// de onde parou (os blocos prontos da transcrição ficam guardados).
    func recarregar(retomar: Bool = false) {
        let l = Gravacao.todas()
        lista = l
        guard retomar else { return }
        for g in l where g.situacao.ativa && !processando.contains(g.base) {
            processar(g.base)
        }
    }

    /// Pausa a transcrição no fim do bloco atual. Continuar retoma dali.
    func pausar(_ g: Gravacao) {
        try? FileManager.default.createDirectory(at: g.trabalho, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: g.trabalho.appendingPathComponent("pausar").path, contents: nil)
        Estado.shared.falar("Pauso no fim desse pedaço. Depois continuo de onde parei.")
    }

    func gravacao(_ base: String) -> Gravacao? { lista.first { $0.base == base } }

    private func guardar(_ g: Gravacao) {
        g.salvar()
        if let i = lista.firstIndex(where: { $0.base == g.base }) { lista[i] = g } else { lista.insert(g, at: 0) }
    }

    /// Esperando o Brenno (atas e notas de voz prontas pra revisar).
    var esperando: [Gravacao] { lista.filter { $0.situacao == .esperando } }

    // MARK: nova gravação

    /// Registra uma gravação que acabou de parar e já começa a processar (se não for "só o áudio").
    @discardableResult
    func registrar(audio: URL, tipo: String, titulo: String, duracao: TimeInterval, marcas: [Marca], anotacoes: String,
                   modelo: String = "Geral", processar: Bool = true) -> Gravacao {
        let base = audio.deletingPathExtension().lastPathComponent
        var g = gravacao(base) ?? Gravacao(base: base, tipo: tipo, criada: Gravacao.dataDoNome(base) ?? Date())
        // registrar de novo um áudio que já está na biblioteca não apaga o que ela sabe dele
        g.tipo = tipo
        if !titulo.isEmpty { g.titulo = titulo }
        if duracao > 0 { g.duracao = duracao }
        if !marcas.isEmpty { g.marcas = marcas }
        if !anotacoes.isEmpty { g.anotacoes = anotacoes }
        if modelo != "Geral" || g.modelo.isEmpty { g.modelo = modelo }
        g.situacao = .gravada
        guardar(g)
        if processar { self.processar(base) }
        return g
    }

    // MARK: processar

    /// Transcreve (se ainda não tem texto) e monta a ata ou os itens. Pode chamar de novo pra refazer.
    func processar(_ base: String, retranscrever: Bool = false) {
        guard var g = gravacao(base), !processando.contains(base) else { return }
        processando.insert(base)
        if let id = g.revisao { Revisoes.apagar(id); abertas[base] = nil; g.revisao = nil }
        g.erro = nil
        Task {
            defer { processando.remove(base) }
            do {
                var t = ""
                if g.temTranscricao && !retranscrever {
                    t = (try? String(contentsOf: g.transcricao, encoding: .utf8)) ?? ""
                } else {
                    g.situacao = .transcrevendo; guardar(g)
                    mostrarFase(.transcrevendo)
                    t = try await Transcricao.transcrever(g.audio)
                }
                guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw Transcricao.Erro.falhou("Não ouvi nada nesse áudio.")
                }
                g.situacao = .montando; guardar(g)
                mostrarFase(g.ehReuniao ? .ata : .pensando)
                let r: Revisao
                if g.ehReuniao {
                    let a = try await iaAta.json(AtaIA.self, Prompts.ata(titulo: g.titulo, transcricao: t, anotacoes: g.anotacoes,
                                                                          marcas: g.marcas, modelo: g.modelo))
                    let ata = AtaRascunho(a, tituloDado: g.titulo, anotacoes: g.anotacoes, audio: g.audio.lastPathComponent)
                    if g.titulo.isEmpty { g.titulo = ata.titulo }
                    r = Revisao(itens: a.itens ?? [], ata: ata, origem: t)
                } else {
                    let itens = try await iaAta.json(ItensIA.self, Prompts.anotar(t))
                    if g.titulo.isEmpty { g.titulo = String(t.prefix(60)) }
                    r = Revisao(itens: itens.itens, origem: t)
                }
                r.gravacao = base
                ligar(r, base)
                Revisoes.salvar(r.salva(modo: g.ehReuniao ? .reuniao : .voz))
                g.revisao = r.id.uuidString
                g.situacao = .esperando
                guardar(g)
                abertas[base] = r
                Estado.shared.entrar(.sucesso, resultado: "Pronto pra revisar.", frase: g.ehReuniao ? "Ata pronta. Nada gravado ainda." : "Pronto pra revisar. Nada gravado ainda.")
                aoFicarPronta(g)
            } catch Transcricao.Erro.pausada {
                g.situacao = .pausada
                guardar(g)
                Estado.shared.entrar(.parado)
            } catch {
                g.situacao = .erro
                g.erro = error.localizedDescription
                guardar(g)
                Estado.shared.erro("A gravação \(g.nomeVisivel) deu erro: \(error.localizedDescription)")
            }
        }
    }

    /// Só muda a ilha se a barra não estiver no meio de outra coisa.
    private func mostrarFase(_ f: Fase) {
        if !PainelModelo.shared.rodando { Estado.shared.entrar(f) }
    }

    /// Cada mudança na revisão vai pro disco.
    private func ligar(_ r: Revisao, _ base: String) {
        let modo: Modo = gravacao(base)?.ehReuniao == true ? .reuniao : .voz
        r.aoMudar = { [weak r] in
            guard let r else { return }
            Revisoes.salvar(r.salva(modo: modo, gravacao: base))
        }
    }

    // MARK: revisão

    func revisao(_ g: Gravacao) -> Revisao? {
        if let r = abertas[g.base] { return r }
        guard let id = g.revisao, let s = Armazem.ler(RevisaoSalva.self, Revisoes.url(id)) else { return nil }
        let r = Revisao.de(s)
        ligar(r, g.base)
        abertas[g.base] = r
        return r
    }

    /// GRAVA o que está selecionado na revisão da gravação. Só pelo botão.
    func gravar(_ g: Gravacao) async -> Int {
        guard let r = revisao(g) else { return 0 }
        let falhas = await r.gravarSelecionados(em: cerebro())
        var n = gravacao(g.base) ?? g
        if let u = r.ata?.gravada { n.ata = u.path }
        if r.paraGravar == 0 { n.situacao = .salva; Revisoes.apagar(r.id.uuidString) }
        guardar(n)
        NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
        return falhas
    }

    /// A revisão mais recente esperando, de nota de voz ou de reunião (a barra mostra essa).
    func revisaoRecente(tipo: String) -> Revisao? {
        guard let g = lista.first(where: { $0.tipo == tipo && $0.situacao == .esperando }) else { return nil }
        return revisao(g)
    }

    func processandoAlgum(tipo: String) -> Bool { lista.contains { $0.tipo == tipo && processando.contains($0.base) } }

    /// Joga fora só a revisão. O áudio e a transcrição ficam, como "só o áudio".
    func descartarRevisao(_ g: Gravacao) {
        if let id = g.revisao { Revisoes.apagar(id) }
        abertas[g.base] = nil
        var n = g
        n.revisao = nil
        n.situacao = .gravada
        guardar(n)
    }

    func renomear(_ g: Gravacao, _ titulo: String) {
        var n = g
        n.titulo = titulo
        guardar(n)
        if let r = abertas[g.base], r.ata != nil { r.ata?.titulo = titulo }
    }

    func mudarModelo(_ g: Gravacao, _ modelo: String) {
        var n = g
        n.modelo = modelo
        guardar(n)
    }

    /// Joga a gravação na lixeira (some de vez em 30 dias).
    func descartar(_ g: Gravacao) {
        if let id = g.revisao { Revisoes.apagar(id) }
        abertas[g.base] = nil
        Lixeira.mover(g)
        lista.removeAll { $0.base == g.base }
    }

    func restaurar(_ base: String) {
        Lixeira.restaurar(base)
        recarregar()
    }

    // MARK: perguntas sobre a gravação (só leem)

    func transcricao(_ g: Gravacao) -> String { (try? String(contentsOf: g.transcricao, encoding: .utf8)) ?? "" }

    func perguntar(_ g: Gravacao, _ pergunta: String) async throws -> String {
        let r = try await iaTela.rodar(Prompts.perguntarGravacao(pergunta, titulo: g.nomeVisivel, transcricao: transcricao(g)))
        return Resposta.ler(r).texto
    }

    func rascunhoResumo(_ g: Gravacao) async throws -> String {
        let ata = revisao(g)?.ata
        return try await iaTela.rodar(Prompts.resumoParaParticipantes(titulo: g.nomeVisivel, ata: ata, transcricao: transcricao(g)))
    }

    /// Reescreve a ata pedindo em texto ("mais curta", "tira a decisão 3"). Mantém os itens.
    func ajustarAta(_ g: Gravacao, pedido: String) async throws {
        guard let r = revisao(g), let ata = r.ata else { return }
        let a = try await iaTela.json(AtaIA.self, Prompts.ajustarAta(ata, pedido: pedido))
        var nova = ata
        if let t = a.titulo, !t.isEmpty { nova.titulo = t }
        if let p = a.participantes { nova.participantes = p.joined(separator: ", ") }
        if let s = a.resumo { nova.resumo = s }
        if let d = a.decisoes { nova.decisoes = d.joined(separator: "\n") }
        r.ata = nova
    }
}

/// Modelos de reunião: mudam o que a ata procura.
enum ModeloReuniao: String, CaseIterable, Identifiable {
    case geral = "Geral"
    case cliente = "Atendimento de cliente"
    case time = "Reunião de time"
    case fornecedor = "Fornecedor ou parceiro"
    case um = "Conversa um a um"
    var id: String { rawValue }

    var foco: String {
        switch self {
        case .geral: return "o que foi decidido, quem ficou de fazer o quê e o que ficou em aberto"
        case .cliente: return "a situação do cliente (unidade, contrato, valores, parcelas), o que ele pediu, o que foi combinado e o próximo passo"
        case .time: return "decisões, responsáveis, prazos e bloqueios de cada pessoa do time"
        case .fornecedor: return "proposta, preço, prazo, condições e o que cada lado ficou de mandar"
        case .um: return "como a pessoa está, o que ela trouxe, o que você combinou com ela e o que observar na relação"
        }
    }
}
