import XCTest
@testable import Pink

final class CerebroTests: XCTestCase {
    func fato(_ nota: String, _ texto: String) -> ItemRev {
        var i = ItemRev(ItemIA(tipo: "fato"))
        i.nota = nota; i.texto = texto
        return i
    }

    func pendencia(_ titulo: String, com: String, proximo: String = "", cobrar: String = "") -> ItemRev {
        var i = ItemRev(ItemIA(tipo: "pendencia"))
        i.titulo = titulo; i.com = com; i.proximo = proximo; i.cobrar = cobrar
        return i
    }

    func testFatoNumaNotaQueNaoExisteVoltaComCandidatos() async {
        let f = CerebroFalso()
        f.respostas["fato"] = Saida(codigo: 2, out: "", err: "não achei Gustavu. Candidatos Gustavo")
        let r = await Cerebro(cofre: "/x", executor: f).gravar(fato("Gustavu", "mandou o levantamento"))
        XCTAssertEqual(r, .notaNaoExiste(candidatos: "não achei Gustavu. Candidatos Gustavo"))
        XCTAssertEqual(f.chamadas, [["fato", "Gustavu", "mandou o levantamento"]])
    }

    func testCriarPessoaPassaCriar() async {
        let f = CerebroFalso()
        _ = await Cerebro(cofre: "/x", executor: f).gravar(fato("Fulana", "entrou"), criar: "pessoa")
        XCTAssertEqual(f.chamadas.first, ["fato", "Fulana", "entrou", "--criar", "pessoa"])
    }

    func testPendenciaParecidaEGravarComoNova() async {
        let f = CerebroFalso()
        f.respostas["pendencia"] = Saida(codigo: 3, out: "já existe parecida P1", err: "")
        let c = Cerebro(cofre: "/x", executor: f)
        let p = pendencia("Contrato da Torre A 302", com: "Jonas,Mariléa", proximo: "mandar o contrato", cobrar: "2026-11-25")
        let r = await c.gravar(p)
        XCTAssertEqual(r, .parecida("já existe parecida P1"))
        _ = await c.gravar(p, nova: true)
        XCTAssertEqual(f.chamadas[0], ["pendencia", "--titulo", "Contrato da Torre A 302", "--com", "Jonas,Mariléa", "--origem", "pink",
                                       "--proximo", "mandar o contrato", "--cobrar", "2026-11-25"])
        XCTAssertEqual(f.chamadas[1].last, "--nova")
    }

    func testCobreiEResolvidaFalamComOScript() async {
        let f = CerebroFalso()
        let c = Cerebro(cofre: "/x", executor: f)
        let p = Pendencia(id: "P1", status: "aberta", titulo: "t")
        let cobrado = await c.marcarCobrado(p)
        let resolvido = await c.resolver(p)
        XCTAssertEqual(cobrado, .gravado("ok"))
        XCTAssertEqual(resolvido, .gravado("ok"))
        XCTAssertEqual(f.chamadas, [["fato", "P1", "cobrado pelo Brenno"], ["status", "P1", "resolvida", "resolvida pelo Brenno no Pink"]])
    }

    func testOutroErroNaoViraNotaNaoExiste() async {
        let f = CerebroFalso()
        f.respostas["status"] = Saida(codigo: 2, out: "", err: "status inválido")
        let r = await Cerebro(cofre: "/x", executor: f).resolver(Pendencia(id: "P1", status: "aberta", titulo: "t"))
        XCTAssertEqual(r, .erro("status inválido"))
    }

    func testLeAbertas() async {
        let f = CerebroFalso()
        f.respostas["abertas"] = Saida(codigo: 0, out: """
        P1 | aberta | Atendimento da Joana | com Joana | desde 2026-11-24 | cobrar 2026-11-25 | próximo: atender 25/11 | ver o ITBI
        P2 | aguardando | Acesso ao Drive | com Rafael | desde 2026-11-24
        2 abertas
        cérebro · 2 avisos de faxina
        """, err: "")
        let a = await Cerebro(cofre: "/x", executor: f).abertas()
        XCTAssertEqual(a.total, 2)
        XCTAssertEqual(a.lista.map(\.id), ["P1", "P2"])
        XCTAssertEqual(a.lista[0].cobrar, "2026-11-25")
        XCTAssertEqual(a.lista[0].proximo, "atender 25/11 | ver o ITBI")
        XCTAssertEqual(a.lista[1].status, "aguardando")
    }

    func testLeDrive() async {
        let f = CerebroFalso()
        f.respostas["drive"] = Saida(codigo: 0, out: """
        Contrato.pdf [pdf, 2024-01-11] DP/CONTRATOS
          https://drive.google.com/file/d/1/view
          Cópia do contrato social
        Planilha [planilha, 2025-01-01] Financeiro
          https://drive.google.com/file/d/2/view
        """, err: "")
        let d = await Cerebro(cofre: "/x", executor: f).drive("contrato")
        XCTAssertNil(d.erro)
        XCTAssertEqual(d.lista.map(\.nome), ["Contrato.pdf", "Planilha"])
        XCTAssertEqual(d.lista[0].link, "https://drive.google.com/file/d/1/view")
        XCTAssertEqual(d.lista[0].resumo, "Cópia do contrato social")
    }

    func testAtaNoFormatoENuncaSobrescreve() throws {
        let cofre = cofreTemporario()
        let c = Cerebro(cofre: cofre, executor: CerebroFalso())
        let ata = AtaRascunho(titulo: "Financeiro", participantes: "Otávio, Brenno", resumo: "Fechamos a pauta.",
                              decisoes: "- pagar fornecedor\nrever contrato", anotacoes: "nota minha", audio: "2026-11-25-10-00-reuniao.m4a")
        let u1 = try c.gravarAta(ata, data: "2026-11-25")
        let u2 = try c.gravarAta(ata, data: "2026-11-25")
        XCTAssertEqual(u1.lastPathComponent, "2026-11-25 Financeiro.md")
        XCTAssertEqual(u2.lastPathComponent, "2026-11-25 Financeiro 2.md")
        let md = try String(contentsOf: u1, encoding: .utf8)
        XCTAssertTrue(md.hasPrefix("---\ntipo: reuniao\naliases: []\ndata: 2026-11-25\n---\n# 2026-11-25 Financeiro\n"))
        XCTAssertTrue(md.contains("Participantes [[Otávio]], [[Brenno]]"))
        XCTAssertTrue(md.contains("## Decisões\n- pagar fornecedor\n- rever contrato"))
        XCTAssertTrue(md.contains("_fora-do-cofre/audios/2026-11-25-10-00-reuniao.m4a"))
    }
}
