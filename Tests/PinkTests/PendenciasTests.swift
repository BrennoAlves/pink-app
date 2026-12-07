import XCTest
@testable import Pink

@MainActor
final class PendenciasTests: XCTestCase {
    func falso() -> CerebroFalso {
        let f = CerebroFalso()
        f.respostas["abertas"] = Saida(codigo: 0, out: """
        P1 | aberta | Ligar pro Otávio | com Otávio | desde 2026-11-24 | cobrar 2000-01-01 | próximo: ligar
        P2 | aguardando | ZapSign | com Fabiana | desde 2026-11-25 | cobrar 2000-01-02 | cobrar hoje | próximo: ver o login
        P3 | aberta | Planilha da Caixa | com Brenno | desde 2026-11-25 | cobrar 2999-12-01 | próximo: juntar
        P4 | aberta | Sem data | com Caio | desde 2026-11-25 | próximo: algo
        4 com o Brenno · 2 com outras pessoas, fora da lista até a data de cobrar (cerebro.py esperando)
        """, err: "")
        f.respostas["esperando"] = Saida(codigo: 0, out: """
        ## Aurélio
          P9 | Proposta travada | cobrar 2999-11-26 | próximo: Tânia falar com o Aurélio
        ## Beatriz
          P8 | Permutas de outubro | cobrar - | próximo: faltam VM6
        2 com outras pessoas
        """, err: "")
        f.respostas["status"] = Saida(codigo: 0, out: "ok", err: "")
        return f
    }

    func esperarCarregar(_ p: Pendencias) async {
        for _ in 0..<200 where p.total == nil || p.carregando { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testSeparaHojeDepoisEOutrasSemContarOsOutros() async {
        let f = falso()
        let p = Pendencias(cerebro: { Cerebro(cofre: "/x", executor: f) })
        p.carregar()
        await esperarCarregar(p)
        XCTAssertEqual(p.total, 4, "o número é só o que está com o Brenno")
        XCTAssertEqual(p.praHoje.map(\.id), ["P1", "P2"])
        XCTAssertTrue(p.praHoje[1].cobrarAgora)
        XCTAssertEqual(p.depois.map(\.id), ["P3", "P4"], "com data antes, sem data no fim")
        XCTAssertEqual(p.comOutras.map(\.pessoa), ["Aurélio", "Beatriz"])
        p.busca = "aurélio"
        XCTAssertEqual(p.filtrar(p.comOutras).map(\.pessoa), ["Aurélio"])
        XCTAssertTrue(p.filtrar(p.depois).isEmpty)
    }

    func testResolverPedeSegundoClique() async {
        let f = falso()
        let p = Pendencias(cerebro: { Cerebro(cofre: "/x", executor: f) })
        p.carregar()
        await esperarCarregar(p)
        let x = p.praHoje[0]
        p.resolver(x)
        XCTAssertEqual(p.confirmando, x.id)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(f.chamadas.contains { $0.first == "status" }, "primeiro clique não grava")
        p.resolver(x)
        for _ in 0..<200 where !p.resolvidas.contains(x.id) { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(f.chamadas.first { $0.first == "status" }?.prefix(3), ["status", "P1", "resolvida"])
    }
}
