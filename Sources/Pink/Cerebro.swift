import AppKit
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
}

struct DriveItem: Identifiable, Hashable {
    let id = UUID()
    var nome: String
    var detalhe: String = ""
    var link: String = ""
    var resumo: String = ""
}

/// Tudo que fala com o script do cérebro. Escrita só acontece pelas funções marcadas como GRAVA,
/// chamadas a partir de um botão que o Brenno apertou.
enum Cerebro {
    static var script: String { Prefs.shared.cofre + "/_sistema/cerebro.py" }

    static func rodar(_ args: [String]) async -> Saida {
        await Shell.rodar(Prefs.shared.python, [script] + args, cwd: Prefs.shared.cofre)
    }

    // MARK: leitura

    static func abertas(hoje: Bool = false) async -> (lista: [Pendencia], total: Int, erro: String?) {
        let s = await rodar(hoje ? ["abertas", "--hoje"] : ["abertas"])
        guard s.ok else { return ([], 0, s.tudo.isEmpty ? "cerebro.py saiu com \(s.codigo)" : s.tudo) }
        var lista: [Pendencia] = []
        var total = 0
        for linha in s.out.split(separator: "\n").map(String.init) {
            let l = linha.trimmingCharacters(in: .whitespaces)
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
                else if c.hasPrefix("cobrar ") { p.cobrar = String(c.dropFirst(7)) }
                else if c.hasPrefix("próximo:") {
                    p.proximo = partes[i...].joined(separator: " | ").dropFirst(8).trimmingCharacters(in: .whitespaces)
                    break
                }
                i += 1
            }
            lista.append(p)
        }
        return (lista, max(total, lista.count), nil)
    }

    static func drive(_ termo: String) async -> (lista: [DriveItem], erro: String?) {
        let s = await rodar(["drive", termo])
        guard s.ok else { return ([], s.tudo) }
        var lista: [DriveItem] = []
        for linha in s.out.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            if linha.hasPrefix("  ") {
                let t = linha.trimmingCharacters(in: .whitespaces)
                guard !lista.isEmpty else { continue }
                if t.hasPrefix("http") { lista[lista.count - 1].link = t }
                else { lista[lista.count - 1].resumo += (lista[lista.count - 1].resumo.isEmpty ? "" : " ") + t }
            } else {
                // "Nome.pdf [pdf, 2024-01-11] Pasta/Sub"
                if let r = linha.range(of: " [") {
                    let nome = String(linha[..<r.lowerBound])
                    let resto = String(linha[r.lowerBound...]).trimmingCharacters(in: .whitespaces)
                    lista.append(DriveItem(nome: nome, detalhe: resto))
                } else {
                    lista.append(DriveItem(nome: linha))
                }
            }
        }
        return (lista, nil)
    }

    static func quem(_ nome: String) async -> String { (await rodar(["quem", nome])).tudo }

    // MARK: GRAVA (só por botão)

    static func gravarFato(nota: String, texto: String, criar: String? = nil) async -> Saida {
        var a = ["fato", nota, texto]
        if let criar { a += ["--criar", criar] }
        return await rodar(a)
    }

    static func gravarPendencia(titulo: String, com: String, proximo: String, cobrar: String, nova: Bool) async -> Saida {
        var a = ["pendencia", "--titulo", titulo, "--com", com, "--origem", "pink"]
        if !proximo.isEmpty { a += ["--proximo", proximo] }
        if !cobrar.isEmpty { a += ["--cobrar", cobrar] }
        if nova { a.append("--nova") }
        return await rodar(a)
    }

    static func mudarStatus(id: String, status: String, motivo: String) async -> Saida {
        await rodar(["status", id, status, motivo])
    }

    static func gravarAta(titulo: String, data: String, resumo: String, participantes: [String], decisoes: [String], anotacoes: String, audio: String) throws -> URL {
        let limpo = titulo.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "").trimmingCharacters(in: .whitespaces)
        let pasta = URL(fileURLWithPath: Prefs.shared.cofre).appendingPathComponent("Reuniões")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        var nome = "\(data) \(limpo.isEmpty ? "Reunião" : limpo)"
        var url = pasta.appendingPathComponent(nome + ".md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            nome = "\(data) \(limpo) \(n)"; url = pasta.appendingPathComponent(nome + ".md"); n += 1
        }
        let parts = participantes.map { "[[\($0)]]" }.joined(separator: ", ")
        let dec = decisoes.isEmpty ? "- nenhuma registrada" : decisoes.map { "- \($0)" }.joined(separator: "\n")
        let md = """
        ---
        tipo: reuniao
        aliases: []
        data: \(data)
        ---
        # \(nome)

        ## Resumo
        \(resumo)
        Participantes \(parts)

        ## Decisões
        \(dec)

        ## Minhas anotações
        \(anotacoes.trimmingCharacters(in: .whitespacesAndNewlines))

        ## Histórico
        - \(Hoje.iso) · reunião gravada pelo Pink, áudio e transcrição em _fora-do-cofre/audios/\(audio)

        """
        try md.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: abrir notas

    private static var indice: [String: String] = [:]

    private static func indexar() {
        var novo: [String: String] = [:]
        let raiz = URL(fileURLWithPath: Prefs.shared.cofre)
        let fm = FileManager.default
        if let en = fm.enumerator(at: raiz, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let u as URL in en {
                if u.lastPathComponent == "_sistema" { en.skipDescendants(); continue }
                guard u.pathExtension == "md" else { continue }
                novo[u.deletingPathExtension().lastPathComponent.lowercased()] = u.path
            }
        }
        indice = novo
    }

    static func caminho(daNota nome: String) async -> String? {
        let chave = nome.components(separatedBy: "|").first!.trimmingCharacters(in: .whitespaces).lowercased()
        if indice.isEmpty { indexar() }
        if let p = indice[chave] { return p }
        indexar()
        if let p = indice[chave] { return p }
        // apelido: o script resolve
        let q = await quem(nome)
        if let linha = q.split(separator: "\n").first(where: { $0.hasPrefix("é ") }) {
            let rel = linha.dropFirst(2).trimmingCharacters(in: .whitespaces)
            return Prefs.shared.cofre + "/" + rel
        }
        return nil
    }

    static func abrirNota(_ nome: String) {
        Task {
            if let p = await caminho(daNota: nome) {
                await MainActor.run { _ = NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
            } else {
                await MainActor.run { Estado.shared.falar("Não achei a nota \(nome).") }
            }
        }
    }
}

/// Acha os [[links]] de um texto.
func notasCitadas(_ texto: String) -> [String] {
    var achadas: [String] = []
    var resto = Substring(texto)
    while let a = resto.range(of: "[["), let b = resto[a.upperBound...].range(of: "]]") {
        let nome = String(resto[a.upperBound..<b.lowerBound]).components(separatedBy: "|").first!.trimmingCharacters(in: .whitespaces)
        if !nome.isEmpty, !achadas.contains(nome) { achadas.append(nome) }
        resto = resto[b.upperBound...]
    }
    return achadas
}
