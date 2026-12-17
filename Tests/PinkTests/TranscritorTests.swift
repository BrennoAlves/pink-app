import XCTest
@testable import Pink

/// Transcritor de mentira: responde em ordem e conta as chamadas.
final class TranscritorFalso: ServicoTranscricao, @unchecked Sendable {
    private let trava = NSLock()
    private var fila: [Result<String, Transcricao.Erro>]
    private(set) var chamadas = 0
    var aoChamar: (Int) -> Void = { _ in }
    init(_ r: [Result<String, Transcricao.Erro>]) { fila = r }
    func transcrever(_ arquivo: URL) async throws -> String {
        let (n, r) = trava.withLock { () -> (Int, Result<String, Transcricao.Erro>) in
            chamadas += 1
            return (chamadas, fila.isEmpty ? .success("extra") : fila.removeFirst())
        }
        aoChamar(n)
        return try r.get()
    }
}

final class TranscritorTests: XCTestCase {
    func testCortaNoSilencioMaisLongoDaJanela() {
        let c = Transcricao.cortes(total: 130, silencios: [10...12, 40...40.5, 50...52, 95...96])
        XCTAssertEqual(c, [[0, 51], [51, 95.5], [95.5, 130]])
        XCTAssertEqual(Transcricao.cortes(total: 130, silencios: []), [[0, 60], [60, 120], [120, 130]], "sem silêncio corta no minuto")
        XCTAssertEqual(Transcricao.cortes(total: 20, silencios: [5...6]), [[0, 20]])
    }

    func testLeOsSilenciosDoFFmpeg() {
        let log = "[silencedetect @ 0x1] silence_start: 1.5\n[silencedetect @ 0x1] silence_end: 2.25 | silence_duration: 0.75\nsize=N/A\n[silencedetect @ 0x1] silence_start: 9"
        XCTAssertEqual(Transcricao.lerSilencios(log), [1.5...2.25])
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
        XCTAssertEqual(TranscritorDataClix.erro(503, "fila cheia"), .ocupado)
        XCTAssertEqual(TranscritorDataClix.erro(502, nil), .semConexao)
        XCTAssertFalse(TranscritorDataClix.erro(415, "formato").passageiro)
    }

    /// 100 s: som até 45, silêncio até 47, som até 100.
    func audio() async throws -> URL {
        guard let ff = Shell.which("ffmpeg") else { throw XCTSkip("sem ffmpeg") }
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("pink-transcritor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let a = pasta.appendingPathComponent("teste.m4a")
        let s = await Shell.rodar(ff, ["-y", "-loglevel", "error", "-f", "lavfi", "-i", "sine=frequency=300:duration=100:sample_rate=16000",
                                       "-af", "volume=0:enable='between(t,45,47)'", "-c:a", "aac", a.path])
        XCTAssertTrue(s.ok, s.err)
        return a
    }

    func testMandaPedacosJuntaELimpa() async throws {
        let a = try await audio()
        let t = try await Transcricao.transcrever(a, servico: TranscritorFalso([.success(" primeiro "), .success("segundo")]), esperas: [])
        XCTAssertEqual(t, "primeiro segundo")
        let semExt = a.deletingPathExtension()
        let trechos = try JSONDecoder().decode([Trecho].self, from: Data(contentsOf: semExt.appendingPathExtension("trechos.json")))
        XCTAssertEqual(trechos.count, 2)
        XCTAssertEqual(trechos[1].inicio, 46, accuracy: 0.6, "corta no meio do silêncio")
        XCTAssertEqual(try String(contentsOf: semExt.appendingPathExtension("txt"), encoding: .utf8), "primeiro segundo")
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.deletingLastPathComponent().appendingPathComponent(".trabalho/teste").path))
    }

    func testRedeCaiuContinuaDoPedacoQueFaltava() async throws {
        let a = try await audio()
        let caiu = TranscritorFalso([.success("um"), .failure(.semConexao), .failure(.semConexao)])
        do { _ = try await Transcricao.transcrever(a, servico: caiu, esperas: [0]); XCTFail("devia falhar") }
        catch { XCTAssertEqual(error as? Transcricao.Erro, .semConexao) }
        XCTAssertEqual(caiu.chamadas, 3, "tentou de novo antes de desistir")
        let voltou = TranscritorFalso([.success("dois")])
        let t = try await Transcricao.transcrever(a, servico: voltou, esperas: [])
        XCTAssertEqual(t, "um dois")
        XCTAssertEqual(voltou.chamadas, 1, "o pedaço pronto não vai de novo")
    }

    func testPausarParaNoFimDoPedaco() async throws {
        let a = try await audio()
        let s = TranscritorFalso([.success("um")])
        let pausar = a.deletingLastPathComponent().appendingPathComponent(".trabalho/teste/pausar")
        s.aoChamar = { _ in FileManager.default.createFile(atPath: pausar.path, contents: nil) }
        do { _ = try await Transcricao.transcrever(a, servico: s, esperas: []); XCTFail("devia pausar") }
        catch { XCTAssertEqual(error as? Transcricao.Erro, .pausada) }
        XCTAssertEqual(s.chamadas, 1)
    }

    func testPedacoMudoNemVaiProServidor() async throws {
        guard let ff = Shell.which("ffmpeg") else { throw XCTSkip("sem ffmpeg") }
        let a = FileManager.default.temporaryDirectory.appendingPathComponent("mudo-\(UUID().uuidString).m4a")
        _ = await Shell.rodar(ff, ["-y", "-loglevel", "error", "-f", "lavfi", "-i", "anullsrc=r=16000:cl=mono", "-t", "5", "-c:a", "aac", a.path])
        let s = TranscritorFalso([])
        let t = try await Transcricao.transcrever(a, servico: s, esperas: [])
        XCTAssertEqual(t, "")
        XCTAssertEqual(s.chamadas, 0)
    }

    func testGrafiaVaiNoPrompt() {
        XCTAssertTrue(Prompts.grafia("Lúcia, Horizonte").contains("Lúcia, Horizonte"))
        XCTAssertEqual(Prompts.grafia("  "), "")
    }

    /// Contra o transcritor de verdade. Só roda com PINK_AUDIO_REAL=<cópia de um áudio>; grava o texto do lado da cópia.
    func testTranscritorDeVerdade() async throws {
        guard let c = ProcessInfo.processInfo.environment["PINK_AUDIO_REAL"] else { throw XCTSkip("sem PINK_AUDIO_REAL") }
        let t = try await Transcricao.transcrever(URL(fileURLWithPath: c))
        XCTAssertFalse(t.isEmpty)
    }
}
