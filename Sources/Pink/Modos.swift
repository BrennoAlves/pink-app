import AppKit
import SwiftUI

/// Origem de uma revisão guardada (o número vai pro disco, então os valores antigos ficam).
enum Modo: Int, CaseIterable, Identifiable {
    case perguntar, anotar, voz, reuniao, colar, ficha, drive, pendencias
    var id: Int { rawValue }
    var nome: String {
        switch self {
        case .voz: return "Nota de voz"
        case .reuniao: return "Reunião"
        default: return "Revisão"
        }
    }
}

// MARK: - Respostas da IA

struct TextoOuLista: Codable {
    var valor: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { valor = s }
        else if let a = try? c.decode([String].self) { valor = a.joined(separator: ", ") }
        else { valor = "" }
    }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(valor) }
}

struct ItemIA: Codable {
    var tipo: String?
    var nota: String?
    var texto: String?
    var titulo: String?
    var com: TextoOuLista?
    var proximo: String?
    var cobrar: String?
}

struct ItensIA: Codable { var itens: [ItemIA] }

struct AtaIA: Codable {
    var titulo: String?
    var participantes: [String]?
    var resumo: String?
    var decisoes: [String]?
    var itens: [ItemIA]?
}

// MARK: - Revisão

struct ItemRev: Identifiable {
    enum Tipo: String { case fato, pendencia }
    enum Situacao: Equatable {
        case rascunho, gravando
        case feito(ResultadoGravacao)
    }

    let id = UUID()
    var tipo: Tipo
    var selecionado = true
    var nota = ""
    var texto = ""
    var titulo = ""
    var com = ""
    var proximo = ""
    var cobrar = ""
    var situacao: Situacao = .rascunho

    init(tipo: Tipo, nota: String = "", texto: String = "", titulo: String = "", com: String = "", proximo: String = "", cobrar: String = "") {
        self.tipo = tipo; self.nota = nota; self.texto = texto; self.titulo = titulo
        self.com = com; self.proximo = proximo; self.cobrar = cobrar
    }

    init(_ i: ItemIA) {
        tipo = (i.tipo ?? "").lowercased().hasPrefix("pend") ? .pendencia : .fato
        nota = i.nota ?? ""
        texto = i.texto ?? ""
        titulo = i.titulo ?? ""
        com = i.com?.valor ?? ""
        proximo = i.proximo ?? ""
        cobrar = i.cobrar ?? ""
    }

    var gravado: Bool { if case .feito(let r) = situacao { return r.ok }; return false }

    mutating func trocarTipo() {
        if tipo == .fato {
            tipo = .pendencia
            if titulo.isEmpty { titulo = texto }
            if com.isEmpty { com = nota }
        } else {
            tipo = .fato
            if nota.isEmpty { nota = com.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? "" }
            if texto.isEmpty { texto = proximo.isEmpty ? titulo : "\(titulo), \(proximo)" }
        }
        situacao = .rascunho
    }
}

// MARK: - Prompts

enum Prompts {
    static let formatoItens = """
    Tipos de item
    - fato, algo que aconteceu ou se soube sobre uma pessoa, unidade, empresa ou empreendimento. Campos nota (nome exato da nota no cérebro, ache com quem) e texto (frase curta, sem a data na frente).
    - pendencia, algo a fazer, esperar ou cobrar. Campos titulo (curto), com (nomes exatos separados por vírgula), proximo (próximo passo) e cobrar (AAAA-MM-DD ou vazio).
    Use abertas pra não repetir pendência que já existe; se já existe, vira fato na nota da pessoa.
    Formato {"itens":[{"tipo":"fato","nota":"...","texto":"..."},{"tipo":"pendencia","titulo":"...","com":"...","proximo":"...","cobrar":""}]}
    """


    /// A lista também vai pro transcritor como dicas, mas ele ainda pode errar: quem lê a transcrição corrige a grafia.
    static func grafia(_ nomes: String = Prefs.shared.dicionario) -> String {
        let n = nomes.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "" : "A transcrição é automática e erra nomes próprios. Quando for claramente um destes, use esta grafia: \(n)."
    }

    static func anotar(_ t: String) -> String {
        """
        Transforme a anotação do Brenno em itens pro cérebro.
        \(grafia())
        \(formatoItens)

        Anotação
        <<<
        \(t)
        >>>
        """
    }


    static func ata(titulo: String, transcricao: String, anotacoes: String, marcas: [Marca] = [], modelo: String = "Geral") -> String {
        let foco = ModeloReuniao(rawValue: modelo)?.foco ?? ModeloReuniao.geral.foco
        let alfinetes = marcas.map { "\(tempoTexto($0.t))\($0.texto.isEmpty ? "" : " " + $0.texto)" }.joined(separator: "; ")
        return """
        Monte a ata desta reunião gravada pelo Brenno\(titulo.isEmpty ? "" : ", título dado por ele \(titulo)").
        Tipo de reunião \(modelo). Foque em \(foco).
        \(marcas.isEmpty ? "" : "O Brenno marcou estes momentos como importantes (tempo da gravação): \(alfinetes). Dê peso a eles.")
        \(grafia())
        Ache as pessoas no cérebro com quem e use os nomes exatos.
        Formato {"titulo":"curto","participantes":["Nome"],"resumo":"3 a 5 frases","decisoes":["..."],"itens":[...]}
        Os itens seguem estas regras
        \(formatoItens)

        Anotações do Brenno durante a reunião
        <<<
        \(anotacoes.isEmpty ? "(nenhuma)" : anotacoes)
        >>>

        Transcrição
        <<<
        \(transcricao)
        >>>
        """
    }



    static func ajustarAta(_ ata: AtaRascunho, pedido: String) -> String {
        """
        Ajuste esta ata como o Brenno pediu: \(pedido)
        Mantenha o que ele não pediu pra mudar. Use os nomes exatos das pessoas.
        Formato {"titulo":"...","participantes":["..."],"resumo":"...","decisoes":["..."]}

        Ata atual
        Título \(ata.titulo)
        Participantes \(ata.participantes)
        Resumo \(ata.resumo)
        Decisões
        \(ata.decisoes)
        """
    }


}
