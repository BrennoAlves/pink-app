import XCTest
@testable import Pink

/// IA de mentira que lembra a sessão como o claude com --resume.
@MainActor
final class IASessaoFalsa: @MainActor ConsultaComSessao {
    var sessao: String?
    var prompts: [String] = []
    var sessoesUsadas: [String?] = []
    var respostas: [Result<String, ErroIA>] = []

    func rodar(_ prompt: String, aoTexto: @escaping (String) -> Void, aoFerramenta: @escaping (String) -> Void) async throws -> String {
        prompts.append(prompt)
        sessoesUsadas.append(sessao)
        let r = respostas.isEmpty ? .success("ok") : respostas.removeFirst()
        if case .success = r, sessao == nil { sessao = "sessao-\(prompts.count)" }
        return try r.get()
    }
    func cancelar() {}
}

@MainActor
final class ConversaTests: XCTestCase {
    var pasta: URL!

    override func setUp() {
        pasta = FileManager.default.temporaryDirectory.appendingPathComponent("pink-conversa-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        _ = CerebroFalso() // desliga o Histórico de verdade
    }
    override func tearDown() { try? FileManager.default.removeItem(at: pasta) }

    func esperar(_ c: Conversa, n: Int) async {
        for _ in 0..<200 where c.mensagens.count < n || c.pensando { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testSeparaBotoesDoTexto() {
        let bruto = """
        Fechado, vamos no 2.
        FONTES [[Lúcia Prado]]
        <acoes>[{"tipo":"responder","rotulo":"Próximo"},{"tipo":"copiar","rotulo":"Resposta","texto":"Oi, tudo bem?"},
        {"tipo":"pendencia","titulo":"Conversar com a Lúcia","com":["Lúcia Prado"],"cobrar":"2026-12-02"},{"tipo":"voar","rotulo":"x"},
        {"tipo":"abrir","rotulo":"Abrir"}]</acoes>
        """
        let (texto, acoes) = Conversa.separar(bruto)
        XCTAssertFalse(texto.contains("acoes"))
        XCTAssertTrue(texto.contains("FONTES"), "a linha FONTES continua pro Resposta.ler")
        XCTAssertEqual(acoes.map(\.tipo), [.responder, .copiar, .pendencia], "tipo desconhecido e abrir sem nota ficam de fora")
        XCTAssertEqual(acoes[2].com, "Lúcia Prado")
        XCTAssertEqual(acoes[2].rotulo, "Conversar com a Lúcia")
        let semNota = Conversa.separar(#"x <acoes>[{"tipo":"fato","texto":"codinome Tatu Azul"}]</acoes>"#).acoes
        XCTAssertEqual(semNota.first?.rotulo, "codinome Tatu Azul", "fato sem nota vira botão e ele escolhe a nota no cartão")
        XCTAssertEqual(Conversa.separar("Texto chegando <acoes>[{\"tipo\":\"respon").texto, "Texto chegando")
    }

    func testLeConversaAntigaSemCitacaoNemBotoes() throws {
        let json = #"[{"id":"a","deMim":true,"texto":"oi","notas":[],"quando":"2026-11-30T21:53:00Z"}]"#
        let arq = pasta.appendingPathComponent("conversa.json")
        try json.write(to: arq, atomically: true, encoding: .utf8)
        let c = Conversa(ia: IASessaoFalsa(), arquivo: arq)
        XCTAssertEqual(c.mensagens.count, 1)
        XCTAssertEqual(c.mensagens[0].cita, [])
    }

    func testPrimeiraMandaTudoDepoisContinuaASessao() async {
        let ia = IASessaoFalsa()
        let arq = pasta.appendingPathComponent("conversa.json")
        let c = Conversa(ia: ia, arquivo: arq)
        c.enviar("parágrafo 1: ela não ficou no sábado")
        await esperar(c, n: 2)
        c.enviar("próximo")
        await esperar(c, n: 4)
        XCTAssertEqual(ia.sessoesUsadas, [nil, "sessao-1"])
        XCTAssertTrue(ia.prompts[0].contains("<acoes>"), "a primeira leva as regras dos botões")
        XCTAssertFalse(ia.prompts[1].contains("Conversa até aqui"), "na sessão não reenvia o histórico")
        // a sessão fica salva pra quando o app abrir de novo
        XCTAssertEqual(Conversa(ia: IASessaoFalsa(), arquivo: arq).sessao, "sessao-1")
    }

    func testSessaoQuebradaRecomecaComOHistoricoInteiro() async {
        let ia = IASessaoFalsa()
        ia.respostas = [.failure(.falhou("No conversation found")), .success("voltei")]
        let c = Conversa(ia: ia, arquivo: pasta.appendingPathComponent("conversa.json"))
        ia.sessao = "sumiu" // como se tivesse vindo do arquivo da sessão
        c.enviar("e o parágrafo 3?")
        await esperar(c, n: 2)
        XCTAssertEqual(ia.sessoesUsadas, ["sumiu", nil])
        guard ia.prompts.count == 2 else { return }
        XCTAssertTrue(ia.prompts[1].contains("Brenno agora: e o parágrafo 3?"))
        XCTAssertEqual(c.mensagens.last?.texto, "voltei")
        XCTAssertNil(c.erro)
    }

    func testCitacaoVaiNoPromptENaMensagem() async {
        let ia = IASessaoFalsa()
        let c = Conversa(ia: ia, arquivo: pasta.appendingPathComponent("conversa.json"))
        c.enviar("primeira")
        await esperar(c, n: 2)
        c.citar(c.mensagens[1])
        c.enviar("isso aqui tá errado")
        await esperar(c, n: 4)
        XCTAssertEqual(c.mensagens[2].cita.map(\.id), [c.mensagens[1].id])
        XCTAssertTrue(ia.prompts[1].contains("marcou estas mensagens"))
        XCTAssertTrue(c.citando.isEmpty)
    }

    func testSelecaoComShiftECopia() async {
        let c = Conversa(ia: IASessaoFalsa(), arquivo: pasta.appendingPathComponent("conversa.json"))
        c.enviar("um"); await esperar(c, n: 2)
        c.enviar("dois"); await esperar(c, n: 4)
        c.comecarSelecao(c.mensagens[0])
        c.tocar(c.mensagens[2], shift: true)
        XCTAssertEqual(c.selecionadas.count, 3)
        c.tocar(c.mensagens[1], shift: false)
        XCTAssertEqual(c.selecionadas.count, 2)
        let t = Conversa.transcricao([c.mensagens[0], c.mensagens[2]])
        XCTAssertTrue(t.hasPrefix("Brenno ("))
        XCTAssertTrue(t.contains("\n\nBrenno ("))
    }

    func testBotaoDePendenciaSoGravaNoCartao() async {
        let f = CerebroFalso()
        f.respostas["pendencia"] = Saida(codigo: 0, out: "criada P261130-conversar-com-a-li", err: "")
        let ia = IASessaoFalsa()
        ia.respostas = [.success(#"Anotado. <acoes>[{"tipo":"pendencia","titulo":"Conversar com a Lúcia","com":"Lúcia Prado","cobrar":"2026-12-02"}]</acoes>"#)]
        let c = Conversa(ia: ia, arquivo: pasta.appendingPathComponent("conversa.json"), cerebro: { Cerebro(cofre: "/x", executor: f) })
        c.enviar("marca de conversar com ela"); await esperar(c, n: 2)
        let m = c.mensagens[1]
        let a = m.acoes[0]
        c.executar(a, em: m)
        XCTAssertEqual(c.abertaAcao, a.id)
        XCTAssertTrue(f.chamadas.isEmpty, "primeiro clique só abre o cartão")
        var editada = a
        editada.titulo = "Conversar com a Lúcia sobre a DR"
        c.gravar(editada, em: m)
        for _ in 0..<200 where !(c.mensagens[1].acoes[0].gravada) { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(f.chamadas.first?.prefix(3), ["pendencia", "--titulo", "Conversar com a Lúcia sobre a DR"])
        XCTAssertTrue(c.mensagens[1].acoes[0].gravada)
        XCTAssertNil(c.abertaAcao)
    }
}
