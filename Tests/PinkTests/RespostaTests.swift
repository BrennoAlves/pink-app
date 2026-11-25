import XCTest
@testable import Pink

final class RespostaTests: XCTestCase {
    func testExemploDoBrennoTiraFontesSoltas() {
        let bruto = "Marina Duarte é do marketing. Ela participa do Alinhamento Comercial de Marketing toda sexta às 11h, com Rafael Lima e Caio [[Marina Duarte]] [[Reuniões fixas]]. Ela está na equipe de marketing com Lúcia, Danilo, Rafaela e a Isabella terceirizada [[Otávio]]. Ela também está no grupo do stand Ouro Preto do Edifício Aurora, pro evento Black November [[Grupos de WhatsApp]]."
        let r = Resposta.ler(bruto)
        XCTAssertFalse(r.texto.contains("[["))
        XCTAssertTrue(r.texto.contains("com Rafael Lima e Caio."))
        XCTAssertTrue(r.texto.contains("Isabella terceirizada."))
        XCTAssertEqual(Set(r.notas), ["Marina Duarte", "Reuniões fixas", "Otávio", "Grupos de WhatsApp"])
    }

    func testLinkQueFazParteDaFraseFica() {
        let r = Resposta.ler("[[Marina Duarte]] é do marketing e alinha com o [[Caio]].\nFalei com [[Otávio]].")
        XCTAssertEqual(r.texto, "[[Marina Duarte]] é do marketing e alinha com o [[Caio]].\nFalei com [[Otávio]].")
        XCTAssertEqual(r.notas, ["Marina Duarte", "Caio", "Otávio"])
    }

    func testLinhaFontesViraBotaoENaoAparece() {
        let r = Resposta.ler("O contrato vence em 2026-12-07.\nFONTES [[Marina Duarte]] [[Atlas]]")
        XCTAssertEqual(r.texto, "O contrato vence em 2026-12-07.")
        XCTAssertEqual(r.notas, ["Marina Duarte", "Atlas"])
    }

    func testNotasSemRepetirComApelido() {
        let r = Resposta.ler("[[Gustavo|o Gustavo]] mandou.\nFONTES [[gustavo]] [[Norte]]")
        XCTAssertEqual(r.notas, ["Gustavo", "Norte"])
    }

    func testLinhasDaFichaJuntamNotas() {
        let r = Resposta.ler(linhas: ["Fecha o horário com [[Giovane]]", "Pauta do financeiro [[Reunião Financeiro]] [[Otávio]]"])
        XCTAssertEqual(r.linhas[1], "Pauta do financeiro")
        XCTAssertEqual(r.notas, ["Giovane", "Reunião Financeiro", "Otávio"])
    }

    func testPromptsUsamAsInstrucoesDaResposta() {
        XCTAssertTrue(Prompts.perguntar("x").contains(Resposta.pedidoFontes))
        XCTAssertTrue(ClaudeCLI.regras.contains(Resposta.regraLinks))
    }
}
