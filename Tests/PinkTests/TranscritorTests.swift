import XCTest
@testable import Pink

/// Transcritor de mentira: responde em ordem e conta as chamadas.
final class TranscritorFalso: ServicoTranscricao, @unchecked Sendable {
    private let trava = NSLock()
    private var envios: [Result<Envio, Transcricao.Erro>]
    private var consultas: [Result<Envio, Transcricao.Erro>]
    private(set) var enviados = 0, consultados = 0
    private(set) var dicas: [String] = []
    private(set) var canais: [String] = []
    var aoConsultar: (Int) -> Void = { _ in }
    init(envios: [Result<Envio, Transcricao.Erro>] = [], consultas: [Result<Envio, Transcricao.Erro>] = []) {
        self.envios = envios; self.consultas = consultas
    }

    func enviar(_ arquivo: URL, dicas d: String) async throws -> Envio {
        // confere o que subiu: o áudio reduzido a mono 16 kHz
        if let fp = Shell.which("ffprobe") {
            let s = await Shell.rodar(fp, ["-v", "error", "-show_entries", "stream=sample_rate,channels", "-of", "csv=p=0", arquivo.path])
            trava.withLock { canais.append(s.out.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        let r = trava.withLock { () -> Result<Envio, Transcricao.Erro> in
            enviados += 1; dicas.append(d)
            return envios.isEmpty ? .failure(.falhou("envio a mais")) : envios.removeFirst()
        }
        return try r.get()
    }

    func consultar(_ consulta: String) async throws -> Envio {
        let (n, r) = trava.withLock { () -> (Int, Result<Envio, Transcricao.Erro>) in
            consultados += 1
            return (consultados, consultas.isEmpty ? .failure(.falhou("consulta a mais")) : consultas.removeFirst())
        }
        aoConsultar(n)
        return try r.get()
    }
}

final class TranscritorTests: XCTestCase {
    func pronto(_ texto: String, _ trechos: [Trecho] = []) -> Result<Envio, Transcricao.Erro> {
        .success(.pronto(Transcrito(texto: texto, trechos: trechos)))
    }
    func tarefa(_ c: String = "/tarefas/1", _ p: Double = 0) -> Result<Envio, Transcricao.Erro> {
        .success(.tarefa(consulta: c, progresso: p))
    }

    func testEnderecoEChaveVemDoClaudeCode() throws {
        let arq = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: arq) }
        try Data(#"{"mcpServers":{"transcritor":{"type":"http","url":"https://maquina.exemplo:8443/mcp","headers":{"Authorization":"Bearer teste123"}}}}"#.utf8).write(to: arq)
        let t = try TranscritorDataClix.doClaudeCode(arq)
        XCTAssertEqual(t.base.absoluteString, "https://maquina.exemplo:8443/")
        XCTAssertEqual(t.chave, "teste123")
        try Data(#"{"mcpServers":{}}"#.utf8).write(to: arq)
        XCTAssertThrowsError(try TranscritorDataClix.doClaudeCode(arq)) { XCTAssertEqual($0 as? Transcricao.Erro, .semChave) }
    }

    func testErrosDoServidorViramRecadoClaro() {
        XCTAssertEqual(TranscritorDataClix.erro(401, nil), .chaveRecusada)
        XCTAssertEqual(TranscritorDataClix.erro(404, nil), .tarefaPerdida)
        XCTAssertEqual(TranscritorDataClix.erro(503, "fila cheia"), .ocupado)
        XCTAssertEqual(TranscritorDataClix.erro(502, nil), .semConexao)
        XCTAssertFalse(TranscritorDataClix.erro(415, "formato").passageiro)
        XCTAssertFalse(TranscritorDataClix.erro(404, nil).passageiro, "tarefa perdida reenvia, não espera")
    }

    func testLeAsRespostasDoServidor() throws {
        let d = JSONDecoder()
        let andando = try d.decode(TranscritorDataClix.Resposta.self, from: Data(#"{"id":"1","estado":"processando","progresso":0.42}"#.utf8))
        XCTAssertEqual(try TranscritorDataClix.ler(andando, consulta: "/tarefas/1"), .tarefa(consulta: "/tarefas/1", progresso: 0.42))
        let fila = try d.decode(TranscritorDataClix.Resposta.self, from: Data(#"{"id":"1","estado":"na_fila"}"#.utf8))
        XCTAssertEqual(try TranscritorDataClix.ler(fila, consulta: "/tarefas/1"), .tarefa(consulta: "/tarefas/1", progresso: 0))
        let feita = try d.decode(TranscritorDataClix.Resposta.self, from: Data(#"""
            {"id":"1","estado":"concluida","progresso":1,"resultado":{"texto":"Bom dia.","duracao_s":3,
             "trechos":[{"inicio":0.5,"fim":1.84,"texto":"Bom dia."}]}}
            """#.utf8))
        XCTAssertEqual(try TranscritorDataClix.ler(feita, consulta: "/tarefas/1"),
                       .pronto(Transcrito(texto: "Bom dia.", trechos: [Trecho(inicio: 0.5, fim: 1.84, texto: "Bom dia.")])))
        let caiu = try d.decode(TranscritorDataClix.Resposta.self, from: Data(#"{"id":"1","estado":"falhou","erro":"decodificacao"}"#.utf8))
        XCTAssertThrowsError(try TranscritorDataClix.ler(caiu, consulta: "/tarefas/1"))
    }

    func testDicasCabemNoLimiteDoServidor() {
        XCTAssertEqual(Transcricao.dicas("  Lúcia,\n Torre A   505 "), "Lúcia, Torre A 505")
        let longa = (1...100).map { "Nome\($0)" }.joined(separator: ", ")
        let d = Transcricao.dicas(longa)
        XCTAssertLessThanOrEqual(d.count, 500)
        XCTAssertTrue(longa.hasPrefix(d + ","), "corta entre nomes, não no meio")
    }

    /// 100 s de tom, como uma gravação estéreo de 44,1 kHz.
    func audio() async throws -> URL {
        guard let ff = Shell.which("ffmpeg") else { throw XCTSkip("sem ffmpeg") }
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("pink-transcritor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let a = pasta.appendingPathComponent("teste.m4a")
        let s = await Shell.rodar(ff, ["-y", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=300:duration=100:sample_rate=44100",
                                       "-ac", "2", "-c:a", "aac", a.path])
        XCTAssertTrue(s.ok, s.err)
        return a
    }
    func trabalho(_ a: URL) -> URL { a.deletingLastPathComponent().appendingPathComponent(".trabalho/teste") }

    func testMandaInteiroComDicasEGuardaOsTrechosDoServidor() async throws {
        let a = try await audio()
        let s = TranscritorFalso(envios: [pronto(" Bom dia. Vamos lá. ", [Trecho(inicio: 0.5, fim: 1.8, texto: " Bom dia."),
                                                                         Trecho(inicio: 2, fim: 2.1, texto: " "),
                                                                         Trecho(inicio: 61, fim: 63, texto: "Vamos lá.")])])
        let t = try await Transcricao.transcrever(a, servico: s, dicas: "Lúcia, Horizonte", esperas: [], intervalo: 0)
        XCTAssertEqual(t, "Bom dia. Vamos lá.")
        XCTAssertEqual(s.enviados, 1, "uma vez só, sem fatiar")
        XCTAssertEqual(s.dicas, ["Lúcia, Horizonte"])
        if !s.canais.isEmpty { XCTAssertEqual(s.canais, ["16000,1"], "sobe mono 16 kHz") }
        let semExt = a.deletingPathExtension()
        let trechos = try JSONDecoder().decode([Trecho].self, from: Data(contentsOf: semExt.appendingPathExtension("trechos.json")))
        XCTAssertEqual(trechos, [Trecho(inicio: 0.5, fim: 1.8, texto: "Bom dia."), Trecho(inicio: 61, fim: 63, texto: "Vamos lá.")],
                       "tempos do servidor, trecho vazio fora")
        XCTAssertEqual(try String(contentsOf: semExt.appendingPathExtension("txt"), encoding: .utf8), "Bom dia. Vamos lá.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: trabalho(a).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: semExt.appendingPathExtension("progresso").path))
    }

    func testAcompanhaATarefaEMostraOProgresso() async throws {
        let a = try await audio()
        let s = TranscritorFalso(envios: [tarefa()], consultas: [tarefa("/tarefas/1", 0.2), tarefa("/tarefas/1", 0.6), pronto("pronto")])
        let progresso = a.deletingPathExtension().appendingPathExtension("progresso")
        let vistos = Vistos()
        s.aoConsultar = { _ in
            if let d = try? Data(contentsOf: progresso), let x = try? JSONDecoder().decode(Andamento.self, from: d) { vistos.add(x.fracao) }
        }
        let t = try await Transcricao.transcrever(a, servico: s, dicas: "", esperas: [], intervalo: 0)
        XCTAssertEqual(t, "pronto")
        XCTAssertEqual(s.consultados, 3)
        XCTAssertEqual(vistos.lista, [0, 0.2, 0.6], "o andamento segue o progresso do servidor")
    }

    func testPausaEDepoisContinuaAMesmaTarefa() async throws {
        let a = try await audio()
        let s = TranscritorFalso(envios: [tarefa("/tarefas/7")], consultas: [tarefa("/tarefas/7", 0.3)])
        let pausar = trabalho(a).appendingPathComponent("pausar")
        s.aoConsultar = { _ in FileManager.default.createFile(atPath: pausar.path, contents: nil) }
        do { _ = try await Transcricao.transcrever(a, servico: s, dicas: "", esperas: [], intervalo: 0); XCTFail("devia pausar") }
        catch { XCTAssertEqual(error as? Transcricao.Erro, .pausada) }

        let depois = TranscritorFalso(consultas: [pronto("continuou")])
        let t = try await Transcricao.transcrever(a, servico: depois, dicas: "", esperas: [], intervalo: 0)
        XCTAssertEqual(t, "continuou")
        XCTAssertEqual(depois.enviados, 0, "não manda o áudio de novo")
        XCTAssertEqual(depois.consultados, 1)
    }

    func testServidorEsqueceuATarefaMandaDeNovo() async throws {
        let a = try await audio()
        let s = TranscritorFalso(envios: [tarefa("/tarefas/1"), tarefa("/tarefas/2")],
                                 consultas: [.failure(.tarefaPerdida), pronto("de novo")])
        let t = try await Transcricao.transcrever(a, servico: s, dicas: "", esperas: [], intervalo: 0)
        XCTAssertEqual(t, "de novo")
        XCTAssertEqual(s.enviados, 2)
    }

    func testRedeCaiNaConsultaTentaDeNovoEDepoisRetoma() async throws {
        let a = try await audio()
        let caiu = TranscritorFalso(envios: [tarefa()], consultas: [.failure(.semConexao), .failure(.semConexao)])
        do { _ = try await Transcricao.transcrever(a, servico: caiu, dicas: "", esperas: [0], intervalo: 0); XCTFail("devia falhar") }
        catch { XCTAssertEqual(error as? Transcricao.Erro, .semConexao) }
        XCTAssertEqual(caiu.consultados, 2, "tentou de novo antes de desistir")
        let voltou = TranscritorFalso(consultas: [pronto("voltou")])
        let t = try await Transcricao.transcrever(a, servico: voltou, dicas: "", esperas: [], intervalo: 0)
        XCTAssertEqual(t, "voltou")
        XCTAssertEqual(voltou.enviados, 0)
    }

    func testProgressoParadoDesisteSemPerderOPedido() async throws {
        let a = try await audio()
        let s = TranscritorFalso(envios: [tarefa()], consultas: Array(repeating: tarefa(), count: 50))
        do { _ = try await Transcricao.transcrever(a, servico: s, dicas: "", esperas: [], intervalo: 0.1, parado: 0.05); XCTFail("devia desistir") }
        catch { XCTAssertEqual(error as? Transcricao.Erro, .parado) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: trabalho(a).appendingPathComponent("tarefa.txt").path),
                      "a próxima tentativa consulta o mesmo pedido")
    }

    func testGrafiaVaiNoPrompt() {
        XCTAssertTrue(Prompts.grafia("Lúcia, Horizonte").contains("Lúcia, Horizonte"))
        XCTAssertEqual(Prompts.grafia("  "), "")
    }

    /// Contra o transcritor de verdade. Só roda com PINK_AUDIO_REAL=<cópia de um áudio>; grava o texto do lado da cópia.
    func testTranscritorDeVerdade() async throws {
        guard let c = ProcessInfo.processInfo.environment["PINK_AUDIO_REAL"] else { throw XCTSkip("sem PINK_AUDIO_REAL") }
        let t = try await Transcricao.transcrever(URL(fileURLWithPath: c), dicas: ProcessInfo.processInfo.environment["PINK_DICAS"] ?? "")
        XCTAssertFalse(t.isEmpty)
    }
}

/// Lista que o callback do falso preenche.
final class Vistos: @unchecked Sendable {
    private let trava = NSLock()
    private var xs: [Double] = []
    func add(_ x: Double) { trava.withLock { xs.append(x) } }
    var lista: [Double] { trava.withLock { xs } }
}
