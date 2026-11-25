import XCTest
@testable import Pink

final class ArmazemTests: XCTestCase {

    func testSugestoesLeLinhasAbertasEIgnoraResolvidas() {
        let md = """
        # Pendências sugeridas pelo WhatsApp

        ## 2026-11-25
        - [ ] **Wifi da rede Orla no térreo** · com Ismael NTInf Teodoro, Edson Mineiro · Brenno testar o AP · cobrar 2026-11-26 · (Brenno)
        - [x] **Já virou pendência** · com Fulano · algo · (teste)
        - [-] **Descartada** · com Ciclano · nada · (teste)
        22. **E-mail da Isabel pra emitir boletos (Roma 711)** · com Isabel, Jonas · Isabel passar um e-mail
        """
        let s = Sugestao.ler(md, arquivo: "/tmp/x.md")
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].titulo, "Wifi da rede Orla no térreo")
        XCTAssertEqual(s[0].com, "Ismael NTInf Teodoro, Edson Mineiro")
        XCTAssertEqual(s[0].proximo, "Brenno testar o AP")
        XCTAssertEqual(s[0].cobrar, "2026-11-26")
        XCTAssertEqual(s[0].origem, "Brenno")
        XCTAssertEqual(s[1].titulo, "E-mail da Isabel pra emitir boletos (Roma 711)")
    }

    func testMarcarSugestaoTrocaACaixinha() {
        let md = "a\n- [ ] **X** · com Y · z\nb"
        let s = Sugestao.ler(md, arquivo: "f")[0]
        XCTAssertEqual(Sugestao.marcar(s, aprovada: true, em: md), "a\n- [x] **X** · com Y · z\nb")
        XCTAssertEqual(Sugestao.marcar(s, aprovada: false, em: md), "a\n- [-] **X** · com Y · z\nb")
        XCTAssertTrue(Sugestao.ler(Sugestao.marcar(s, aprovada: true, em: md), arquivo: "f").isEmpty)
    }

    func testDesfazerFatoTiraSoALinhaDoFato() {
        let nota = "# Paulo\n\n## Histórico\n- 2026-11-24 · antigo\n- 2026-11-25 · cobrado pelo Brenno\n\n## Drive\n"
        let novo = Historico.tirarFato("cobrado pelo Brenno", deNota: nota)
        XCTAssertEqual(novo, "# Paulo\n\n## Histórico\n- 2026-11-24 · antigo\n\n## Drive\n")
        XCTAssertNil(Historico.tirarFato("não existe", deNota: nota))
    }

    @MainActor
    func testRevisaoVaiEVoltaDoDisco() {
        var ata = AtaRascunho(titulo: "Atendimento Joana", participantes: "Joana, Tânia Rocha", resumo: "ITBI", decisoes: "a\nb", audio: "x.m4a")
        ata.gravada = nil
        let r = Revisao(itens: [ItemIA(tipo: "fato", nota: "Joana", texto: "pagou"),
                                ItemIA(tipo: "pendencia", titulo: "ITBI", com: nil, proximo: "ver acordo", cobrar: "2026-11-30")],
                        ata: ata, origem: "transcrição")
        r.itens[1].com = "Tânia Rocha"
        r.itens[0].selecionado = false
        r.gravacao = "2026-11-25-11-01-reuniao"
        let s = r.salva(modo: .reuniao)
        let dados = try! JSONEncoder.pink.encode(s)
        let lido = try! JSONDecoder.pink.decode(RevisaoSalva.self, from: dados)
        let volta = Revisao.de(lido)
        XCTAssertEqual(volta.id, r.id)
        XCTAssertEqual(volta.ata, ata)
        XCTAssertEqual(volta.itens.count, 2)
        XCTAssertFalse(volta.itens[0].selecionado)
        XCTAssertEqual(volta.itens[1].tipo, .pendencia)
        XCTAssertEqual(volta.itens[1].com, "Tânia Rocha")
        XCTAssertEqual(volta.itens[1].cobrar, "2026-11-30")
        XCTAssertEqual(volta.gravacao, "2026-11-25-11-01-reuniao")
        XCTAssertEqual(lido.pendentes, 2) // 1 item selecionado + a ata
    }

    @MainActor
    func testRevisaoAvisaQuandoMuda() {
        let r = Revisao(itens: [ItemIA(tipo: "fato", nota: "A", texto: "b")])
        var vezes = 0
        r.aoMudar = { vezes += 1 }
        r.itens[0].texto = "c"
        r.ata = AtaRascunho(titulo: "t")
        XCTAssertEqual(vezes, 2)
    }

    func testDataDoNomeDaGravacao() {
        let d = Gravacao.dataDoNome("2026-11-25-11-01-reuniao")!
        XCTAssertEqual(Hoje.formatar(d, "dd/MM/yyyy HH:mm"), "25/11/2026 11:01")
        XCTAssertNotNil(Gravacao.dataDoNome("2026-11-25-11-01-07-voz"))
        XCTAssertNil(Gravacao.dataDoNome("qualquer"))
    }

    func testGravacoesSemJsonEntramPeloNomeEPedacosNao() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("pink-grav-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        for n in ["2026-11-25-11-01-reuniao.m4a", "2026-11-25-11-01-reuniao.txt", "2026-11-24-23-51-voz.m4a", "2026-11-25-12-00-reuniao-parte01.m4a"] {
            FileManager.default.createFile(atPath: pasta.appendingPathComponent(n).path, contents: Data("x".utf8))
        }
        var g = Gravacao(base: "2026-11-24-23-51-voz", tipo: "voz", titulo: "Ideia do site", criada: Gravacao.dataDoNome("2026-11-24-23-51-voz")!, situacao: .esperando)
        g.marcas = [Marca(t: 12, texto: "valor")]
        Armazem.escrever(g, pasta.appendingPathComponent("2026-11-24-23-51-voz.json"))
        let l = Gravacao.todas(pasta: pasta)
        XCTAssertEqual(l.map(\.base), ["2026-11-25-11-01-reuniao", "2026-11-24-23-51-voz"])
        XCTAssertEqual(l[0].tipo, "reuniao")
        XCTAssertEqual(l[1].titulo, "Ideia do site")
        XCTAssertEqual(l[1].situacao, .esperando)
        XCTAssertEqual(l[1].marcas, [Marca(t: 12, texto: "valor")])
    }

    func testSecoesComigoDaNotaDePessoa() {
        let nota = """
        # Paulo

        ## Resumo
        diretor

        ## Comigo
        _lido das mensagens em 2026-11-25_

        ### Quem é pra mim
        Paizão do financeiro.

        ### Só entre nós
        Saída.

        ## Histórico
        - 2026-11-25 · x
        """
        let s = PessoaVista.secoesComigo(nota)
        XCTAssertEqual(s.map(\.titulo), ["Quem é pra mim", "Só entre nós"])
        XCTAssertEqual(s[0].texto, "Paizão do financeiro.")
        XCTAssertEqual(s[1].texto, "Saída.")
    }

    func testSemLinks() {
        XCTAssertEqual(semLinks("Falei com [[Lúcia Prado|Lúcia]] e [[Otávio]]."), "Falei com Lúcia e Otávio.")
    }

    func testPromptDaAtaLevaModeloEMarcas() {
        let p = Prompts.ata(titulo: "Joana", transcricao: "t", anotacoes: "", marcas: [Marca(t: 125, texto: "valor")], modelo: "Atendimento de cliente")
        XCTAssertTrue(p.contains("Atendimento de cliente"))
        XCTAssertTrue(p.contains("2:05 valor"))
        XCTAssertTrue(p.contains("parcelas"))
    }
}

final class JanelaTests: XCTestCase {
    func testSugestaoEmFrases() {
        let md = "1. **Responder o pedido de prazo da Karine** (permutas passadas, de 20/11 pra 11/12). Com Karine Dias. O pedido vence 27/11. (Acme Tarefas)"
        let s = Sugestao.ler(md, arquivo: "f")
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].titulo, "Responder o pedido de prazo da Karine")
        XCTAssertEqual(s[0].com, "Karine Dias")
        XCTAssertEqual(s[0].origem, "Acme Tarefas")
        XCTAssertTrue(s[0].proximo.contains("O pedido vence 27/11"))
    }

    func testPlacar() {
        let p = Placar("Corinthians 4 x 0 Botafogo, 18/11, Brasileirão")
        XCTAssertEqual(p?.casa, "Corinthians")
        XCTAssertEqual(p?.fora, "Botafogo")
        XCTAssertEqual(p?.golsCasa, 4)
        XCTAssertEqual(p?.golsFora, 0)
        XCTAssertEqual(p?.resto, "18/11, Brasileirão")
        XCTAssertNil(Placar("ainda não jogou"))
    }

    func testSecoesDaNota() {
        let s = secoesDaNota("# x\n\n## Resumo\num\ndois\n\n## Decisões\n- a\n")
        XCTAssertEqual(s.map(\.titulo), ["Resumo", "Decisões"])
        XCTAssertEqual(s[0].texto, "um\ndois")
    }

    func testDataPorExtensoSoPrimeiraMaiuscula() {
        let d = Gravacao.dataDoNome("2026-11-25-11-01-reuniao")!
        XCTAssertEqual(dataPorExtenso(d), "Quarta-feira, 25 de novembro")
    }
}
