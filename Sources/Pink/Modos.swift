import AppKit
import SwiftUI

enum Modo: Int, CaseIterable, Identifiable {
    case perguntar, anotar, voz, reuniao, colar, ficha, drive, pendencias
    var id: Int { rawValue }

    /// Atalho ⌘n do modo.
    var numero: Int { rawValue + 1 }

    /// Modos que terminam numa revisão antes de gravar.
    var capturaItens: Bool { [.anotar, .voz, .reuniao, .colar].contains(self) }

    var nome: String {
        switch self {
        case .perguntar: return "Perguntar"
        case .anotar: return "Anotar"
        case .voz: return "Nota de voz"
        case .reuniao: return "Gravar reunião"
        case .colar: return "Colar conversa"
        case .ficha: return "Ficha"
        case .drive: return "Drive"
        case .pendencias: return "Pendências"
        }
    }

    var letra: String {
        switch self {
        case .perguntar: return "P"
        case .anotar: return "A"
        case .voz: return "V"
        case .reuniao: return "R"
        case .colar: return "C"
        case .ficha: return "F"
        case .drive: return "D"
        case .pendencias: return "N"
        }
    }

    var sub: String {
        switch self {
        case .perguntar: return "pergunta livre ao cérebro"
        case .anotar: return "texto vira fatos e pendências"
        case .voz: return "fala que eu anoto (\(Prefs.shared.atalhoVoz.texto) segura)"
        case .reuniao: return "grava, transcreve e monta a ata"
        case .colar: return "WhatsApp ou e-mail vira itens"
        case .ficha: return "antes de uma reunião com alguém"
        case .drive: return "acha arquivo no Drive"
        case .pendencias: return "o que está aberto e o que cobrar"
        }
    }

    var dica: String {
        switch self {
        case .perguntar: return "Pergunta pro cérebro..."
        case .anotar: return "O que aconteceu? Eu separo fato de pendência..."
        case .voz: return "↩ começa e para de gravar"
        case .reuniao: return "Título da reunião (opcional), ↩ grava"
        case .colar: return "Cole a conversa embaixo, ⌘↩ envia"
        case .ficha: return "Reunião com quem?"
        case .drive: return "Procurar no Drive..."
        case .pendencias: return "Filtrar, ou \"hoje\""
        }
    }

    /// Acha o modo pelo nome ou começo do nome ("anotar", "gravar reu").
    static func pelo(nome: String) -> Modo? {
        let n = nome.lowercased()
        guard !n.isEmpty else { return nil }
        return allCases.first { $0.nome.lowercased().hasPrefix(n) || "\($0)" == n }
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

    static func perguntar(_ q: String) -> String {
        """
        Pergunta do Brenno
        \(q)

        Procure no cérebro e responda em até 6 frases curtas, em texto corrido, direto ao ponto.
        Se é sobre uma pessoa, leia a nota dela inteira, seção Comigo primeiro, e responda como quem conhece ela e conhece o Brenno.
        \(Resposta.pedidoFontes)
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

    static func ata(titulo: String, transcricao: String, anotacoes: String, marcas: [Marca] = [], modelo: String = "Geral") -> String {
        let foco = ModeloReuniao(rawValue: modelo)?.foco ?? ModeloReuniao.geral.foco
        let alfinetes = marcas.map { "\(tempoTexto($0.t))\($0.texto.isEmpty ? "" : " " + $0.texto)" }.joined(separator: "; ")
        return """
        Monte a ata desta reunião gravada pelo Brenno\(titulo.isEmpty ? "" : ", título dado por ele \(titulo)").
        Tipo de reunião \(modelo). Foque em \(foco).
        \(marcas.isEmpty ? "" : "O Brenno marcou estes momentos como importantes (tempo da gravação): \(alfinetes). Dê peso a eles.")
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

    static func perguntarGravacao(_ q: String, titulo: String, transcricao: String) -> String {
        """
        Pergunta do Brenno sobre a gravação "\(titulo)"
        \(q)

        Responda pela transcrição abaixo, em até 5 frases curtas. Se não estiver na transcrição, diga que não aparece.
        Pode usar o cérebro pra nomes e contexto.

        Transcrição
        <<<
        \(transcricao)
        >>>
        """
    }

    static func resumoParaParticipantes(titulo: String, ata: AtaRascunho?, transcricao: String) -> String {
        """
        Escreva o rascunho de uma mensagem curta do Brenno pros participantes da reunião "\(titulo)", resumindo o que foi
        combinado e quem ficou de fazer o quê, do jeito que ele escreve no trabalho (frases curtas, sem ponto final, sem cara
        de IA). É só um rascunho: ele copia e manda se quiser. Nada de "Só entre nós". Devolva só a mensagem.
        \(ata.map { "Ata\nResumo \($0.resumo)\nDecisões \($0.decisoes)\nParticipantes \($0.participantes)" } ?? "")

        Transcrição
        <<<
        \(transcricao.prefix(60000))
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

    static func ficha(_ q: String) -> String {
        let semana = Hoje.formatar(Date().addingTimeInterval(-7 * 86400))
        return """
        O Brenno vai ter isto: \(q)
        Monte a ficha da pessoa ou assunto principal. Use quem, ler_nota (seção Comigo primeiro), ligadas e abertas.
        Quatro blocos curtos
        quem, 2 ou 3 frases sobre quem ela é pro Brenno, como está a relação agora e como falar com ela hoje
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
        Leia a nota da pessoa, seção Comigo, e escreva do jeito que o Brenno fala com ela (apelido, tom, intimidade) e levando em conta o clima de agora.
        Nunca use nada de "Só entre nós". Até 3 frases, pronto pra colar no WhatsApp. Pode olhar a nota da pendência pra contexto.
        Devolva só a mensagem.
        """
    }
}
