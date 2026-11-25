import Foundation

enum ErroIA: LocalizedError {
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

/// Chama o Claude Code já logado, em modo não interativo, com o MCP do cérebro só de leitura.
/// Uma chamada por vez.
final class IA {
    static let shared = IA()

    private var processo: Process?
    private let fila = DispatchQueue(label: "pink.ia")
    var ocupada: Bool { processo != nil }

    static let leitura = ["abertas", "buscar", "ler_nota", "quem", "ligadas"].map { "mcp__cerebro__\($0)" }
    static let escrita = ["registrar_fato", "nova_pendencia", "mudar_status"].map { "mcp__cerebro__\($0)" }

    static var regras: String {
        """
        Você é o Pink, o assistente do Brenno, diretor de operações do Grupo Acme. Você consulta o cérebro dele (cofre Obsidian) pelas ferramentas mcp__cerebro.
        Regras que valem sempre
        - Português do Brasil, curto e direto, como o Brenno fala. Sem travessão, sem dois-pontos, sem emoji, nada com cara de IA.
        - Só afirme o que está no cérebro.
        - Links pra notas vão no próprio nome dentro da frase, com o nome exato do arquivo, tipo "[[Marina Duarte]] é do marketing" ou "a reunião com [[Otávio]]". Nunca ponha [[Nota]] solto no fim da frase como fonte.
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

    /// Roda um prompt. `aoTexto` recebe o texto acumulado enquanto chega; `aoFerramenta` o nome da ferramenta do cérebro em uso.
    func rodar(_ prompt: String,
               extraSistema: String = "",
               aoTexto: @escaping (String) -> Void = { _ in },
               aoFerramenta: @escaping (String) -> Void = { _ in }) async throws -> String {
        let claude = Prefs.shared.claude
        guard FileManager.default.isExecutableFile(atPath: Shell.resolver(claude)) else { throw ErroIA.semClaude(claude) }
        if ocupada { cancelar() }

        let mcp: [String: Any] = ["mcpServers": ["cerebro": ["command": Shell.resolver(Prefs.shared.python),
                                                              "args": [Prefs.shared.cofre + "/_sistema/cerebro_mcp.py"]]]]
        let mcpJSON = String(data: try JSONSerialization.data(withJSONObject: mcp), encoding: .utf8)!

        let p = Process()
        p.executableURL = URL(fileURLWithPath: Shell.resolver(claude))
        p.arguments = [
            "-p",
            "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--tools", "",
            "--mcp-config", mcpJSON, "--strict-mcp-config",
            "--allowedTools", IA.leitura.joined(separator: ","),
            "--disallowedTools", IA.escrita.joined(separator: ","),
            "--no-session-persistence",
            "--append-system-prompt", IA.regras + (extraSistema.isEmpty ? "" : "\n" + extraSistema),
        ]
        p.currentDirectoryURL = URL(fileURLWithPath: Prefs.shared.cofre)
        p.environment = Shell.ambiente
        let entrada = Pipe(), saida = Pipe(), erro = Pipe()
        p.standardInput = entrada
        p.standardOutput = saida
        p.standardError = erro

        return try await withCheckedThrowingContinuation { cont in
            let estado = Leitor()
            do {
                try p.run()
            } catch {
                cont.resume(throwing: ErroIA.falhou(error.localizedDescription)); return
            }
            fila.sync { processo = p }
            DispatchQueue.global().async {
                estado.stderr = erro.fileHandleForReading.readDataToEndOfFile()
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                entrada.fileHandleForWriting.write(prompt.data(using: .utf8)!)
                try? entrada.fileHandleForWriting.close()
                let h = saida.fileHandleForReading
                while true {
                    let d = h.availableData
                    if d.isEmpty { break }
                    for linha in estado.alimentar(d) { IA.tratar(linha, estado, aoTexto, aoFerramenta) }
                }
                p.waitUntilExit()
                self?.fila.sync { if self?.processo === p { self?.processo = nil } }
                if p.terminationReason == .uncaughtSignal { cont.resume(throwing: ErroIA.cancelado); return }
                if let r = estado.resultado { cont.resume(returning: r); return }
                if let e = estado.erroFinal { cont.resume(throwing: ErroIA.falhou(e)); return }
                if !estado.texto.isEmpty, p.terminationStatus == 0 { cont.resume(returning: estado.texto); return }
                let err = String(decoding: estado.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                cont.resume(throwing: ErroIA.falhou(err.isEmpty ? "O claude saiu com código \(p.terminationStatus)." : String(err.suffix(400))))
            }
        }
    }

    private static func tratar(_ linha: Data, _ estado: Leitor, _ aoTexto: @escaping (String) -> Void, _ aoFerramenta: @escaping (String) -> Void) {
        guard let obj = try? JSONSerialization.jsonObject(with: linha) as? [String: Any] else { return }
        switch obj["type"] as? String {
        case "stream_event":
            guard let ev = obj["event"] as? [String: Any] else { return }
            let tipo = ev["type"] as? String
            if tipo == "content_block_delta",
               let delta = ev["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
               let t = delta["text"] as? String {
                estado.texto += t
                let atual = estado.texto
                DispatchQueue.main.async { aoTexto(atual) }
            } else if tipo == "content_block_start",
                      let b = ev["content_block"] as? [String: Any], b["type"] as? String == "tool_use",
                      let nome = b["name"] as? String {
                // texto antes de uma ferramenta costuma ser "vou procurar", descarta
                estado.texto = ""
                let curto = nome.replacingOccurrences(of: "mcp__cerebro__", with: "")
                DispatchQueue.main.async { aoFerramenta(curto) }
            }
        case "result":
            let r = (obj["result"] as? String) ?? estado.texto
            if (obj["is_error"] as? Bool) == true || (obj["subtype"] as? String) != "success" {
                estado.erroFinal = r.isEmpty ? "O Claude devolveu erro (\(obj["subtype"] as? String ?? "?"))." : r
            } else {
                estado.resultado = r
            }
        default: break
        }
    }

    /// Pede JSON e decodifica; se vier texto em volta, pega o primeiro objeto.
    func json<T: Decodable>(_ tipo: T.Type, _ prompt: String, aoFerramenta: @escaping (String) -> Void = { _ in }) async throws -> T {
        let r = try await rodar(prompt + "\n\nResponda só JSON, sem texto em volta, sem bloco de código.", aoFerramenta: aoFerramenta)
        guard let obj = primeiroObjetoJSON(r), let data = obj.data(using: .utf8) else { throw ErroIA.semJSON(r) }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ErroIA.semJSON(r) }
    }
}

private final class Leitor: @unchecked Sendable {
    let lock = NSLock()
    var buffer = Data()
    var texto = ""
    var resultado: String?
    var erroFinal: String?
    var stderr = Data()

    func alimentar(_ d: Data) -> [Data] {
        lock.lock(); defer { lock.unlock() }
        buffer.append(d)
        var linhas: [Data] = []
        while let i = buffer.firstIndex(of: 0x0a) {
            linhas.append(buffer.subdata(in: buffer.startIndex..<i))
            buffer.removeSubrange(buffer.startIndex...i)
        }
        return linhas
    }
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
