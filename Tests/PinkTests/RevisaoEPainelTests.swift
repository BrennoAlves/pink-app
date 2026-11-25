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
final class PainelModeloTests: XCTestCase {
    var ia: ReplayIA!
    var falso: CerebroFalso!
    var cofre: String!
    var m: PainelModelo!

    override func setUp() async throws {
        ia = ReplayIA()
        falso = CerebroFalso()
        cofre = cofreTemporario()
        let (f, c) = (falso!, cofre!)
        m = PainelModelo(ia: ia, cerebro: { Cerebro(cofre: c, executor: f) }, estado: Estado())
    }

    func esperar() async { await m.tarefa?.value }

    func itensJSON(_ titulos: [String]) -> [String] {
        let itens = titulos.map { #"{"tipo":"pendencia","titulo":"\#($0)","com":"Jonas"}"# }.joined(separator: ",")
        return [Stream.resultado(#"{"itens":[\#(itens)]}"#)]
    }

    func testRevisaoDeUmModoNaoApareceEmOutro() async {
        ia.roteiros = [("trecho de conversa", itensJSON(["do colar"])), ("anotação do Brenno", itensJSON(["do anotar"]))]
        m.escolher(.colar)
        m.colado = "[24/11] Jonas: fechou a 302"
        m.enviar()
        await esperar()
        XCTAssertEqual(m.revisao(.colar)?.itens.map(\.titulo), ["do colar"])
        XCTAssertNil(m.revisao(.anotar))
        XCTAssertEqual(m.estado.status, "Pronto pra revisar. Nada gravado ainda.", "separar itens não diz que guardou")

        m.escolher(.anotar)
        m.texto = "lembrar do contrato"
        m.enviar()
        await esperar()
        XCTAssertEqual(m.revisao(.anotar)?.itens.map(\.titulo), ["do anotar"])
        XCTAssertEqual(m.revisao(.colar)?.itens.map(\.titulo), ["do colar"], "a do colar continua lá, intacta")
    }

    func testGravarNoAnotarNaoGravaAAtaDaReuniao() async throws {
        ia.roteiros = [("anotação do Brenno", itensJSON(["do anotar"]))]
        // uma ata pendente na revisão da reunião não pode ir junto com o Anotar
        m.receber(Revisao(itens: [], ata: AtaRascunho(titulo: "Reunião X")), para: .reuniao)
        m.escolher(.anotar)
        m.texto = "lembrar do contrato"
        m.enviar()
        await esperar()
        let r = try XCTUnwrap(m.revisao(.anotar))
        m.gravarSelecionados(r)
        await esperar()
        XCTAssertEqual(falso.chamadas.map(\.first), ["pendencia"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cofre + "/Reuniões"), "nenhuma ata gravada")
        XCTAssertEqual(m.revisao(.reuniao)?.paraGravar, 1, "a ata segue esperando na tela da reunião")
        XCTAssertEqual(m.estado.fase, .sucesso)
    }

    func testPerguntarLeACitacaoPelaResposta() async {
        ia.roteiros = [("Quem é", Stream.resposta("[[Marina Duarte]] é do marketing.\nFONTES [[Reuniões fixas]]"))]
        m.perguntar("Quem é a Marina?")
        await esperar()
        XCTAssertEqual(m.resposta.texto, "[[Marina Duarte]] é do marketing.")
        XCTAssertEqual(m.resposta.notas, ["Marina Duarte", "Reuniões fixas"])
        XCTAssertFalse(m.rodando)
        XCTAssertEqual(m.estado.fase, .sucesso)
        XCTAssertEqual(m.estado.resultadoCurto, "[[Marina Duarte]] é do marketing.")
    }

    func testCancelarAPerguntaAnteriorNaoDesligaANova() async throws {
        ia.atrasoPorLinha = .milliseconds(30)
        ia.roteiros = [("primeira", Stream.resposta("resposta um", pedacos: 4)),
                       ("segunda", Stream.resposta("resposta dois", pedacos: 4))]
        m.perguntar("primeira")
        try await Task.sleep(for: .milliseconds(45))
        m.perguntar("segunda")
        try await Task.sleep(for: .milliseconds(20))
        // a primeira já foi cancelada; a segunda segue rodando
        XCTAssertTrue(m.rodando)
        XCTAssertTrue(m.estado.fase.ativo)
        await esperar()
        XCTAssertEqual(m.resposta.texto, "resposta dois")
        XCTAssertFalse(m.rodando)
    }

    func testErroDaIAViraErroNaTela() async {
        ia.roteiros = [("Quem", [Stream.erro("sem créditos")])]
        m.perguntar("Quem é?")
        await esperar()
        XCTAssertEqual(m.erro, "sem créditos")
        XCTAssertEqual(m.estado.fase, .erro)
    }

    func testTrocarDeModoLimpaTextoJaEnviado() async {
        ia.roteiros = [("Quem", Stream.resposta("ok"))]
        m.escolher(.perguntar)
        m.texto = "Quem é?"
        m.enviar()
        await esperar()
        m.escolher(.drive)
        XCTAssertEqual(m.texto, "")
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
