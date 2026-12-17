import Foundation

/// O que o transcritor devolve: o texto e os trechos com tempo, contados do começo do áudio.
struct Transcrito: Equatable, Sendable {
    var texto: String
    var trechos: [Trecho]
}

/// Resposta a um envio ou a uma consulta: pronto, ou ainda andando no servidor.
enum Envio: Equatable, Sendable {
    case pronto(Transcrito)
    /// `consulta` é o caminho da tarefa (/tarefas/<id>); `progresso` vai de 0 a 1.
    case tarefa(consulta: String, progresso: Double)
}

/// Quem transforma a gravação em texto. Em produção é o transcritor da DataClix; nos testes, um de mentira.
protocol ServicoTranscricao: Sendable {
    func enviar(_ arquivo: URL, dicas: String) async throws -> Envio
    func consultar(_ consulta: String) async throws -> Envio
}

/// O transcritor da DataClix (whisper na GPU da empresa). Vai por HTTPS pela internet, não precisa de Tailscale neste Mac.
struct TranscritorDataClix: ServicoTranscricao {
    let base: URL
    let chave: String

    /// Endereço e chave vêm do servidor MCP "transcritor" já cadastrado no Claude Code (~/.claude.json).
    /// São lidos na hora e nunca copiados pro Pink, pros ajustes nem pro repositório.
    static func doClaudeCode(_ arquivo: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.claude.json")) throws -> TranscritorDataClix {
        guard let d = try? Data(contentsOf: arquivo),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = (o["mcpServers"] as? [String: Any])?["transcritor"] as? [String: Any],
              let texto = s["url"] as? String, let url = URL(string: texto), url.scheme == "https",
              let cab = s["headers"] as? [String: String],
              let aut = cab.first(where: { $0.key.lowercased() == "authorization" })?.value,
              aut.lowercased().hasPrefix("bearer ") else { throw Transcricao.Erro.semChave }
        let raiz = url.lastPathComponent == "mcp" ? url.deletingLastPathComponent() : url
        return TranscritorDataClix(base: raiz, chave: String(aut.dropFirst(7)).trimmingCharacters(in: .whitespaces))
    }

    /// Resposta do POST /transcrever (200 pronto ou 202 tarefa) e do GET /tarefas/<id>.
    struct Resposta: Decodable {
        var texto: String?
        var trechos: [Trecho]?
        var estado: String?
        var consulta: String?
        var progresso: Double?
        var resultado: Feito?
        var erro: String?
        struct Feito: Decodable { var texto: String?; var trechos: [Trecho]? }
    }
    private struct Recusa: Decodable { var erro: String?; var mensagem: String? }

    func enviar(_ arquivo: URL, dicas: String) async throws -> Envio {
        let fronteira = "pink-\(UUID().uuidString)"
        var corpo = Data()
        if !dicas.isEmpty {
            corpo.append(Data("--\(fronteira)\r\nContent-Disposition: form-data; name=\"dicas\"\r\n\r\n\(dicas)\r\n".utf8))
        }
        corpo.append(Data("--\(fronteira)\r\nContent-Disposition: form-data; name=\"arquivo\"; filename=\"\(arquivo.lastPathComponent)\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        corpo.append(try Data(contentsOf: arquivo))
        corpo.append(Data("\r\n--\(fronteira)--\r\n".utf8))
        // subir uma reunião de 3 h (uns 45 MB) numa internet ruim leva minutos
        var p = pedido("transcrever", espera: 900)
        p.httpMethod = "POST"
        p.setValue("multipart/form-data; boundary=\(fronteira)", forHTTPHeaderField: "Content-Type")
        p.httpBody = corpo
        let r = try await mandar(p)
        if let t = r.texto { return .pronto(Transcrito(texto: t, trechos: r.trechos ?? [])) }
        guard let c = r.consulta else { throw Transcricao.Erro.falhou("O transcritor respondeu de um jeito que eu não entendi.") }
        return .tarefa(consulta: c, progresso: r.progresso ?? 0)
    }

    func consultar(_ consulta: String) async throws -> Envio {
        try TranscritorDataClix.ler(try await mandar(pedido(consulta, espera: 60)), consulta: consulta)
    }

    /// O que uma consulta de tarefa quer dizer.
    static func ler(_ r: Resposta, consulta: String) throws -> Envio {
        switch r.estado {
        case "concluida": return .pronto(Transcrito(texto: r.resultado?.texto ?? "", trechos: r.resultado?.trechos ?? []))
        case "falhou": throw Transcricao.Erro.falhou("O transcritor não conseguiu ler esse áudio. \(r.erro ?? "")".trimmingCharacters(in: .whitespaces))
        default: return .tarefa(consulta: consulta, progresso: r.progresso ?? 0)
        }
    }

    private func pedido(_ caminho: String, espera: TimeInterval) -> URLRequest {
        var p = URLRequest(url: base.appendingPathComponent(caminho.trimmingCharacters(in: CharacterSet(charactersIn: "/"))), timeoutInterval: espera)
        p.setValue("Bearer \(chave)", forHTTPHeaderField: "Authorization")
        return p
    }

    private func mandar(_ p: URLRequest) async throws -> Resposta {
        let d: Data, r: URLResponse
        do { (d, r) = try await URLSession.shared.data(for: p) } catch { throw Transcricao.Erro.semConexao }
        let codigo = (r as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(codigo), let x = try? JSONDecoder().decode(Resposta.self, from: d) { return x }
        let recusa = try? JSONDecoder().decode(Recusa.self, from: d)
        throw TranscritorDataClix.erro(codigo, recusa?.mensagem)
    }

    static func erro(_ codigo: Int, _ mensagem: String?) -> Transcricao.Erro {
        switch codigo {
        case 401, 403: return .chaveRecusada
        // a tarefa some quando o servidor reinicia ou 1 h depois de pronta
        case 404, 410: return .tarefaPerdida
        case 429, 503, 504: return .ocupado
        case 500..<600: return .semConexao
        default: return .falhou("O transcritor recusou o áudio. \(mensagem ?? "Código \(codigo).")")
        }
    }
}

/// Manda a gravação inteira de uma vez (o servidor aceita até 3 h, pula o silêncio e devolve o tempo de cada trecho)
/// e acompanha a tarefa até ficar pronta. Em .trabalho/<base> ficam o áudio enviado e o endereço da tarefa:
/// pausar, fechar o Pink ou cair a rede volta a consultar a mesma tarefa, e se o servidor a esqueceu, manda de novo.
enum Transcricao {
    enum Erro: LocalizedError, Equatable {
        case semFFmpeg, semChave, chaveRecusada, semConexao, ocupado, parado, tarefaPerdida, pausada, falhou(String)
        var errorDescription: String? {
            switch self {
            case .semFFmpeg: return "Falta o ffmpeg. Rode no Terminal brew install ffmpeg"
            case .semChave: return "Não achei a chave do transcritor. Ela fica no servidor MCP transcritor do Claude Code."
            case .chaveRecusada: return "O transcritor recusou a chave. Confere a chave do servidor transcritor no Claude Code."
            case .semConexao: return "Não alcancei o transcritor. Confere a sua internet. Se ela estiver boa, o servidor da DataClix pode estar fora do ar. Quando voltar, eu continuo de onde parou."
            case .ocupado: return "O transcritor está ocupado demais agora. Tenta de novo daqui a pouco."
            case .parado: return "O transcritor parou de andar nessa gravação. Tenta de novo daqui a pouco: eu continuo o mesmo pedido."
            case .tarefaPerdida: return "O transcritor perdeu esse pedido. Vou mandar de novo."
            case .pausada: return "Transcrição pausada. Continua de onde parou."
            case .falhou(let m): return m
            }
        }
        var passageiro: Bool { self == .semConexao || self == .ocupado }
    }

    /// O servidor aceita até 500 caracteres de dicas: corta na última vírgula que couber.
    static func dicas(_ nomes: String) -> String {
        let n = nomes.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard n.count > 500 else { return n }
        let corte = String(n.prefix(500))
        return corte.lastIndex(of: ",").map { String(corte[..<$0]) } ?? corte
    }

    /// Transcreve e grava <base>.txt e <base>.trechos.json do lado do áudio.
    /// `intervalo`: segundos entre consultas. `parado`: quanto tempo sem o progresso andar antes de desistir.
    static func transcrever(_ audio: URL, servico: ServicoTranscricao? = nil, dicas nomes: String = Prefs.shared.dicionario,
                            esperas: [Double] = [2, 5, 15, 30], intervalo: Double = 3, parado: Double = 600) async throws -> String {
        guard let ffmpeg = Shell.which("ffmpeg") else { throw Erro.semFFmpeg }
        let servico = try servico ?? TranscritorDataClix.doClaudeCode()
        let fm = FileManager.default
        let semExt = audio.deletingPathExtension()
        let base = semExt.lastPathComponent
        let trabalho = audio.deletingLastPathComponent().appendingPathComponent(".trabalho/\(base)")
        let progresso = semExt.appendingPathExtension("progresso")
        let pausar = trabalho.appendingPathComponent("pausar")
        let arqTarefa = trabalho.appendingPathComponent("tarefa.txt")
        let envio = trabalho.appendingPathComponent("envio.m4a")
        try fm.createDirectory(at: trabalho, withIntermediateDirectories: true)
        try? fm.removeItem(at: pausar)

        func andou(_ a: Andamento) { try? JSONEncoder().encode(a).write(to: progresso, options: .atomic) }
        func mandar() async throws -> Envio {
            // mono 16 kHz, que é o que o modelo usa: 3 h viram uns 45 MB e sobem rápido
            if !fm.fileExists(atPath: envio.path) {
                let parcial = trabalho.appendingPathComponent("envio-parcial.m4a")
                let c = await Shell.rodar(ffmpeg, ["-y", "-hide_banner", "-nostats", "-i", audio.path,
                                                   "-ac", "1", "-ar", "16000", "-c:a", "aac", "-b:a", "32k", parcial.path])
                guard c.ok else { throw Erro.falhou("Não consegui preparar o áudio. \(c.err.suffix(160))") }
                try fm.moveItem(at: parcial, to: envio)
            }
            if fm.fileExists(atPath: pausar.path) { throw Erro.pausada }
            let e = try await insistir(esperas) { try await servico.enviar(envio, dicas: dicas(nomes)) }
            if case .tarefa(let c, _) = e { try Data(c.utf8).write(to: arqTarefa, options: .atomic) }
            return e
        }

        andou(Andamento(fracao: 0))
        var estado: Envio
        if let c = try? String(contentsOf: arqTarefa, encoding: .utf8), !c.isEmpty {
            estado = .tarefa(consulta: c, progresso: 0)
        } else {
            estado = try await mandar()
        }

        // acompanha a tarefa; o servidor intercala os pedidos, então uma reunião longa só demora, não trava
        var reenvios = 0
        var ultimo = (progresso: -1.0, quando: Date())
        var inicio: (progresso: Double, quando: Date)?
        while case .tarefa(let consulta, let p) = estado {
            if p > ultimo.progresso { ultimo = (p, Date()) }
            if inicio == nil, p > 0 { inicio = (p, Date()) }
            let falta = inicio.flatMap { i -> Double? in
                let ritmo = (p - i.progresso) / max(Date().timeIntervalSince(i.quando), 0.1)
                return ritmo > 0 ? (1 - p) / ritmo : nil
            }
            andou(Andamento(fracao: p, faltaSeg: falta))
            if fm.fileExists(atPath: pausar.path) { throw Erro.pausada }
            if Date().timeIntervalSince(ultimo.quando) > parado { throw Erro.parado }
            try await Task.sleep(for: .seconds(intervalo))
            do {
                estado = try await insistir(esperas) { try await servico.consultar(consulta) }
            } catch Erro.tarefaPerdida where reenvios < 2 {
                reenvios += 1
                try? fm.removeItem(at: arqTarefa)
                ultimo = (-1, Date()); inicio = nil
                estado = try await mandar()
            }
        }
        guard case .pronto(let feito) = estado else { throw Erro.falhou("O transcritor respondeu de um jeito que eu não entendi.") }

        // grava e limpa
        let trechos = feito.trechos.map { Trecho(inicio: $0.inicio, fim: $0.fim, texto: $0.texto.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.texto.isEmpty }
        let texto = feito.texto.trimmingCharacters(in: .whitespacesAndNewlines)
        try JSONEncoder().encode(trechos).write(to: semExt.appendingPathExtension("trechos.json"), options: .atomic)
        try Data(texto.utf8).write(to: semExt.appendingPathExtension("txt"), options: .atomic)
        try? fm.removeItem(at: trabalho)
        try? fm.removeItem(at: progresso)
        return texto
    }

    /// Rede piscou ou fila cheia: espera um pouco mais a cada vez antes de desistir.
    private static func insistir<T>(_ esperas: [Double], _ f: () async throws -> T) async throws -> T {
        for e in esperas {
            do { return try await f() } catch let x as Erro where x.passageiro { try await Task.sleep(for: .seconds(e)) }
        }
        return try await f()
    }
}
