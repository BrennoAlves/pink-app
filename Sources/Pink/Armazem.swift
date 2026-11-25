import Foundation

/// Onde o Pink guarda o que não pode se perder: gravações (com a situação de cada uma), revisões esperando
/// o Brenno, o histórico do que foi gravado no cérebro e a lixeira. Tudo em disco, nada só na memória.
/// Gravações ficam ao lado do áudio, em _fora-do-cofre/audios/<base>.json. O resto em Application Support/Pink.
enum Armazem {
    static var pasta: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Pink")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func ler<T: Decodable>(_ t: T.Type, _ url: URL) -> T? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.pink.decode(t, from: d)
    }

    static func escrever<T: Encodable>(_ v: T, _ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder.pink.encode(v) { try? d.write(to: url, options: .atomic) }
    }
}

extension JSONEncoder {
    static var pink: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var pink: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

// MARK: - Revisão em disco

/// Item da revisão como vai pro disco (o ItemRev da tela tem estado de gravação que não interessa guardar).
struct ItemSalvo: Codable, Equatable {
    var tipo: String
    var selecionado: Bool
    var nota, texto, titulo, com, proximo, cobrar: String
    var gravado: Bool

    init(_ i: ItemRev) {
        tipo = i.tipo.rawValue; selecionado = i.selecionado; nota = i.nota; texto = i.texto; titulo = i.titulo
        com = i.com; proximo = i.proximo; cobrar = i.cobrar; gravado = i.gravado
    }

    var item: ItemRev {
        var r = ItemRev(ItemIA(tipo: tipo, nota: nota, texto: texto, titulo: titulo, com: nil, proximo: proximo, cobrar: cobrar))
        r.com = com
        r.selecionado = selecionado
        if gravado { r.situacao = .feito(.gravado("")) }
        return r
    }
}

struct AtaSalva: Codable, Equatable {
    var titulo, participantes, resumo, decisoes, anotacoes, audio: String
    var gravada: String?

    init(_ a: AtaRascunho) {
        titulo = a.titulo; participantes = a.participantes; resumo = a.resumo; decisoes = a.decisoes
        anotacoes = a.anotacoes; audio = a.audio; gravada = a.gravada?.path
    }

    var ata: AtaRascunho {
        var a = AtaRascunho(titulo: titulo, participantes: participantes, resumo: resumo, decisoes: decisoes, anotacoes: anotacoes, audio: audio)
        a.gravada = gravada.map { URL(fileURLWithPath: $0) }
        return a
    }
}

/// Uma revisão salva: o que um modo de captura produziu e ainda espera o Brenno.
struct RevisaoSalva: Codable, Identifiable, Equatable {
    var id: String
    var modo: Int
    var criada: Date
    var origem: String
    var itens: [ItemSalvo]
    var ata: AtaSalva?
    /// Gravação de onde veio (base do arquivo), quando veio de áudio.
    var gravacao: String?

    var titulo: String {
        if let a = ata, !a.titulo.isEmpty { return a.titulo }
        let m = Modo(rawValue: modo)?.nome ?? "Revisão"
        return "\(m) · \(itens.count) itens"
    }
    var pendentes: Int { itens.filter { $0.selecionado && !$0.gravado }.count + (ata != nil && ata?.gravada == nil ? 1 : 0) }
}

@MainActor
extension Revisao {
    func salva(modo: Modo, gravacao: String? = nil) -> RevisaoSalva {
        RevisaoSalva(id: id.uuidString, modo: modo.rawValue, criada: criada, origem: origem,
                     itens: itens.map(ItemSalvo.init), ata: ata.map(AtaSalva.init), gravacao: gravacao ?? self.gravacao)
    }

    static func de(_ s: RevisaoSalva) -> Revisao {
        let r = Revisao(itens: [], ata: s.ata?.ata, origem: s.origem, id: UUID(uuidString: s.id) ?? UUID(), criada: s.criada)
        r.itens = s.itens.map(\.item)
        r.gravacao = s.gravacao
        return r
    }
}

/// Revisões esperando o Brenno, uma por arquivo. Gravou tudo ou descartou, o arquivo sai.
enum Revisoes {
    static var pasta: URL { Armazem.pasta.appendingPathComponent("revisoes") }
    static func url(_ id: String) -> URL { pasta.appendingPathComponent("\(id).json") }

    static func todas() -> [RevisaoSalva] {
        let fs = (try? FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil)) ?? []
        return fs.filter { $0.pathExtension == "json" }.compactMap { Armazem.ler(RevisaoSalva.self, $0) }
            .sorted { $0.criada > $1.criada }
    }

    static func salvar(_ s: RevisaoSalva) {
        if s.pendentes == 0 { apagar(s.id); return }
        Armazem.escrever(s, url(s.id))
    }

    static func apagar(_ id: String) { try? FileManager.default.removeItem(at: url(id)) }
}

// MARK: - Gravações

struct Marca: Codable, Equatable, Identifiable {
    var t: TimeInterval
    var texto: String
    var id: String { "\(t)-\(texto)" }
}

enum SituacaoGravacao: String, Codable {
    case gravando, gravada, transcrevendo, pausada, montando, esperando, salva, erro

    var nome: String {
        switch self {
        case .gravando: return "gravando"
        case .gravada: return "só o áudio"
        case .transcrevendo: return "transcrevendo"
        case .pausada: return "transcrição pausada"
        case .montando: return "montando a ata"
        case .esperando: return "ata esperando você"
        case .salva: return "ata salva"
        case .erro: return "deu erro"
        }
    }
    var ativa: Bool { [.transcrevendo, .montando].contains(self) }
}

/// Uma gravação (nota de voz ou reunião) e tudo que nasceu dela. Fica em <base>.json, do lado do áudio.
struct Gravacao: Codable, Identifiable, Equatable {
    var base: String
    var tipo: String            // "voz" ou "reuniao"
    var titulo: String
    var criada: Date
    var duracao: TimeInterval
    var marcas: [Marca]
    var anotacoes: String
    var modelo: String          // tipo de reunião pra ata (Geral, Atendimento de cliente...)
    var situacao: SituacaoGravacao
    var erro: String?
    var revisao: String?        // id da RevisaoSalva
    var ata: String?            // caminho da nota gravada
    var id: String { base }

    init(base: String, tipo: String, titulo: String = "", criada: Date = Date(), duracao: TimeInterval = 0,
         marcas: [Marca] = [], anotacoes: String = "", modelo: String = "Geral", situacao: SituacaoGravacao = .gravada) {
        self.base = base; self.tipo = tipo; self.titulo = titulo; self.criada = criada; self.duracao = duracao
        self.marcas = marcas; self.anotacoes = anotacoes; self.modelo = modelo; self.situacao = situacao
    }

    static var pasta: URL { URL(fileURLWithPath: Prefs.shared.audios) }
    var audio: URL { Gravacao.pasta.appendingPathComponent("\(base).m4a") }
    var transcricao: URL { Gravacao.pasta.appendingPathComponent("\(base).txt") }
    var trechos: URL { Gravacao.pasta.appendingPathComponent("\(base).trechos.json") }
    var arquivo: URL { Gravacao.pasta.appendingPathComponent("\(base).json") }
    var temTranscricao: Bool { FileManager.default.fileExists(atPath: transcricao.path) }
    var temAudio: Bool { FileManager.default.fileExists(atPath: audio.path) }
    var ehReuniao: Bool { tipo == "reuniao" }

    var nomeVisivel: String {
        if !titulo.isEmpty { return titulo }
        return ehReuniao ? "Reunião sem título" : "Nota de voz"
    }

    func salvar() { Armazem.escrever(self, arquivo) }

    /// Lê todas as gravações da pasta de áudios. Áudio antigo, sem .json, entra pelo nome do arquivo.
    static func todas(pasta: URL = Gravacao.pasta) -> [Gravacao] {
        let fm = FileManager.default
        let fs = (try? fm.contentsOfDirectory(at: pasta, includingPropertiesForKeys: [.creationDateKey])) ?? []
        var porBase: [String: Gravacao] = [:]
        for f in fs where f.pathExtension == "json" && !f.lastPathComponent.hasSuffix(".trechos.json") {
            if let g = Armazem.ler(Gravacao.self, f) { porBase[g.base] = g }
        }
        for f in fs where f.pathExtension == "m4a" {
            let base = f.deletingPathExtension().lastPathComponent
            guard porBase[base] == nil, !base.contains("-parte") else { continue }
            let tipo = base.hasSuffix("-reuniao") ? "reuniao" : "voz"
            let data = Gravacao.dataDoNome(base) ?? ((try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date())
            var g = Gravacao(base: base, tipo: tipo, criada: data)
            g.situacao = fm.fileExists(atPath: pasta.appendingPathComponent("\(base).txt").path) ? .gravada : .gravada
            porBase[base] = g
        }
        return porBase.values.sorted { $0.criada > $1.criada }
    }

    /// "2026-11-25-11-01-reuniao" → 25/11/2026 11:01.
    static func dataDoNome(_ base: String) -> Date? {
        let p = base.split(separator: "-")
        guard p.count >= 5 else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "pt_BR")
        df.dateFormat = "yyyy-MM-dd-HH-mm"
        return df.date(from: p.prefix(5).joined(separator: "-"))
    }

    /// Trechos com tempo (o transcrever.py grava <base>.trechos.json).
    func lerTrechos() -> [Trecho] { Armazem.ler([Trecho].self, trechos) ?? [] }

    /// Andamento da transcrição (o transcrever.py escreve <base>.progresso enquanto roda e quando pausa).
    var andamento: Andamento? {
        guard let d = try? Data(contentsOf: Gravacao.pasta.appendingPathComponent("\(base).progresso")) else { return nil }
        if let a = try? JSONDecoder().decode(Andamento.self, from: d) { return a }
        return Double(String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)).map { Andamento(fracao: $0) }
    }
    var progresso: Double? { andamento?.fracao }

    /// Pasta onde a transcrição guarda os blocos prontos (é ela que permite retomar).
    var trabalho: URL { Gravacao.pasta.appendingPathComponent(".trabalho/\(base)") }
}

/// O que o transcrever.py conta enquanto trabalha.
struct Andamento: Codable, Equatable {
    var fracao: Double
    var bloco: Int?
    var blocos: Int?
    var feitos: Int?
    var velocidade: Double?
    var faltaSeg: Double?

    enum CodingKeys: String, CodingKey { case fracao, bloco, blocos, feitos, velocidade, faltaSeg = "falta_seg" }

    init(fracao: Double, bloco: Int? = nil, blocos: Int? = nil, feitos: Int? = nil, velocidade: Double? = nil, faltaSeg: Double? = nil) {
        self.fracao = fracao; self.bloco = bloco; self.blocos = blocos; self.feitos = feitos; self.velocidade = velocidade; self.faltaSeg = faltaSeg
    }

    /// "37%, parte 9 de 23, faltam uns 14 min"
    var texto: String {
        var p = ["\(Int(fracao * 100))%"]
        if let b = bloco, let t = blocos, t > 1 { p.append("parte \(b) de \(t)") }
        if let f = faltaSeg { p.append(f < 90 ? "falta menos de 2 min" : "faltam uns \(Int(f / 60)) min") }
        return p.joined(separator: ", ")
    }
}

struct Trecho: Codable, Equatable, Identifiable {
    var inicio: Double
    var fim: Double
    var texto: String
    var id: Double { inicio }
}

/// Lixeira: apagar move pra audios/.lixeira, e o que passa de 30 dias some de vez.
enum Lixeira {
    static var pasta: URL { Gravacao.pasta.appendingPathComponent(".lixeira") }

    static func mover(_ g: Gravacao) {
        let fm = FileManager.default
        try? fm.createDirectory(at: pasta, withIntermediateDirectories: true)
        for u in [g.audio, g.transcricao, g.trechos, g.arquivo] where fm.fileExists(atPath: u.path) {
            let destino = pasta.appendingPathComponent(u.lastPathComponent)
            try? fm.removeItem(at: destino)
            try? fm.moveItem(at: u, to: destino)
        }
    }

    static func restaurar(_ base: String) {
        let fm = FileManager.default
        for ext in ["m4a", "txt", "trechos.json", "json"] {
            let u = pasta.appendingPathComponent("\(base).\(ext)")
            if fm.fileExists(atPath: u.path) { try? fm.moveItem(at: u, to: Gravacao.pasta.appendingPathComponent(u.lastPathComponent)) }
        }
    }

    static func itens() -> [String] {
        let fs = (try? FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil)) ?? []
        return Array(Set(fs.filter { $0.pathExtension == "m4a" }.map { $0.deletingPathExtension().lastPathComponent })).sorted(by: >)
    }

    static func esvaziarVelhos(dias: Int = 30) {
        let fm = FileManager.default
        let limite = Date().addingTimeInterval(-Double(dias) * 86400)
        let fs = (try? fm.contentsOfDirectory(at: pasta, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for f in fs {
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if d < limite { try? fm.removeItem(at: f) }
        }
    }
}

// MARK: - Histórico do que o Pink gravou

struct Registro: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var quando: Date = Date()
    var tipo: String        // fato, pendencia, ata, status, cobrado
    var nota: String
    var texto: String
    var origem: String      // de onde veio (modo, gravação)
    var desfeito: Bool = false
}

enum Historico {
    static var url: URL { Armazem.pasta.appendingPathComponent("historico.json") }

    static func todos() -> [Registro] { Armazem.ler([Registro].self, url) ?? [] }

    static func anotar(_ r: Registro) {
        var l = todos()
        l.insert(r, at: 0)
        Armazem.escrever(Array(l.prefix(2000)), url)
    }

    static func marcarDesfeito(_ id: String) {
        var l = todos()
        if let i = l.firstIndex(where: { $0.id == id }) { l[i].desfeito = true }
        Armazem.escrever(l, url)
    }

    /// Tira do texto da nota a linha do Histórico que tem esse fato (a linha nova que o cerebro.py escreveu).
    static func tirarFato(_ texto: String, deNota conteudo: String) -> String? {
        var linhas = conteudo.components(separatedBy: "\n")
        guard let i = linhas.lastIndex(where: { $0.hasPrefix("- ") && $0.contains(texto) }) else { return nil }
        linhas.remove(at: i)
        return linhas.joined(separator: "\n")
    }
}

// MARK: - Sugestões vindas das varreduras

/// Linha de pendência sugerida pelas varreduras (WhatsApp, fontes), pra aprovar ou descartar.
struct Sugestao: Identifiable, Equatable {
    var arquivo: String
    var linha: Int
    var titulo: String
    var com: String
    var proximo: String
    var cobrar: String
    var origem: String
    var id: String { "\(arquivo)#\(linha)" }

    /// Lê as linhas `- [ ] ...` dos arquivos de sugestão. Marcadas com x ou - já foram resolvidas.
    static func ler(_ texto: String, arquivo: String) -> [Sugestao] {
        var saida: [Sugestao] = []
        for (n, l) in texto.components(separatedBy: "\n").enumerated() {
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("- [ ]") || (t.first?.isNumber == true && t.contains("**")) else { continue }
            var corpo = t.hasPrefix("- [ ]") ? String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces) : t
            if let r = corpo.range(of: #"^\d+\.\s*"#, options: .regularExpression) { corpo.removeSubrange(r) }
            if corpo.hasPrefix("~~") || corpo.hasPrefix("[x]") || corpo.hasPrefix("[-]") { continue }
            var titulo = corpo
            if let a = corpo.range(of: "**"), let b = corpo.range(of: "**", range: a.upperBound..<corpo.endIndex) {
                titulo = String(corpo[a.upperBound..<b.lowerBound])
            }
            let partes = corpo.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
            var com = "", proximo = "", cobrar = "", origem = ""
            if partes.count == 1, let fim = corpo.range(of: "**", options: .backwards) {
                var resto = String(corpo[fim.upperBound...])
                if let r = resto.range(of: #"\(([^()]+)\)\s*$"#, options: .regularExpression) {
                    origem = resto[r].trimmingCharacters(in: CharacterSet(charactersIn: "() \n"))
                    resto.removeSubrange(r)
                }
                if let r = resto.range(of: #"\bCom ([^.]+)\."#, options: .regularExpression) {
                    com = String(resto[r].dropFirst(4).dropLast())
                    resto.removeSubrange(r)
                }
                proximo = resto.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:")).replacingOccurrences(of: "  ", with: " ")
            }
            for p in partes.dropFirst() {
                if p.hasPrefix("com ") { com = String(p.dropFirst(4)) }
                else if p.hasPrefix("cobrar ") { cobrar = String(p.dropFirst(7)) }
                else if p.hasPrefix("(") && p.hasSuffix(")") { origem = String(p.dropFirst().dropLast()) }
                else if proximo.isEmpty && !p.contains("**") { proximo = p }
            }
            saida.append(Sugestao(arquivo: arquivo, linha: n, titulo: titulo, com: com, proximo: proximo, cobrar: cobrar, origem: origem))
        }
        return saida
    }

    /// Marca a linha como resolvida no arquivo (aprovada vira [x], descartada vira [-]).
    static func marcar(_ s: Sugestao, aprovada: Bool, em texto: String) -> String {
        var linhas = texto.components(separatedBy: "\n")
        guard s.linha < linhas.count else { return texto }
        let l = linhas[s.linha]
        let marca = aprovada ? "- [x]" : "- [-]"
        if let r = l.range(of: "- [ ]") { linhas[s.linha] = l.replacingCharacters(in: r, with: marca) }
        else { linhas[s.linha] = "\(marca) \(l.trimmingCharacters(in: .whitespaces))" }
        return linhas.joined(separator: "\n")
    }
}
