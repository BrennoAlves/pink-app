import XCTest
@testable import Pink

@MainActor
final class RevisaoTests: XCTestCase {
    func testGravaSoOsSelecionadosEMarcaPorId() async {
        let f = CerebroFalso()
        f.respostas["fato"] = Saida(codigo: 2, out: "", err: "candidatos X")
        let r = Revisao(itens: [ItemIA(tipo: "fato", nota: "Gustavu", texto: "a"),
                                ItemIA(tipo: "pendencia", titulo: "b", com: nil),
                                ItemIA(tipo: "pendencia", titulo: "c")])
        r.itens[2].selecionado = false
        XCTAssertEqual(r.paraGravar, 2)
        let falhas = await r.gravarSelecionados(em: Cerebro(cofre: "/x", executor: f))
        XCTAssertEqual(falhas, 1)
        XCTAssertEqual(f.chamadas.map(\.first), ["fato", "pendencia"])
        XCTAssertEqual(r.itens[0].situacao, .feito(.notaNaoExiste(candidatos: "candidatos X")))
        XCTAssertTrue(r.itens[1].gravado)
        XCTAssertEqual(r.itens[2].situacao, .rascunho)
        XCTAssertEqual(r.paraGravar, 1, "o fato que falhou continua pendente")
    }

    func testAtaGravaUmaVezSo() async throws {
        let cofre = cofreTemporario()
        let c = Cerebro(cofre: cofre, executor: CerebroFalso())
        let r = Revisao(itens: [], ata: AtaRascunho(titulo: "Teste", resumo: "r"))
        XCTAssertEqual(r.paraGravar, 1)
        await r.gravarSelecionados(em: c)
        await r.gravarSelecionados(em: c)
        let arquivos = try FileManager.default.contentsOfDirectory(atPath: cofre + "/Reuniões")
        XCTAssertEqual(arquivos.count, 1)
        XCTAssertEqual(r.paraGravar, 0)
    }
}

@MainActor
final class EstadoTests: XCTestCase {
    func testDesfechoVoltaAParadoSoSeNinguemEntrouDepois() async throws {
        let e = Estado()
        e.duracaoDesfecho = 0.05
        e.entrar(.sucesso, resultado: "feito")
        e.entrar(.pensando)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(e.fase, .pensando, "o timer do sucesso antigo não derruba a operação nova")
        e.entrar(.sucesso)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(e.fase, .parado)
    }
}

final class LeitorStreamTests: XCTestCase {
    func testTextoFerramentaEResultado() {
        var l = LeitorStream()
        var eventos: [EventoStream] = []
        let bruto = (Stream.resposta("Oi, Brenno", pedacos: 2) + ["lixo que não é json"]).joined(separator: "\n") + "\n"
        // chega em pedaços quebrados no meio da linha, como do pipe
        let dados = Data(bruto.utf8)
        var i = 0
        while i < dados.count { eventos += l.alimentar(dados.subdata(in: i..<min(i + 17, dados.count))); i += 17 }
        XCTAssertEqual(eventos.first, .ferramenta("buscar"))
        XCTAssertEqual(eventos.last, .texto("Oi, Brenno"))
        XCTAssertEqual(try l.desfecho(codigo: 0, stderr: "").get(), "Oi, Brenno")
    }

    func testSemResultadoUsaStderr() {
        let l = LeitorStream()
        XCTAssertEqual(l.desfecho(codigo: 1, stderr: "não logado\n"), .failure(.falhou("não logado")))
    }

    func testPrimeiroObjetoJSONComTextoEmVolta() {
        XCTAssertEqual(primeiroObjetoJSON(#"Aqui vai {"a":"}{","b":{"c":1}} fim"#), #"{"a":"}{","b":{"c":1}}"#)
    }
}
