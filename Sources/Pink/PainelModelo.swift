import AppKit
import SwiftUI

@MainActor
final class PainelModelo: ObservableObject {
    static let shared = PainelModelo()

    @Published var texto = ""
    @Published var modo: Modo = .perguntar { didSet { if oldValue != modo { aoTrocarModo() } } }
    @Published var inicio = true
    @Published var selecao = 0
    @Published var rodando = false
    @Published var erro: String?
    @Published var foco = 0
    @Published var alturaMax: CGFloat = 700 // muda pra pedir foco na caixa

    // Perguntar
    @Published var resposta = ""
    @Published var notas: [String] = []

    // Revisão (anotar, voz, colar, reunião)
    @Published var itens: [ItemRev] = []
    @Published var temRevisao = false
    @Published var transcricao = ""
    @Published var colado = ""

    // Voz e reunião
    @Published var anotacoesReuniao = ""
    @Published var ata: AtaIA?
    @Published var ataTitulo = ""
    @Published var ataResumo = ""
    @Published var ataDecisoes = ""
    @Published var ataParticipantes = ""
    @Published var ataGravada: URL?
    @Published var audio: URL?
    private var vozPorAtalho = false
    private var apertouEm: Date?

    // Ficha, Drive, Pendências
    @Published var ficha: FichaIA?
    @Published var drive: [DriveItem] = []
    @Published var buscouDrive = false
    @Published var pendencias: [Pendencia] = []
    @Published var rascunhos: [String: String] = [:]
    @Published var confirmando: String?
    @Published var cobradas: Set<String> = []

    private var tarefa: Task<Void, Never>?
    /// Último texto enviado; se a caixa ainda tem ele ao trocar de modo, limpa.
    private var textoEnviado = ""

    var estado: Estado { Estado.shared }
    var gravador: Gravador { Gravador.shared }

    // MARK: navegação

    func escolher(_ m: Modo) {
        modo = m
        inicio = false
        Estado.shared.modoAtual = m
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

    private func aoTrocarModo() {
        if !texto.isEmpty && texto == textoEnviado { texto = "" }
        erro = nil
        confirmando = nil
        if modo == .pendencias && pendencias.isEmpty { carregarPendencias() }
    }

    /// Itens da lista do começo: 8 modos. "Cobrar hoje" vem embaixo.
    var cobrarHoje: [Pendencia] { Estado.shared.cobrarHoje }

    // MARK: enviar

    func enviar() {
        if inicio && texto.trimmingCharacters(in: .whitespaces).isEmpty {
            if selecao < Modo.allCases.count { escolher(Modo(rawValue: selecao)!) }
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
        case .anotar: guard !t.isEmpty else { return }; extrair(Prompts.anotar(t))
        case .voz: alternarVoz()
        case .reuniao: alternarReuniao()
        case .colar:
            let c = colado.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !c.isEmpty else { erro = "Cola a conversa na caixa grande."; return }
            extrair(Prompts.colar(c))
        case .ficha: guard !t.isEmpty else { return }; montarFicha(t)
        case .drive: guard !t.isEmpty else { return }; buscarDrive(t)
        case .pendencias: carregarPendencias()
        }
    }

    func cancelar() {
        tarefa?.cancel()
        IA.shared.cancelar()
        if gravador.gravando { gravador.cancelar() }
        rodando = false
        estado.entrar(.parado)
    }

    private func comecar() {
        erro = nil
        rodando = true
    }

    private func falhar(_ e: Error) {
        rodando = false
        if case ErroIA.cancelado = e { estado.entrar(.parado); return }
        erro = e.localizedDescription
        estado.erro(e.localizedDescription)
    }

    // MARK: 1 perguntar

    func perguntar(_ q: String) {
        comecar()
        resposta = ""
        notas = []
        estado.entrar(.pensando)
        tarefa = Task {
            do {
                let r = try await IA.shared.rodar(Prompts.perguntar(q), aoTexto: { [weak self] t in
                    self?.resposta = t
                    self?.notas = notasDaResposta(t)
                    if Estado.shared.fase != .pensando { Estado.shared.entrar(.pensando) }
                }, aoFerramenta: { _ in Estado.shared.entrar(.buscando) })
                resposta = r.trimmingCharacters(in: .whitespacesAndNewlines)
                notas = notasDaResposta(r)
                rodando = false
                estado.entrar(.sucesso, resultado: limparResposta(resposta).texto)
            } catch { falhar(error) }
        }
    }

    // MARK: 2 anotar / 5 colar

    func extrair(_ prompt: String, depois: (() -> Void)? = nil) {
        comecar()
        itens = []
        temRevisao = false
        estado.entrar(.pensando)
        tarefa = Task {
            do {
                let r = try await IA.shared.json(ItensIA.self, prompt, aoFerramenta: { _ in Estado.shared.entrar(.buscando) })
                itens = r.itens.map(ItemRev.init)
                temRevisao = true
                rodando = false
                estado.entrar(.sucesso, resultado: "\(itens.count) itens pra revisar. Nada gravado ainda.")
                estado.falar(itens.isEmpty ? "Não achei nada pra guardar." : "Revisa e grava o que quiser.")
                depois?()
            } catch { falhar(error) }
        }
    }

    /// GRAVA: só roda pelo botão "gravar selecionados".
    func gravarSelecionados() {
        tarefa = Task {
            rodando = true
            estado.entrar(.buscando)
            var falhas = 0
            if ata != nil && ataGravada == nil {
                do { ataGravada = try gravarAta() } catch { falhas += 1; erro = "Ata não gravada. \(error.localizedDescription)" }
            }
            for i in itens.indices where itens[i].selecionado && !itens[i].gravado {
                if await gravar(i) == false { falhas += 1 }
            }
            rodando = false
            NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
            if falhas == 0 { estado.entrar(.sucesso, resultado: "Gravado no cérebro.") }
            else { estado.entrar(.erro, resultado: "\(falhas) itens precisam de atenção.") }
        }
    }

    @discardableResult
    func gravar(_ i: Int, criar: String? = nil, nova: Bool = false) async -> Bool {
        var it = itens[i]
        it.situacao = .gravando
        itens[i] = it
        let s: Saida
        if it.tipo == .fato {
            s = await Cerebro.gravarFato(nota: it.nota, texto: it.texto, criar: criar)
        } else {
            s = await Cerebro.gravarPendencia(titulo: it.titulo, com: it.com, proximo: it.proximo, cobrar: it.cobrar, nova: nova)
        }
        switch (it.tipo, s.codigo) {
        case (_, 0): itens[i].situacao = .gravado(s.out.trimmingCharacters(in: .whitespacesAndNewlines))
        case (.fato, 2): itens[i].situacao = .naoExiste(s.tudo.trimmingCharacters(in: .whitespacesAndNewlines))
        case (.pendencia, 3): itens[i].situacao = .parecida(s.tudo.trimmingCharacters(in: .whitespacesAndNewlines))
        default: itens[i].situacao = .erro(s.tudo.isEmpty ? "saiu com \(s.codigo)" : String(s.tudo.suffix(300)))
        }
        return s.ok
    }

    func gravarUm(_ id: UUID, criar: String? = nil, nova: Bool = false) {
        guard let i = itens.firstIndex(where: { $0.id == id }) else { return }
        Task {
            if await gravar(i, criar: criar, nova: nova) {
                estado.entrar(.sucesso, resultado: "Gravado.")
                NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
            }
        }
    }

    func descartarRevisao() {
        itens = []
        temRevisao = false
        ata = nil
        ataGravada = nil
        transcricao = ""
        estado.falar("Joguei fora. Ninguém viu.")
    }

    // MARK: 3 voz

    func alternarVoz() {
        if gravador.gravando { pararVoz() } else { comecarVoz() }
    }

    func comecarVoz() {
        guard !gravador.gravando else { return }
        Task {
            do {
                erro = nil
                try await gravador.comecar(sufixo: "voz", pedacos: false)
                estado.entrar(.gravando)
            } catch { falhar(error) }
        }
    }

    func pararVoz() {
        Task {
            guard let url = await gravador.parar() else { estado.entrar(.parado); return }
            processarVoz(url)
        }
    }

    /// Transcreve um áudio e manda pro fluxo do Anotar.
    func processarVoz(_ url: URL) {
        modo = .voz
        inicio = false
        texto = ""
        audio = url
        comecar()
        transcricao = ""
        itens = []
        temRevisao = false
        estado.entrar(.transcrevendo)
        tarefa = Task {
            do {
                let t = try await Transcricao.transcrever(url)
                transcricao = t
                guard !t.isEmpty else { throw Transcricao.Erro.falhou("Não ouvi nada nesse áudio.") }
                extrair(Prompts.anotar(t)) { Painel.shared.mostrar() }
            } catch { falhar(error) }
        }
    }

    func vozApertou() {
        apertouEm = Date()
        if gravador.gravando && modo == .voz { pararVoz(); vozPorAtalho = false; apertouEm = nil; return }
        guard !gravador.gravando else { return }
        modo = .voz
        inicio = false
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
        Task {
            do {
                erro = nil
                ata = nil
                ataGravada = nil
                itens = []
                temRevisao = false
                try await gravador.comecar(sufixo: "reuniao", pedacos: true)
                estado.entrar(.gravando)
            } catch { falhar(error) }
        }
    }

    func encerrarReuniao(arquivo: URL? = nil) {
        comecar()
        ata = nil
        ataGravada = nil
        temRevisao = false
        estado.entrar(.transcrevendo)
        tarefa = Task {
            let gravado: URL? = arquivo == nil ? await gravador.parar() : arquivo
            guard let url = gravado else { rodando = false; estado.entrar(.parado); return }
            audio = url
            do {
                let t = try await Transcricao.transcrever(url)
                transcricao = t
                estado.entrar(.ata)
                let a = try await IA.shared.json(AtaIA.self, Prompts.ata(titulo: texto, transcricao: t, anotacoes: anotacoesReuniao),
                                                  aoFerramenta: { _ in Estado.shared.entrar(.buscando) })
                ata = a
                ataTitulo = (texto.isEmpty ? a.titulo : texto) ?? "Reunião"
                ataResumo = a.resumo ?? ""
                ataDecisoes = (a.decisoes ?? []).joined(separator: "\n")
                ataParticipantes = (a.participantes ?? []).joined(separator: ", ")
                itens = (a.itens ?? []).map(ItemRev.init)
                temRevisao = true
                rodando = false
                estado.entrar(.sucesso, resultado: "Ata pronta pra revisar.")
                Painel.shared.mostrar()
            } catch { falhar(error) }
        }
    }

    private func gravarAta() throws -> URL {
        let dec = ataDecisoes.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }
        let parts = ataParticipantes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return try Cerebro.gravarAta(titulo: ataTitulo, data: Hoje.iso, resumo: ataResumo, participantes: parts,
                                     decisoes: dec, anotacoes: anotacoesReuniao, audio: audio?.lastPathComponent ?? "")
    }

    // MARK: 6 ficha

    func montarFicha(_ q: String) {
        comecar()
        ficha = nil
        estado.entrar(.pensando)
        tarefa = Task {
            do {
                ficha = try await IA.shared.json(FichaIA.self, Prompts.ficha(q), aoFerramenta: { _ in Estado.shared.entrar(.buscando) })
                rodando = false
                estado.entrar(.sucesso, resultado: ficha?.quem ?? "Ficha pronta.")
            } catch { falhar(error) }
        }
    }

    // MARK: 7 drive

    func buscarDrive(_ termo: String) {
        comecar()
        estado.entrar(.buscando)
        tarefa = Task {
            let r = await Cerebro.drive(termo)
            drive = r.lista
            buscouDrive = true
            rodando = false
            if let e = r.erro { erro = e; estado.erro(e) }
            else { estado.entrar(.sucesso, resultado: "\(r.lista.count) arquivos.") }
        }
    }

    // MARK: 8 pendências

    func carregarPendencias() {
        let hoje = texto.trimmingCharacters(in: .whitespaces).lowercased() == "hoje"
        rodando = true
        tarefa = Task {
            let r = await Cerebro.abertas(hoje: hoje)
            pendencias = r.lista
            rodando = false
            if let e = r.erro { erro = e }
        }
    }

    var pendenciasFiltradas: [Pendencia] {
        let f = texto.trimmingCharacters(in: .whitespaces).lowercased()
        if f.isEmpty || f == "hoje" { return pendencias }
        return pendencias.filter { "\($0.titulo) \($0.com) \($0.proximo) \($0.id)".lowercased().contains(f) }
    }

    /// GRAVA: fato "cobrado pelo Brenno" na pendência.
    func cobrei(_ p: Pendencia) {
        Task {
            let s = await Cerebro.gravarFato(nota: p.id, texto: "cobrado pelo Brenno")
            if s.ok { cobradas.insert(p.id); estado.entrar(.sucesso, resultado: "Anotei que você cobrou.") }
            else { estado.erro(s.tudo) }
        }
    }

    func rascunho(_ p: Pendencia) {
        comecar()
        rascunhos[p.id] = ""
        estado.entrar(.pensando)
        tarefa = Task {
            do {
                let r = try await IA.shared.rodar(Prompts.cobranca(p), aoTexto: { [weak self] t in self?.rascunhos[p.id] = t },
                                                  aoFerramenta: { _ in Estado.shared.entrar(.buscando) })
                rascunhos[p.id] = r.trimmingCharacters(in: .whitespacesAndNewlines)
                rodando = false
                estado.entrar(.sucesso, resultado: r)
            } catch { falhar(error) }
        }
    }

    /// GRAVA: só depois do segundo clique.
    func resolvida(_ p: Pendencia) {
        guard confirmando == p.id else { confirmando = p.id; return }
        confirmando = nil
        Task {
            let s = await Cerebro.mudarStatus(id: p.id, status: "resolvida", motivo: "resolvida pelo Brenno no Pink")
            if s.ok {
                pendencias.removeAll { $0.id == p.id }
                estado.entrar(.sucesso, resultado: "Pendência fechada.")
                NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
            } else { estado.erro(s.tudo) }
        }
    }

    func copiar(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        estado.falar("Copiado. Você que manda, eu não.")
    }
}
