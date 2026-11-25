import Foundation

struct Pendencia: Identifiable, Hashable {
    var id: String
    var status: String
    var titulo: String
    var com: String = ""
    var desde: String = ""
    var cobrar: String = ""
    var proximo: String = ""

    var atrasada: Bool { !cobrar.isEmpty && cobrar <= Hoje.iso }
    /// "aguardando": a bola está com outra pessoa.
    var comOutro: Bool { status == "aguardando" }
    /// Aguardando com a data de cobrar vencida: volta pro Brenno como cobrança.
    var cobrarAgora: Bool { comOutro && atrasada }
    /// Regra do cérebro: conta pro Brenno o que é dele ("aberta") e a cobrança que venceu.
    var comOBrenno: Bool { status == "aberta" || cobrarAgora }
}

/// O que está com outras pessoas, agrupado por quem está com a bola (`cerebro.py esperando`).
/// Só pra mostrar à parte: não entra em contador nenhum.
struct GrupoEsperando: Identifiable, Hashable {
    var pessoa: String
    var itens: [Pendencia]
    var id: String { pessoa }
}

struct DriveItem: Identifiable, Hashable {
    let id = UUID()
    var nome: String
    var detalhe: String = ""
    var link: String = ""
    var resumo: String = ""
}

/// O que aconteceu ao gravar algo no cérebro. Quem chama não precisa saber os códigos de saída do script.
enum ResultadoGravacao: Equatable {
    case gravado(String)
    /// fato numa nota que não existe; traz os candidatos que o script sugeriu
    case notaNaoExiste(candidatos: String)
    /// pendência parecida já existe em aberto
    case parecida(String)
    case erro(String)

    var ok: Bool { if case .gravado = self { return true }; return false }
}

/// Costura do processo: em produção roda o cerebro.py, nos testes um adaptador de mentira.
protocol ExecutorCerebro: Sendable {
    func rodar(_ args: [String]) async -> Saida
}

/// Adaptador de produção: `python3 _sistema/cerebro.py <args>` com cwd no cofre.
struct ScriptCerebro: ExecutorCerebro {
    let python: String
    let cofre: String
    func rodar(_ args: [String]) async -> Saida {
        await Shell.rodar(python, [cofre + "/_sistema/cerebro.py"] + args, cwd: cofre)
    }
}

/// O cérebro do Brenno. Lê pendências, Drive e notas, e é o único caminho de escrita no cofre:
/// fatos, pendências, status e atas. Escrita só é chamada a partir de um botão que o Brenno apertou.
struct Cerebro {
    let cofre: String
    let executor: ExecutorCerebro

    /// O cérebro de verdade, com o cofre e o python das preferências.
    static var real: Cerebro {
        let p = Prefs.shared
        return Cerebro(cofre: p.cofre, executor: ScriptCerebro(python: p.python, cofre: p.cofre))
    }

    // MARK: leitura

    struct Abertas: Equatable {
        var lista: [Pendencia] = []
        /// Quantas são com o Brenno (abertas + aguardando vencidas). Nunca o total geral.
        var total = 0
        var erro: String?
    }

    /// Lista à parte do que está com outras pessoas. Só leitura.
    func esperando() async -> (grupos: [GrupoEsperando], erro: String?) {
        let s = await executor.rodar(["esperando"])
        guard s.ok else { return ([], s.tudo.isEmpty ? "cerebro.py saiu com \(s.codigo)" : s.tudo) }
        return (Cerebro.lerEsperando(s.out), nil)
    }

    func abertas(hoje: Bool = false) async -> Abertas {
        let s = await executor.rodar(hoje ? ["abertas", "--hoje"] : ["abertas"])
        guard s.ok else { return Abertas(erro: s.tudo.isEmpty ? "cerebro.py saiu com \(s.codigo)" : s.tudo) }
        let l = Cerebro.lerAbertas(s.out)
        return Abertas(lista: l.lista, total: l.total)
    }

    func drive(_ termo: String) async -> (lista: [DriveItem], erro: String?) {
        let s = await executor.rodar(["drive", termo])
        guard s.ok else { return ([], s.tudo) }
        return (Cerebro.lerDrive(s.out), nil)
    }

    /// Caminho do arquivo .md de uma nota pelo nome, ou pelo apelido (o script resolve).
    func caminho(daNota nome: String) async -> String? {
        let chave = nome.components(separatedBy: "|").first!.trimmingCharacters(in: .whitespaces).lowercased()
        if let p = Cerebro.indice(cofre, refazer: false)[chave] { return p }
        if let p = Cerebro.indice(cofre, refazer: true)[chave] { return p }
        let q = await executor.rodar(["quem", nome]).tudo
        if let linha = q.split(separator: "\n").first(where: { $0.hasPrefix("é ") }) {
            return cofre + "/" + linha.dropFirst(2).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    // MARK: escrita (só por botão)

    /// Toda gravação que deu certo passa aqui (o Histórico do app). Os testes desligam.
    nonisolated(unsafe) static var aoGravar: (Registro) -> Void = { Historico.anotar($0) }

    func gravar(_ item: ItemRev, criar: String? = nil, nova: Bool = false, origem: String = "Pink") async -> ResultadoGravacao {
        if item.tipo == .fato {
            var a = ["fato", item.nota, item.texto]
            if let criar { a += ["--criar", criar] }
            let r = Cerebro.resultado(await executor.rodar(a), codigoNaoExiste: 2)
            if r.ok { Cerebro.aoGravar(Registro(tipo: "fato", nota: item.nota, texto: item.texto, origem: origem)) }
            return r
        }
        var a = ["pendencia", "--titulo", item.titulo, "--com", item.com, "--origem", "pink"]
        if !item.proximo.isEmpty { a += ["--proximo", item.proximo] }
        if !item.cobrar.isEmpty { a += ["--cobrar", item.cobrar] }
        if nova { a.append("--nova") }
        let r = Cerebro.resultado(await executor.rodar(a), codigoParecida: 3)
        if case .gravado(let out) = r {
            // o cerebro.py devolve o id da pendência (P261125-...); o Histórico usa pra desfazer
            let id = out.range(of: #"P\d{6}-[\w-]+"#, options: .regularExpression).map { String(out[$0]) } ?? item.titulo
            Cerebro.aoGravar(Registro(tipo: "pendencia", nota: id, texto: item.titulo, origem: origem))
        }
        return r
    }

    /// Roda um comando do cerebro.py que não tem método próprio (promover, descartar...).
    func comando(_ args: [String]) async -> Saida { await executor.rodar(args) }

    /// Fato "cobrado pelo Brenno" na nota da pendência.
    func marcarCobrado(_ p: Pendencia) async -> ResultadoGravacao {
        let r = Cerebro.resultado(await executor.rodar(["fato", p.id, "cobrado pelo Brenno"]), codigoNaoExiste: 2)
        if r.ok { Cerebro.aoGravar(Registro(tipo: "fato", nota: p.id, texto: "cobrado pelo Brenno", origem: "Pendências")) }
        return r
    }

    func resolver(_ p: Pendencia) async -> ResultadoGravacao {
        let r = Cerebro.resultado(await executor.rodar(["status", p.id, "resolvida", "resolvida pelo Brenno no Pink"]))
        if r.ok { Cerebro.aoGravar(Registro(tipo: "status", nota: p.id, texto: "resolvida: \(p.titulo)", origem: "Pendências")) }
        return r
    }

    /// Cria a nota da ata em Reuniões/AAAA-MM-DD Título.md. Nunca sobrescreve: acrescenta 2, 3...
    func gravarAta(_ ata: AtaRascunho, data: String = Hoje.iso) throws -> URL {
        let limpo = ata.titulo.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "").trimmingCharacters(in: .whitespaces)
        let base = limpo.isEmpty ? "Reunião" : limpo
        let pasta = URL(fileURLWithPath: cofre).appendingPathComponent("Reuniões")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        var nome = "\(data) \(base)"
        var url = pasta.appendingPathComponent(nome + ".md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            nome = "\(data) \(base) \(n)"; url = pasta.appendingPathComponent(nome + ".md"); n += 1
        }
        try Cerebro.markdownDaAta(ata, nome: nome, data: data).write(to: url, atomically: true, encoding: .utf8)
        Cerebro.aoGravar(Registro(tipo: "ata", nota: nome, texto: ata.resumo, origem: ata.audio.isEmpty ? "Reunião" : ata.audio))
        return url
    }

    // MARK: por dentro

    static func resultado(_ s: Saida, codigoNaoExiste: Int32? = nil, codigoParecida: Int32? = nil) -> ResultadoGravacao {
        let t = s.tudo.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.ok { return .gravado(s.out.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if s.codigo == codigoNaoExiste { return .notaNaoExiste(candidatos: t) }
        if s.codigo == codigoParecida { return .parecida(t) }
        return .erro(t.isEmpty ? "cerebro.py saiu com \(s.codigo)" : String(t.suffix(300)))
    }

    /// `id | status | título | com X | desde D | cobrar D | próximo: P`, última linha `N abertas`.
    static func lerAbertas(_ out: String) -> (lista: [Pendencia], total: Int) {
        var lista: [Pendencia] = []
        var total = 0
        for linha in out.split(separator: "\n").map(String.init) {
            let l = linha.trimmingCharacters(in: .whitespaces)
            // rodapé novo: "24 com o Brenno · 76 com outras pessoas, ..."; só o primeiro número interessa
            if l.contains(" com o Brenno"), let n = Int(l.split(separator: " ").first ?? "") { total = n; continue }
            if l.hasSuffix(" abertas") || l.hasSuffix(" aberta"), let n = Int(l.split(separator: " ").first ?? "") { total = n; continue }
            if l.hasPrefix("cérebro ·") { continue }
            let partes = l.components(separatedBy: " | ")
            guard partes.count >= 3 else { continue }
            var p = Pendencia(id: partes[0], status: partes[1], titulo: partes[2])
            var i = 3
            while i < partes.count {
                let c = partes[i]
                if c.hasPrefix("com ") { p.com = String(c.dropFirst(4)) }
                else if c.hasPrefix("desde ") { p.desde = String(c.dropFirst(6)) }
                else if c == "cobrar hoje" || c == "cobrar -" { }   // selo do script, a data já veio no campo anterior
                else if c.hasPrefix("cobrar ") { p.cobrar = String(c.dropFirst(7)) }
                else if c.hasPrefix("próximo:") {
                    p.proximo = partes[i...].joined(separator: " | ").dropFirst(8).trimmingCharacters(in: .whitespaces)
                    break
                }
                i += 1
            }
            lista.append(p)
        }
        return (lista, max(total, lista.count))
    }

    /// `## Pessoa` e embaixo `  ID | título | cobrar AAAA-MM-DD | próximo: ...`.
    static func lerEsperando(_ out: String) -> [GrupoEsperando] {
        var grupos: [GrupoEsperando] = []
        for linha in out.split(separator: "\n").map(String.init) {
            if linha.hasPrefix("## ") {
                grupos.append(GrupoEsperando(pessoa: String(linha.dropFirst(3)).trimmingCharacters(in: .whitespaces), itens: []))
                continue
            }
            guard linha.hasPrefix("  "), !grupos.isEmpty else { continue }
            let partes = linha.trimmingCharacters(in: .whitespaces).components(separatedBy: " | ")
            guard partes.count >= 2 else { continue }
            let quem = grupos[grupos.count - 1].pessoa
            var p = Pendencia(id: partes[0], status: "aguardando", titulo: partes[1], com: quem == "sem nome" ? "" : quem)
            var i = 2
            while i < partes.count {
                let c = partes[i]
                if c.hasPrefix("cobrar ") { let d = String(c.dropFirst(7)); p.cobrar = d == "-" ? "" : d }
                else if c.hasPrefix("próximo:") {
                    p.proximo = partes[i...].joined(separator: " | ").dropFirst(8).trimmingCharacters(in: .whitespaces)
                    break
                }
                i += 1
            }
            grupos[grupos.count - 1].itens.append(p)
        }
        return grupos.filter { !$0.itens.isEmpty }
    }

    /// Linha `Nome [tipo, data] Pasta`, depois `  link` e às vezes `  resumo`.
    static func lerDrive(_ out: String) -> [DriveItem] {
        var lista: [DriveItem] = []
        for linha in out.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            if linha.hasPrefix("  ") {
                let t = linha.trimmingCharacters(in: .whitespaces)
                guard !lista.isEmpty else { continue }
                if t.hasPrefix("http") { lista[lista.count - 1].link = t }
                else { lista[lista.count - 1].resumo += (lista[lista.count - 1].resumo.isEmpty ? "" : " ") + t }
            } else if let r = linha.range(of: " [") {
                lista.append(DriveItem(nome: String(linha[..<r.lowerBound]),
                                       detalhe: String(linha[r.lowerBound...]).trimmingCharacters(in: .whitespaces)))
            } else {
                lista.append(DriveItem(nome: linha))
            }
        }
        return lista
    }

    static func markdownDaAta(_ ata: AtaRascunho, nome: String, data: String) -> String {
        let parts = ata.listaParticipantes.map { "[[\($0)]]" }.joined(separator: ", ")
        let dec = ata.listaDecisoes.isEmpty ? "- nenhuma registrada" : ata.listaDecisoes.map { "- \($0)" }.joined(separator: "\n")
        return """
        ---
        tipo: reuniao
        aliases: []
        data: \(data)
        ---
        # \(nome)

        ## Resumo
        \(ata.resumo)
        Participantes \(parts)

        ## Decisões
        \(dec)

        ## Minhas anotações
        \(ata.anotacoes.trimmingCharacters(in: .whitespacesAndNewlines))

        ## Histórico
        - \(data) · reunião gravada pelo Pink, áudio e transcrição em _fora-do-cofre/audios/\(ata.audio)

        """
    }

    nonisolated(unsafe) private static var indices: [String: [String: String]] = [:]
    private static let trava = NSLock()

    private static func indice(_ cofre: String, refazer: Bool) -> [String: String] {
        trava.lock(); defer { trava.unlock() }
        if !refazer, let i = indices[cofre], !i.isEmpty { return i }
        var novo: [String: String] = [:]
        if let en = FileManager.default.enumerator(at: URL(fileURLWithPath: cofre), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let u as URL in en {
                if u.lastPathComponent == "_sistema" { en.skipDescendants(); continue }
                guard u.pathExtension == "md" else { continue }
                novo[u.deletingPathExtension().lastPathComponent.lowercased()] = u.path
            }
        }
        indices[cofre] = novo
        return novo
    }
}
