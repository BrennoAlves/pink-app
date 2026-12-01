import AppKit
import AVFoundation
import Foundation

/// Uma mensagem marcada pra responder (o "marcar" do WhatsApp). Guarda o texto, então continua legível mesmo se a original sumir.
struct Citacao: Codable, Equatable, Hashable {
    var id: String
    var deMim: Bool
    var texto: String

    init(id: String, deMim: Bool, texto: String) { self.id = id; self.deMim = deMim; self.texto = texto }
    init(_ m: Mensagem) { self.init(id: m.id, deMim: m.deMim, texto: m.texto) }
}

/// Botão que o Pink põe embaixo da resposta. Nenhum grava sozinho: pendência e fato abrem um cartão
/// pra conferir e só gravam no segundo clique.
struct AcaoConversa: Codable, Equatable, Identifiable {
    enum Tipo: String, Codable { case responder, copiar, pendencia, fato, abrir }
    var id = UUID().uuidString
    var tipo: Tipo
    var rotulo: String
    var texto = ""
    var nota = ""
    var titulo = ""
    var com = ""
    var cobrar = ""
    var proximo = ""
    /// Depois do clique de gravar: "gravado" ou o motivo de não ter gravado.
    var feito: String?

    var gravada: Bool { feito == "gravado" }

    init(tipo: Tipo, rotulo: String, texto: String = "", nota: String = "", titulo: String = "", com: String = "", cobrar: String = "", proximo: String = "") {
        self.tipo = tipo; self.rotulo = rotulo; self.texto = texto; self.nota = nota
        self.titulo = titulo; self.com = com; self.cobrar = cobrar; self.proximo = proximo
    }

    /// Do JSON que a IA escreveu: tolera campo faltando, "com" em lista e tipo desconhecido (ignora).
    init?(json o: [String: Any]) {
        func s(_ k: String) -> String {
            if let v = o[k] as? String { return v.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let l = o[k] as? [String] { return l.joined(separator: ", ") }
            return ""
        }
        guard let t = Tipo(rawValue: s("tipo").lowercased()) else { return nil }
        self.init(tipo: t, rotulo: s("rotulo"), texto: s("texto"), nota: s("nota"), titulo: s("titulo"), com: s("com"), cobrar: s("cobrar"), proximo: s("proximo"))
        if rotulo.isEmpty {
            switch t {
            case .responder: rotulo = texto
            case .copiar: rotulo = "Rascunho"
            case .pendencia: rotulo = titulo
            case .fato: rotulo = nota.isEmpty ? String(texto.prefix(60)) : nota
            case .abrir: rotulo = nota
            }
        }
        if rotulo.isEmpty { return nil }
        if t == .copiar && texto.isEmpty { return nil }
        if t == .abrir && nota.isEmpty { return nil }
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        tipo = try c.decode(Tipo.self, forKey: .tipo)
        rotulo = try c.decodeIfPresent(String.self, forKey: .rotulo) ?? ""
        texto = try c.decodeIfPresent(String.self, forKey: .texto) ?? ""
        nota = try c.decodeIfPresent(String.self, forKey: .nota) ?? ""
        titulo = try c.decodeIfPresent(String.self, forKey: .titulo) ?? ""
        com = try c.decodeIfPresent(String.self, forKey: .com) ?? ""
        cobrar = try c.decodeIfPresent(String.self, forKey: .cobrar) ?? ""
        proximo = try c.decodeIfPresent(String.self, forKey: .proximo) ?? ""
        feito = try c.decodeIfPresent(String.self, forKey: .feito)
    }
}

struct Mensagem: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var deMim: Bool
    var texto: String
    var notas: [String] = []
    var quando = Date()
    /// Mensagens que o Brenno marcou ao escrever esta.
    var cita: [Citacao] = []
    var acoes: [AcaoConversa] = []

    init(deMim: Bool, texto: String, notas: [String] = [], cita: [Citacao] = [], acoes: [AcaoConversa] = []) {
        self.deMim = deMim; self.texto = texto; self.notas = notas; self.cita = cita; self.acoes = acoes
    }

    // conversa.json antigo não tem cita nem acoes
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        deMim = try c.decode(Bool.self, forKey: .deMim)
        texto = try c.decode(String.self, forKey: .texto)
        notas = try c.decodeIfPresent([String].self, forKey: .notas) ?? []
        quando = try c.decodeIfPresent(Date.self, forKey: .quando) ?? Date()
        cita = try c.decodeIfPresent([Citacao].self, forKey: .cita) ?? []
        acoes = try c.decodeIfPresent([AcaoConversa].self, forKey: .acoes) ?? []
    }
}

/// Bate-papo de ida e volta com o Pink sobre o cérebro.
/// Memória: a conversa fica numa sessão do Claude que continua a cada mensagem (`--resume`), então ele lembra tudo,
/// inclusive o que leu das notas. Se a sessão sumir, recomeça mandando o histórico inteiro.
/// Nada grava sozinho: "Guardar" manda pro Anotar (revisão) e os botões de pendência e fato pedem um segundo clique.
@MainActor
final class Conversa: ObservableObject {
    static let shared = Conversa()

    @Published private(set) var mensagens: [Mensagem] = []
    @Published var texto = ""
    @Published private(set) var pensando = false
    @Published private(set) var parcial = ""
    @Published private(set) var ouvindo = false
    @Published var erro: String?
    /// Mensagens marcadas pra responder (aparecem em cima do campo).
    @Published var citando: [Citacao] = []
    @Published private(set) var selecionando = false
    @Published private(set) var selecionadas: Set<String> = []
    /// Mensagem que pisca quando o Brenno clica numa citação.
    @Published var destaque: String?
    /// Botão de pendência ou fato com o cartão de conferir aberto.
    @Published var abertaAcao: String?
    @Published private(set) var gravandoAcao: String?
    /// Só pros testes de foto: mostra uma conversa de exemplo sem tocar na de verdade.
    @Published private(set) var amostra = false

    private let ia: ConsultaIA
    private let cerebro: () -> Cerebro
    private let voz = AVSpeechSynthesizer()
    private let url: URL
    private var urlSessao: URL { url.deletingPathExtension().appendingPathExtension("sessao") }
    private var ultimaTocada: String?
    private var sessaoGuardada: String?

    init(ia: ConsultaIA? = nil, arquivo: URL? = nil, cerebro: @escaping () -> Cerebro = { .real }) {
        if let ia { self.ia = ia } else { let c = ClaudeCLI(); c.lembrar = true; self.ia = c }
        self.cerebro = cerebro
        url = arquivo ?? Armazem.pasta.appendingPathComponent("conversa.json")
        mensagens = Armazem.ler([Mensagem].self, url) ?? []
        let s = (try? String(contentsOf: urlSessao, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        (self.ia as? ConsultaComSessao)?.sessao = (s?.isEmpty ?? true) ? nil : s
    }

    private func salvar() {
        guard !amostra else { return }
        Armazem.escrever(Array(mensagens.suffix(1000)), url)
    }

    var sessao: String? { (ia as? ConsultaComSessao)?.sessao }

    private func trocarSessao(_ s: String?) {
        (ia as? ConsultaComSessao)?.sessao = s
        guard !amostra else { return }
        if let s { try? s.write(to: urlSessao, atomically: true, encoding: .utf8) }
        else { try? FileManager.default.removeItem(at: urlSessao) }
    }

    // MARK: mandar e responder

    func enviar(_ t: String? = nil) {
        let q = (t ?? texto).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !pensando else { return }
        texto = ""
        erro = nil
        let cita = citando
        citando = []
        let anteriores = mensagens
        mensagens.append(Mensagem(deMim: true, texto: q, cita: cita))
        salvar()
        pensando = true
        parcial = ""
        let continuar = sessao != nil
        Task {
            defer { pensando = false; parcial = "" }
            do {
                let r = try await perguntar(continuar ? Conversa.promptTurno(q, cita: cita)
                                                       : Conversa.prompt(q, historico: anteriores, cita: cita))
                responder(r)
            } catch ErroIA.cancelado {
            } catch {
                guard continuar else { erro = error.localizedDescription; return }
                // a sessão do Claude sumiu ou quebrou: recomeça com o histórico inteiro
                trocarSessao(nil)
                do { responder(try await perguntar(Conversa.prompt(q, historico: anteriores, cita: cita))) }
                catch ErroIA.cancelado {}
                catch { erro = error.localizedDescription }
            }
        }
    }

    private func perguntar(_ prompt: String) async throws -> String {
        let r = try await ia.rodar(prompt, aoTexto: { [weak self] t in
            self?.parcial = Resposta.ler(Conversa.separar(t).texto).texto
        }, aoFerramenta: { _ in })
        if let s = sessao { trocarSessao(s) }
        return r
    }

    private func responder(_ bruto: String) {
        let (corpo, acoes) = Conversa.separar(bruto)
        let lida = Resposta.ler(corpo)
        mensagens.append(Mensagem(deMim: false, texto: lida.texto, notas: lida.notas, acoes: acoes))
        salvar()
        if Prefs.shared.falarRespostas { falar(lida.texto) }
    }

    func cancelar() { ia.cancelar(); pensando = false }

    /// Guarda esta conversa em conversas/ e começa outra do zero (memória nova).
    func novaConversa() {
        if !mensagens.isEmpty && !amostra {
            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HHmmss"
            let arq = url.deletingLastPathComponent().appendingPathComponent("conversas")
                .appendingPathComponent("\(df.string(from: mensagens[0].quando)).json")
            Armazem.escrever(mensagens, arq)
        }
        mensagens = []
        citando = []
        sairSelecao()
        abertaAcao = nil
        trocarSessao(nil)
        salvar()
    }

    // MARK: marcar (citar)

    func citar(_ m: Mensagem) {
        if !citando.contains(where: { $0.id == m.id }) { citando.append(Citacao(m)) }
    }

    func tirarCitacao(_ id: String) { citando.removeAll { $0.id == id } }

    // MARK: selecionar várias

    func comecarSelecao(_ m: Mensagem? = nil) {
        selecionando = true
        selecionadas = m.map { [$0.id] } ?? []
        ultimaTocada = m?.id
    }

    func sairSelecao() { selecionando = false; selecionadas = []; ultimaTocada = nil }

    /// Clique numa mensagem no modo seleção. Com shift pega o trecho desde a última clicada.
    func tocar(_ m: Mensagem, shift: Bool) {
        if shift, let u = ultimaTocada,
           let a = mensagens.firstIndex(where: { $0.id == u }), let b = mensagens.firstIndex(where: { $0.id == m.id }) {
            for x in mensagens[min(a, b)...max(a, b)] { selecionadas.insert(x.id) }
        } else if selecionadas.contains(m.id) {
            selecionadas.remove(m.id)
        } else {
            selecionadas.insert(m.id)
        }
        ultimaTocada = m.id
    }

    func selecionarTudo() { selecionadas = Set(mensagens.map(\.id)) }

    private var escolhidas: [Mensagem] { mensagens.filter { selecionadas.contains($0.id) } }

    func copiarSelecionadas() {
        Conversa.copiarTexto(Conversa.transcricao(escolhidas))
        sairSelecao()
    }

    func citarSelecionadas() {
        citando = escolhidas.map(Citacao.init)
        sairSelecao()
    }

    func guardarSelecionadas() {
        guardarTexto(Conversa.transcricao(escolhidas))
        sairSelecao()
    }

    // MARK: copiar e guardar

    func copiar(_ m: Mensagem) { Conversa.copiarTexto(semLinks(m.texto)) }

    static func copiarTexto(_ t: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
    }

    /// "Brenno (21:53)" e o texto, uma mensagem depois da outra.
    static func transcricao(_ ms: [Mensagem]) -> String {
        let df = DateFormatter(); df.dateFormat = "HH:mm"
        return ms.map { "\($0.deMim ? "Brenno" : "Pink") (\(df.string(from: $0.quando)))\n\(semLinks($0.texto))" }
            .joined(separator: "\n\n")
    }

    /// Manda o trecho pro Anotar: vira fatos e pendências pra revisar, nada grava sozinho.
    func guardar(_ m: Mensagem) { guardarTexto(m.texto) }

    func guardarTexto(_ t: String) {
        let p = PainelModelo.shared
        p.escolher(.anotar)
        p.extrair(Prompts.anotar(t), para: .anotar, origem: t)
        Painel.shared.mostrar(.anotar)
    }

    // MARK: botões do Pink

    func executar(_ a: AcaoConversa, em m: Mensagem) {
        switch a.tipo {
        case .responder: enviar(a.texto.isEmpty ? a.rotulo : a.texto)
        case .copiar: Conversa.copiarTexto(a.texto)
        case .abrir:
            if ehPessoa(a.nota) { JanelaApp.shared.mostrar(.pessoas, pessoa: a.nota) } else { PainelModelo.shared.abrirNota(a.nota) }
        case .pendencia, .fato:
            abertaAcao = abertaAcao == a.id ? nil : a.id
        }
    }

    /// Segundo clique, no cartão: grava do jeito que o Brenno deixou os campos.
    func gravar(_ a: AcaoConversa, em m: Mensagem, nova: Bool = false) {
        guard gravandoAcao == nil, a.tipo == .pendencia || a.tipo == .fato else { return }
        gravandoAcao = a.id
        let item = ItemRev(tipo: a.tipo == .fato ? .fato : .pendencia, nota: a.nota, texto: a.texto,
                           titulo: a.titulo, com: a.com, proximo: a.proximo, cobrar: a.cobrar)
        let c = cerebro()
        Task {
            let r = await c.gravar(item, nova: nova, origem: "Conversa")
            gravandoAcao = nil
            atualizar(a.id, em: m.id) { x in
                x.nota = a.nota; x.texto = a.texto; x.titulo = a.titulo; x.com = a.com; x.proximo = a.proximo; x.cobrar = a.cobrar
                x.feito = Conversa.descrever(r)
            }
            if r.ok { abertaAcao = nil; Companheiro.shared.alimentar() }
        }
    }

    static func descrever(_ r: ResultadoGravacao) -> String {
        switch r {
        case .gravado: return "gravado"
        case .notaNaoExiste(let c): return "Não achei essa nota no cérebro." + (c.isEmpty ? "" : " Parecidas: " + c)
        case .parecida(let s): return "parecida: Já tem uma pendência parecida aberta. " + s
        case .erro(let e): return e
        }
    }

    private func atualizar(_ acao: String, em msg: String, _ f: (inout AcaoConversa) -> Void) {
        guard let i = mensagens.firstIndex(where: { $0.id == msg }),
              let j = mensagens[i].acoes.firstIndex(where: { $0.id == acao }) else { return }
        f(&mensagens[i].acoes[j])
        salvar()
    }

    // MARK: amostra (só testes de foto)

    func mostrarAmostra(_ ms: [Mensagem]) {
        if !amostra { sessaoGuardada = sessao; (ia as? ConsultaComSessao)?.sessao = nil }
        amostra = true
        mensagens = ms
    }

    func sairDaAmostra() {
        guard amostra else { return }
        amostra = false
        sairSelecao(); citando = []; abertaAcao = nil; texto = ""
        mensagens = Armazem.ler([Mensagem].self, url) ?? []
        (ia as? ConsultaComSessao)?.sessao = sessaoGuardada
        sessaoGuardada = nil
    }

    /// Conversa inventada pros testes de foto.
    static var exemplo: [Mensagem] {
        var r1 = Mensagem(deMim: false, texto: "Vamos por partes. O primeiro ponto dele é o prazo. O argumento é que a obra atrasou por falta de projeto, mas o projeto foi entregue em 10/11 e ele confirmou o recebimento.")
        r1.notas = ["Fornecedor Teste"]
        var b2 = Mensagem(deMim: true, texto: "isso, e ainda pediu mais 15 dias depois de receber")
        b2.cita = [Citacao(r1)]
        var r2 = Mensagem(deMim: false, texto: "Então o ponto 1 fecha assim. Ele recebeu o projeto em 10/11, confirmou e mesmo assim pediu mais 15 dias. O atraso não é do projeto.")
        r2.acoes = [
            AcaoConversa(tipo: .copiar, rotulo: "Resposta do ponto 1", texto: "Oi, tudo bem? Sobre o prazo, o projeto foi entregue em 10/11 e você confirmou o recebimento no mesmo dia. Mesmo assim o pedido de mais 15 dias veio depois. Então o atraso não vem do projeto. Preciso da nova data de entrega até sexta."),
            AcaoConversa(tipo: .pendencia, rotulo: "Cobrar a nova data do galpão de teste", titulo: "Nova data de entrega do galpão de teste", com: "Fornecedor Teste", cobrar: "2026-12-04", proximo: "fornecedor mandar a data nova de entrega"),
            AcaoConversa(tipo: .abrir, rotulo: "Fornecedor Teste", nota: "Fornecedor Teste"),
            AcaoConversa(tipo: .responder, rotulo: "Próximo"),
            AcaoConversa(tipo: .responder, rotulo: "Monta a versão final"),
        ]
        return [Mensagem(deMim: true, texto: "me ajuda a responder o fornecedor do galpão de teste, ponto por ponto"), r1, b2, r2]
    }

    // MARK: voz

    func falar(_ t: String) {
        voz.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: semLinks(t))
        u.voice = AVSpeechSynthesisVoice(language: "pt-BR")
        voz.speak(u)
    }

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

    // MARK: prompts

    static let pedidoAcoes = """
    Botões. Quando ajudar o Brenno a agir com um clique, feche a resposta com um bloco assim, no fim de tudo, depois da linha FONTES
    <acoes>[{"tipo":"responder","rotulo":"Próximo"}]</acoes>
    Tipos, no máximo 5 botões, e nenhum quando não tiver o que fazer
    - responder: o que ele provavelmente vai te mandar em seguida, curtinho, tipo "Próximo", "Manda na íntegra", "Monta a versão final". O rotulo vai como mensagem dele do jeito que está, então tem que ser frase completa. Se depende de ele completar, não vira botão.
    - copiar: texto pronto pra ele colar em outro lugar (mensagem, Slack, e-mail). Campo rotulo diz o que é ("Resposta pra Lúcia") e texto traz o texto inteiro. Ele vê numa caixa com botão Copiar, então não repita esse texto no corpo da resposta.
    - pendencia: só quando nasce um compromisso novo nesta conversa. Campos titulo, com (nome exato da nota da pessoa), cobrar (AAAA-MM-DD) e proximo.
    - fato: algo novo que ele te contou e vale guardar na nota de alguém. Campos nota (nome exato, ou vazio se não souber, que ele escolhe) e texto (frase curta, sem data).
    - abrir: abrir uma nota do cérebro. Campo nota.
    Nada disso grava sozinho, ele confere e confirma antes.
    """

    static func prompt(_ q: String, historico: [Mensagem], cita: [Citacao]) -> String {
        var linhas = historico.map(linha)
        var cortou = false
        while linhas.reduce(0, { $0 + $1.count }) > 120_000, linhas.count > 1 { linhas.removeFirst(); cortou = true }
        let antes = (cortou ? "(as mensagens mais antigas ficaram de fora)\n" : "") + linhas.joined(separator: "\n\n")
        return """
        Você está numa conversa com o Brenno. Responda a última fala dele, no jeito dele, usando o cérebro quando precisar.
        Leve em conta tudo que já foi dito e combinado nesta conversa, não só as últimas falas. Se ele já corrigiu ou decidiu algo antes, isso vale.
        Se ele falar de uma pessoa, comece pela relação e pelo clima de agora (seção Comigo).
        \(Resposta.pedidoFontes)
        \(pedidoAcoes)

        \(historico.isEmpty ? "" : "Conversa até aqui\n<<<\n\(antes)\n>>>\n")
        \(turno(q, cita: cita))
        """
    }

    /// Mensagem seguinte numa sessão que continua: o Claude já tem a conversa e as regras.
    static func promptTurno(_ q: String, cita: [Citacao]) -> String {
        """
        \(turno(q, cita: cita))

        (Mesmas regras de antes, linha FONTES no fim e o bloco <acoes> quando couber.)
        """
    }

    static func turno(_ q: String, cita: [Citacao]) -> String {
        guard !cita.isEmpty else { return "Brenno agora: \(q)" }
        let c = cita.map { "\($0.deMim ? "Brenno" : "Pink"): \($0.texto)" }.joined(separator: "\n\n")
        return "O Brenno marcou estas mensagens da conversa e está respondendo a elas\n<<<\n\(c)\n>>>\nBrenno agora: \(q)"
    }

    static func linha(_ m: Mensagem) -> String {
        let c = m.cita.isEmpty ? "" : " (respondendo a: \(m.cita.map { String($0.texto.prefix(200)) }.joined(separator: " / ")))"
        return "\(m.deMim ? "Brenno" : "Pink")\(c): \(m.texto)"
    }

    /// Tira o bloco <acoes>...</acoes> do texto e lê os botões. Com o bloco ainda chegando, só corta.
    static func separar(_ bruto: String) -> (texto: String, acoes: [AcaoConversa]) {
        guard let ini = bruto.range(of: "<acoes", options: .caseInsensitive) else { return (bruto, []) }
        let antes = String(bruto[..<ini.lowerBound])
        var miolo = String(bruto[ini.upperBound...])
        var depois = ""
        if let fim = miolo.range(of: "</acoes>", options: .caseInsensitive) {
            depois = String(miolo[fim.upperBound...])
            miolo = String(miolo[..<fim.lowerBound])
        }
        var acoes: [AcaoConversa] = []
        if let a = miolo.firstIndex(of: "["), let b = miolo.lastIndex(of: "]"), a < b,
           let d = String(miolo[a...b]).data(using: .utf8),
           let lista = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
            acoes = Array(lista.compactMap(AcaoConversa.init(json:)).prefix(6))
        }
        let texto = (antes + "\n" + depois).trimmingCharacters(in: .whitespacesAndNewlines)
        return (texto, acoes)
    }
}
