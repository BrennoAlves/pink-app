import AppKit
import SwiftUI

enum Modo: Int, CaseIterable, Identifiable {
    case perguntar, anotar, voz, reuniao, colar, ficha, drive, pendencias
    var id: Int { rawValue }

    var nome: String {
        ["Perguntar", "Anotar", "Nota de voz", "Gravar reunião", "Colar conversa", "Ficha", "Drive", "Pendências"][rawValue]
    }
    var letra: String { ["P", "A", "V", "R", "C", "F", "D", "N"][rawValue] }
    var sub: String {
        ["pergunta livre ao cérebro", "texto vira fatos e pendências", "fala que eu anoto (⌥⇧V segura)",
         "grava, transcreve e monta a ata", "WhatsApp ou e-mail vira itens", "antes de uma reunião com alguém",
         "acha arquivo no Drive", "o que está aberto e o que cobrar"][rawValue]
    }
    var dica: String {
        ["Pergunta pro cérebro...", "O que aconteceu? Eu separo fato de pendência...", "↩ começa e para de gravar",
         "Título da reunião (opcional), ↩ grava", "Cole a conversa embaixo, ⌘↩ envia", "Reunião com quem?",
         "Procurar no Drive...", "Filtrar, ou \"hoje\""][rawValue]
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

struct FichaIA: Codable {
    var nome: String?
    var quem: String?
    var aberto: [String]?
    var mudou: [String]?
    var pauta: [String]?
}

// MARK: - Revisão

struct ItemRev: Identifiable {
    enum Tipo: String { case fato, pendencia }
    enum Situacao: Equatable {
        case rascunho, gravando, gravado(String), erro(String)
        case naoExiste(String)   // saída 2 do fato
        case parecida(String)    // saída 3 da pendência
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

    init(_ i: ItemIA) {
        tipo = (i.tipo ?? "").lowercased().hasPrefix("pend") ? .pendencia : .fato
        nota = i.nota ?? ""
        texto = i.texto ?? ""
        titulo = i.titulo ?? ""
        com = i.com?.valor ?? ""
        proximo = i.proximo ?? ""
        cobrar = i.cobrar ?? ""
    }

    var gravado: Bool { if case .gravado = situacao { return true }; return false }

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

    static func perguntar(_ q: String) -> String {
        """
        Pergunta do Brenno
        \(q)

        Procure no cérebro e responda em até 6 frases curtas, em texto corrido, direto ao ponto.
        Marque com [[Nome]] só as pessoas, unidades e notas quando o nome aparece na frase. Não cite fonte no meio do texto.
        Na última linha, sozinha, escreva FONTES e as notas que você usou, tipo FONTES [[Reuniões fixas]] [[Grupos de WhatsApp]]. Essa linha o Brenno não vê, vira botão.
        """
    }

    static func anotar(_ t: String) -> String {
        """
        Transforme a anotação do Brenno em itens pro cérebro.
        \(formatoItens)

        Anotação
        <<<
        \(t)
        >>>
        """
    }

    static func colar(_ t: String) -> String {
        """
        Isto é um trecho de conversa de WhatsApp ou e-mail que o Brenno colou. "eu" é o Brenno.
        Tire dele os fatos e as pendências que importam pro cérebro.
        \(formatoItens)

        Conversa
        <<<
        \(t)
        >>>
        """
    }

    static func ata(titulo: String, transcricao: String, anotacoes: String) -> String {
        """
        Monte a ata desta reunião gravada pelo Brenno\(titulo.isEmpty ? "" : ", título dado por ele \(titulo)").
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

    static func ficha(_ q: String) -> String {
        let semana = Hoje.formatar(Date().addingTimeInterval(-7 * 86400))
        return """
        O Brenno vai ter isto: \(q)
        Monte a ficha da pessoa ou assunto principal. Use quem, ler_nota, ligadas e abertas.
        Quatro blocos curtos
        quem, 1 ou 2 frases sobre quem é
        aberto, pendências abertas com ela e o próximo passo de cada
        mudou, o que mudou desde \(semana)
        pauta, 3 a 5 itens pra levar
        Formato {"nome":"nome exato da nota","quem":"...","aberto":["..."],"mudou":["..."],"pauta":["..."]}
        """
    }

    static func cobranca(_ p: Pendencia) -> String {
        """
        Escreva um rascunho de mensagem do Brenno cobrando \(p.com.isEmpty ? "a pessoa" : p.com) sobre a pendência "\(p.titulo)".
        \(p.proximo.isEmpty ? "" : "Próximo passo combinado \(p.proximo).")
        Até 3 frases, informal e educado, pronto pra colar no WhatsApp. Pode olhar a nota da pendência pra contexto.
        Devolva só a mensagem.
        """
    }
}
