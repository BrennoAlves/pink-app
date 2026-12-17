import Foundation

/// Quem transforma um pedaço curto de áudio em texto. Em produção é o transcritor da DataClix; nos testes, um de mentira.
protocol ServicoTranscricao: Sendable {
    func transcrever(_ arquivo: URL) async throws -> String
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

    private struct Resposta: Decodable {
        var texto: String?
        var estado: String?
        var consulta: String?
        struct Feito: Decodable { var texto: String? }
        var resultado: Feito?
    }
    private struct Recusa: Decodable { var erro: String?; var mensagem: String? }

    func transcrever(_ arquivo: URL) async throws -> String {
        let fronteira = "pink-\(UUID().uuidString)"
        var corpo = Data("--\(fronteira)\r\nContent-Disposition: form-data; name=\"arquivo\"; filename=\"\(arquivo.lastPathComponent)\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8)
        corpo.append(try Data(contentsOf: arquivo))
        corpo.append(Data("\r\n--\(fronteira)--\r\n".utf8))
        var p = pedido("transcrever")
        p.httpMethod = "POST"
        p.setValue("multipart/form-data; boundary=\(fronteira)", forHTTPHeaderField: "Content-Type")
        p.httpBody = corpo
        var r = try await mandar(p)
        if let t = r.texto { return t }
        // fila cheia de gente: vira tarefa, e a gente pergunta até ficar pronta
        guard let consulta = r.consulta else { throw Transcricao.Erro.falhou("O transcritor respondeu de um jeito que eu não entendi.") }
        for _ in 0..<300 {
            try await Task.sleep(for: .seconds(3))
            r = try await mandar(pedido(consulta))
            if r.estado == "concluida" { return r.resultado?.texto ?? "" }
            if r.estado == "falhou" { throw Transcricao.Erro.falhou("O transcritor não conseguiu ler um pedaço do áudio.") }
        }
        throw Transcricao.Erro.ocupado
    }

    private func pedido(_ caminho: String) -> URLRequest {
        var p = URLRequest(url: base.appendingPathComponent(caminho.trimmingCharacters(in: CharacterSet(charactersIn: "/"))), timeoutInterval: 180)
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
        case 429, 503, 504: return .ocupado
        case 500..<600: return .semConexao
        default: return .falhou("O transcritor recusou o áudio. \(mensagem ?? "Código \(codigo).")")
        }
    }
}

/// Corta a gravação em pedaços de até 1 minuto (no silêncio, pra não partir palavra), manda um por um e junta tudo.
/// Os pedaços prontos ficam em .trabalho/<base>: pausar, fechar o Pink ou cair a rede continua de onde parou.
/// O transcritor não devolve o tempo de cada frase nem aceita mais de 30 min; os pedaços resolvem os dois.
enum Transcricao {
    enum Erro: LocalizedError, Equatable {
        case semFFmpeg, semChave, chaveRecusada, semConexao, ocupado, pausada, falhou(String)
        var errorDescription: String? {
            switch self {
            case .semFFmpeg: return "Falta o ffmpeg. Rode no Terminal brew install ffmpeg"
            case .semChave: return "Não achei a chave do transcritor. Ela fica no servidor MCP transcritor do Claude Code."
            case .chaveRecusada: return "O transcritor recusou a chave. Confere a chave do servidor transcritor no Claude Code."
            case .semConexao: return "Não alcancei o transcritor. Confere a sua internet. Se ela estiver boa, o servidor da DataClix pode estar fora do ar. O que já foi transcrito ficou guardado."
            case .ocupado: return "O transcritor está ocupado demais agora. Tenta de novo daqui a pouco. O que já foi transcrito ficou guardado."
            case .pausada: return "Transcrição pausada. Continua de onde parou."
            case .falhou(let m): return m
            }
        }
        var passageiro: Bool { self == .semConexao || self == .ocupado }
    }

    static let maximo = 60.0, minimo = 30.0
    /// Pico abaixo disso é pedaço mudo: nem manda (o modelo inventa frase em cima de silêncio).
    static let mudo = -45.0

    /// Onde cortar: no meio do silêncio mais longo entre 30 e 60 s do pedaço; sem silêncio, nos 60 s.
    static func cortes(total: Double, silencios: [ClosedRange<Double>]) -> [[Double]] {
        var saida: [[Double]] = []
        var ini = 0.0
        while total - ini > maximo {
            let janela = (ini + minimo)...(ini + maximo)
            let melhor = silencios.compactMap { s -> (meio: Double, dura: Double)? in
                let meio = (s.lowerBound + s.upperBound) / 2
                return janela.contains(meio) ? (meio, s.upperBound - s.lowerBound) : nil
            }.max { $0.dura < $1.dura }
            let fim = melhor?.meio ?? janela.upperBound
            saida.append([ini, fim])
            ini = fim
        }
        if total > ini { saida.append([ini, total]) }
        return saida
    }

    /// Linhas "silence_start: 12.3" e "silence_end: 13.1 | ..." do silencedetect.
    static func lerSilencios(_ log: String) -> [ClosedRange<Double>] {
        var saida: [ClosedRange<Double>] = []
        var ini: Double?
        for l in log.split(whereSeparator: \.isNewline) {
            if let v = numero(l, depois: "silence_start: ") { ini = max(0, v) }
            else if let v = numero(l, depois: "silence_end: "), let i = ini, v > i { saida.append(i...v); ini = nil }
        }
        return saida
    }

    static func numero(_ l: Substring, depois marca: String) -> Double? {
        guard let r = l.range(of: marca) else { return nil }
        return Double(l[r.upperBound...].prefix { !$0.isWhitespace })
    }

    /// Transcreve e grava <base>.txt e <base>.trechos.json do lado do áudio.
    static func transcrever(_ audio: URL, servico: ServicoTranscricao? = nil,
                            esperas: [Double] = [2, 5, 15, 30]) async throws -> String {
        guard let ffmpeg = Shell.which("ffmpeg"), let ffprobe = Shell.which("ffprobe") else { throw Erro.semFFmpeg }
        let servico = try servico ?? TranscritorDataClix.doClaudeCode()
        let fm = FileManager.default
        let semExt = audio.deletingPathExtension()
        let base = semExt.lastPathComponent
        let trabalho = audio.deletingLastPathComponent().appendingPathComponent(".trabalho/\(base)")
        let progresso = semExt.appendingPathExtension("progresso")
        let pausar = trabalho.appendingPathComponent("pausar")
        try fm.createDirectory(at: trabalho, withIntermediateDirectories: true)
        try? fm.removeItem(at: pausar)

        // 1. onde cortar (uma vez só: retomar usa os mesmos cortes)
        let arqCortes = trabalho.appendingPathComponent("cortes.json")
        var partes = (try? JSONDecoder().decode([[Double]].self, from: Data(contentsOf: arqCortes))) ?? []
        if partes.isEmpty {
            let d = await Shell.rodar(ffprobe, ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", audio.path])
            guard let total = Double(d.out.trimmingCharacters(in: .whitespacesAndNewlines)), total > 0 else {
                throw Erro.falhou("Não consegui abrir esse áudio.")
            }
            let s = await Shell.rodar(ffmpeg, ["-hide_banner", "-nostats", "-i", audio.path, "-af", "silencedetect=noise=-32dB:d=0.35", "-f", "null", "-"])
            partes = cortes(total: total, silencios: lerSilencios(s.err))
            try JSONEncoder().encode(partes).write(to: arqCortes, options: .atomic)
        }
        let total = partes.last?.last ?? 1
        func pronto(_ i: Int) -> URL { trabalho.appendingPathComponent(String(format: "pedaco-%04d.json", i)) }

        // 2. pedaço por pedaço
        let comeco = Date()
        var feitoAgora = 0.0
        for (i, p) in partes.enumerated() where !fm.fileExists(atPath: pronto(i).path) {
            let velocidade = feitoAgora > 0 ? feitoAgora / max(Date().timeIntervalSince(comeco), 0.1) : nil
            let falta = partes.indices.filter { !fm.fileExists(atPath: pronto($0).path) }.reduce(0) { $0 + partes[$1][1] - partes[$1][0] }
            let a = Andamento(fracao: 1 - falta / total, bloco: i + 1, blocos: partes.count, feitos: i, velocidade: velocidade,
                              faltaSeg: velocidade.map { falta / $0 })
            try? JSONEncoder().encode(a).write(to: progresso, options: .atomic)
            if fm.fileExists(atPath: pausar.path) { throw Erro.pausada }

            let corte = trabalho.appendingPathComponent(String(format: "pedaco-%04d.m4a", i))
            let c = await Shell.rodar(ffmpeg, ["-y", "-hide_banner", "-nostats", "-ss", String(p[0]), "-t", String(p[1] - p[0]), "-i", audio.path,
                                               "-af", "volumedetect", "-ac", "1", "-ar", "16000", "-c:a", "aac", "-b:a", "64k", corte.path])
            defer { try? fm.removeItem(at: corte) }
            guard c.ok else { throw Erro.falhou("Não consegui cortar o áudio. \(c.err.suffix(160))") }
            let pico = c.err.split(whereSeparator: \.isNewline).compactMap { numero($0, depois: "max_volume: ") }.first ?? 0
            let texto = pico < mudo ? "" : try await insistir(esperas) { try await servico.transcrever(corte) }
            let t = Trecho(inicio: p[0], fim: p[1], texto: texto.trimmingCharacters(in: .whitespacesAndNewlines))
            try JSONEncoder().encode(t).write(to: pronto(i), options: .atomic)
            feitoAgora += p[1] - p[0]
        }

        // 3. junta e limpa
        let trechos = try partes.indices.map { try JSONDecoder().decode(Trecho.self, from: Data(contentsOf: pronto($0))) }.filter { !$0.texto.isEmpty }
        let texto = trechos.map(\.texto).joined(separator: " ")
        try JSONEncoder().encode(trechos).write(to: semExt.appendingPathExtension("trechos.json"), options: .atomic)
        try Data(texto.utf8).write(to: semExt.appendingPathExtension("txt"), options: .atomic)
        try? fm.removeItem(at: trabalho)
        try? fm.removeItem(at: progresso)
        return texto
    }

    /// Rede piscou ou fila cheia: espera um pouco mais a cada vez antes de desistir.
    private static func insistir(_ esperas: [Double], _ f: () async throws -> String) async throws -> String {
        for e in esperas {
            do { return try await f() } catch let x as Erro where x.passageiro { try await Task.sleep(for: .seconds(e)) }
        }
        return try await f()
    }
}
