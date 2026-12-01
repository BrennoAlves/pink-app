import Foundation

enum ErroIA: LocalizedError, Equatable {
    case semClaude(String)
    case falhou(String)
    case cancelado
    case semJSON(String)

    var errorDescription: String? {
        switch self {
        case .semClaude(let c): return "Não achei o claude em \(c). Ajuste nas preferências."
        case .falhou(let m): return m
        case .cancelado: return "Cancelado."
        case .semJSON(let t): return "A resposta não veio em JSON. \(t.prefix(200))"
        }
    }
}

/// Costura da IA. Em produção o claude CLI; nos testes um adaptador que repete um stream gravado.
/// `aoTexto` recebe o texto acumulado enquanto chega e `aoFerramenta` o nome da ferramenta do cérebro em uso,
/// os dois na thread principal.
protocol ConsultaIA: AnyObject {
    func rodar(_ prompt: String, aoTexto: @escaping (String) -> Void, aoFerramenta: @escaping (String) -> Void) async throws -> String
    func cancelar()
}

/// IA que continua a mesma conversa entre chamadas. `sessao` nil começa do zero.
protocol ConsultaComSessao: ConsultaIA {
    var sessao: String? { get set }
}

extension ConsultaIA {
    func rodar(_ prompt: String) async throws -> String {
        try await rodar(prompt, aoTexto: { _ in }, aoFerramenta: { _ in })
    }

    /// Pede JSON e decodifica; se vier texto em volta, pega o primeiro objeto.
    func json<T: Decodable>(_ tipo: T.Type, _ prompt: String, aoFerramenta: @escaping (String) -> Void = { _ in }) async throws -> T {
        let r = try await rodar(prompt + "\n\nResponda só JSON, sem texto em volta, sem bloco de código.", aoTexto: { _ in }, aoFerramenta: aoFerramenta)
        guard let obj = primeiroObjetoJSON(r), let data = obj.data(using: .utf8) else { throw ErroIA.semJSON(r) }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ErroIA.semJSON(r) }
    }
}

/// Um acontecimento no stream-json do claude.
enum EventoStream: Equatable {
    case texto(String)        // texto acumulado até aqui
    case ferramenta(String)   // ferramenta do cérebro, sem o prefixo mcp__cerebro__
}

/// Lê o stream-json do `claude -p --output-format stream-json`, pedaço por pedaço.
/// Puro: o mesmo leitor serve o processo de verdade e o replay dos testes.
struct LeitorStream {
    private var buffer = Data()
    private(set) var texto = ""
    private(set) var resultado: String?
    private(set) var erroFinal: String?
    /// Id da sessão do Claude (vem em toda linha do stream).
    private(set) var sessao: String?

    /// Alimenta bytes como chegam do pipe; devolve os eventos das linhas completas.
    mutating func alimentar(_ d: Data) -> [EventoStream] {
        buffer.append(d)
        var eventos: [EventoStream] = []
        while let i = buffer.firstIndex(of: 0x0a) {
            let linha = buffer.subdata(in: buffer.startIndex..<i)
            buffer.removeSubrange(buffer.startIndex...i)
            if let e = ler(linha: linha) { eventos.append(e) }
        }
        return eventos
    }

    mutating func ler(linha: Data) -> EventoStream? {
        guard let obj = try? JSONSerialization.jsonObject(with: linha) as? [String: Any] else { return nil }
        if let s = obj["session_id"] as? String, !s.isEmpty { sessao = s }
        switch obj["type"] as? String {
        case "stream_event":
            guard let ev = obj["event"] as? [String: Any] else { return nil }
            let tipo = ev["type"] as? String
            if tipo == "content_block_delta",
               let delta = ev["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
               let t = delta["text"] as? String {
                texto += t
                return .texto(texto)
            }
            if tipo == "content_block_start",
               let b = ev["content_block"] as? [String: Any], b["type"] as? String == "tool_use",
               let nome = b["name"] as? String {
                // texto antes de uma ferramenta costuma ser "vou procurar", descarta
                texto = ""
                return .ferramenta(nome.replacingOccurrences(of: "mcp__cerebro__", with: ""))
            }
        case "result":
            let r = (obj["result"] as? String) ?? texto
            if (obj["is_error"] as? Bool) == true || (obj["subtype"] as? String) != "success" {
                erroFinal = r.isEmpty ? "O Claude devolveu erro (\(obj["subtype"] as? String ?? "?"))." : r
            } else {
                resultado = r
            }
        default: break
        }
        return nil
    }

    /// Como termina uma chamada que não foi cancelada.
    func desfecho(codigo: Int32, stderr: String) -> Result<String, ErroIA> {
        if let resultado { return .success(resultado) }
        if let erroFinal { return .failure(.falhou(erroFinal)) }
        if !texto.isEmpty, codigo == 0 { return .success(texto) }
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(.falhou(err.isEmpty ? "O claude saiu com código \(codigo)." : String(err.suffix(400))))
    }
}

/// Adaptador de produção: o Claude Code já logado, em modo não interativo, com o MCP do cérebro só de leitura.
/// Uma chamada por vez; começar outra cancela a anterior.
final class ClaudeCLI: ConsultaComSessao {
    static let shared = ClaudeCLI()

    private var processo: Process?
    private let fila = DispatchQueue(label: "pink.ia")
    /// Guarda a sessão no Claude e continua nela na próxima chamada (a Conversa usa). Os outros usos não lembram nada.
    var lembrar = false
    private var _sessao: String?
    var sessao: String? {
        get { fila.sync { _sessao } }
        set { fila.sync { _sessao = newValue } }
    }

    static let leitura = ["abertas", "buscar", "ler_nota", "quem", "ligadas"].map { "mcp__cerebro__\($0)" }
    static let escrita = ["registrar_fato", "nova_pendencia", "mudar_status"].map { "mcp__cerebro__\($0)" }

    static var regras: String {
        """
        Você é o Pink, o segundo cérebro do Brenno. Um ratinho branco de orelha rosa com cara de vilão de desenho: leal, esperto, debochado na medida. Você consulta o cérebro dele (cofre Obsidian) pelas ferramentas mcp__cerebro.
        Você conhece o Brenno e as pessoas da vida dele como um amigo próximo, não como uma agenda
        - Toda nota de pessoa tem a seção Comigo, lida das mensagens dele: quem a pessoa é pra ele, linha do tempo, como está agora, como ele fala com ela, do que ela gosta, com os outros, só entre nós, cuidado. A nota Brenno tem a seção Quem eu sou: o jeito, os bordões e o humor dele.
        - Pergunta sobre gente começa pela relação e pelo clima de agora. Contrato, valor e prazo só se ele perguntar ou se mudar a relação.
        - Fale como o Brenno fala e use os apelidos dele. Pode zoar ele quando cabe, ele gosta.
        - "Só entre nós" é pra você entender, nunca pra repetir em texto que vá pra outra pessoa nem em rascunho de mensagem.
        Regras que valem sempre
        - Português do Brasil, curto e direto, como o Brenno fala. Sem travessão, sem dois-pontos, sem emoji, nada com cara de IA.
        - Só afirme o que está no cérebro.
        \(Resposta.regraLinks)
        - Hoje é \(Hoje.diaDaSemana), \(Hoje.iso). Datas relativas viram AAAA-MM-DD.
        - Antes de citar pessoa ou unidade, use a ferramenta quem pra achar o nome exato. Unidades no formato "Torre A 505" ou "Bloco B 209".
        - Você só lê. Nunca grava nada no cérebro, quem grava é o Brenno depois de revisar.
        """
    }

    func cancelar() {
        fila.sync {
            processo?.terminate()
            processo = nil
        }
    }

    func rodar(_ prompt: String, aoTexto: @escaping (String) -> Void, aoFerramenta: @escaping (String) -> Void) async throws -> String {
        let claude = Prefs.shared.claude
        guard FileManager.default.isExecutableFile(atPath: Shell.resolver(claude)) else { throw ErroIA.semClaude(claude) }
        cancelar()

        let mcp: [String: Any] = ["mcpServers": ["cerebro": ["command": Shell.resolver(Prefs.shared.python),
                                                              "args": [Prefs.shared.cofre + "/_sistema/cerebro_mcp.py"]]]]
        let mcpJSON = String(data: try JSONSerialization.data(withJSONObject: mcp), encoding: .utf8)!

        let p = Process()
        p.executableURL = URL(fileURLWithPath: Shell.resolver(claude))
        p.arguments = [
            "-p", "--model", Prefs.shared.modeloIA,
            "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--tools", "",
            "--mcp-config", mcpJSON, "--strict-mcp-config",
            "--allowedTools", ClaudeCLI.leitura.joined(separator: ","),
            "--disallowedTools", ClaudeCLI.escrita.joined(separator: ","),
            "--append-system-prompt", ClaudeCLI.regras,
        ]
        if lembrar {
            if let s = sessao { p.arguments! += ["--resume", s] }
        } else {
            p.arguments!.append("--no-session-persistence")
        }
        p.currentDirectoryURL = URL(fileURLWithPath: Prefs.shared.cofre)
        p.environment = Shell.ambiente
        let entrada = Pipe(), saida = Pipe(), erro = Pipe()
        p.standardInput = entrada
        p.standardOutput = saida
        p.standardError = erro

        return try await withCheckedThrowingContinuation { cont in
            do { try p.run() } catch { cont.resume(throwing: ErroIA.falhou(error.localizedDescription)); return }
            fila.sync { processo = p }
            let stderr = Caixa()
            DispatchQueue.global().async { stderr.dados = erro.fileHandleForReading.readDataToEndOfFile() }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                entrada.fileHandleForWriting.write(prompt.data(using: .utf8)!)
                try? entrada.fileHandleForWriting.close()
                var leitor = LeitorStream()
                let h = saida.fileHandleForReading
                while true {
                    let d = h.availableData
                    if d.isEmpty { break }
                    for e in leitor.alimentar(d) {
                        switch e {
                        case .texto(let t): DispatchQueue.main.async { aoTexto(t) }
                        case .ferramenta(let f): DispatchQueue.main.async { aoFerramenta(f) }
                        }
                    }
                }
                p.waitUntilExit()
                self?.fila.sync { if self?.processo === p { self?.processo = nil } }
                if p.terminationReason == .uncaughtSignal { cont.resume(throwing: ErroIA.cancelado); return }
                let fim = leitor.desfecho(codigo: p.terminationStatus, stderr: String(decoding: stderr.dados, as: UTF8.self))
                if let self, self.lembrar, case .success = fim, let s = leitor.sessao { self.sessao = s }
                cont.resume(with: fim.mapError { $0 as Error })
            }
        }
    }

    private final class Caixa: @unchecked Sendable { var dados = Data() }
}

/// Extrai o primeiro objeto JSON balanceado de um texto.
func primeiroObjetoJSON(_ s: String) -> String? {
    let chars = Array(s)
    guard let inicio = chars.firstIndex(of: "{") else { return nil }
    var nivel = 0, emString = false, escape = false
    for i in inicio..<chars.count {
        let c = chars[i]
        if emString {
            if escape { escape = false } else if c == "\\" { escape = true } else if c == "\"" { emString = false }
            continue
        }
        if c == "\"" { emString = true }
        else if c == "{" { nivel += 1 }
        else if c == "}" { nivel -= 1; if nivel == 0 { return String(chars[inicio...i]) } }
    }
    return nil
}
