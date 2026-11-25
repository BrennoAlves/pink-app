import Foundation

/// Resposta da IA: dono do formato das citações que a gente pede (links [[Nome]] e a linha FONTES)
/// e da leitura desse formato. O que pede e o que lê ficam aqui juntos, de propósito: a lista de
/// conectores logo abaixo é ajustada contra o texto dessas instruções.
enum Resposta {
    /// Vai nas regras de todo prompt.
    static let regraLinks = """
    - Links pra notas vão no próprio nome dentro da frase, com o nome exato do arquivo, tipo "[[Marina Duarte]] é do marketing" ou "a reunião com [[Otávio]]". Nunca ponha [[Nota]] solto no fim da frase como fonte.
    """

    /// Vai no fim do prompt do Perguntar.
    static let pedidoFontes = """
    Marque com [[Nome]] só as pessoas, unidades e notas quando o nome aparece na frase. Não cite fonte no meio do texto.
    Na última linha, sozinha, escreva FONTES e as notas que você usou, tipo FONTES [[Reuniões fixas]] [[Grupos de WhatsApp]]. Essa linha o Brenno não vê, vira botão.
    """

    /// O que o Brenno lê e as notas que viram botão.
    struct Lida: Equatable {
        var texto: String
        /// Primeiro as citadas no texto, depois as fontes, sem repetir.
        var notas: [String]
    }

    static func ler(_ bruto: String) -> Lida {
        var fontes: [String] = []
        var linhas: [String] = []
        for l in bruto.components(separatedBy: "\n") {
            let t = l.trimmingCharacters(in: .whitespaces)
            let semMarca = t.replacingOccurrences(of: "*", with: "").uppercased()
            if semMarca.hasPrefix("FONTES") || semMarca.hasPrefix("FONTE ") || semMarca.hasPrefix("NOTAS ") {
                fontes += links(t)
                continue
            }
            linhas.append(l)
        }
        var texto = linhas.joined(separator: "\n")

        // cacho "[[A]] [[B]]" nunca é frase: vira fonte
        let ns = texto as NSString
        for m in cachoDeLinks.matches(in: texto, range: NSRange(location: 0, length: ns.length)).reversed() {
            fontes += links(ns.substring(with: m.range))
            texto = (texto as NSString).replacingCharacters(in: m.range, with: "")
        }
        // link solto no fim da frase, logo depois de uma palavra comum ("... e Caio [[Marina Duarte]].") é fonte.
        // Depois de conector ("com [[Otávio]].") é parte da frase e fica.
        let ns2 = texto as NSString
        for m in linkFonteNoFim.matches(in: texto, range: NSRange(location: 0, length: ns2.length)).reversed() {
            let antes = ns2.substring(to: m.range.location)
            let palavra = antes.split(whereSeparator: { $0 == " " || $0 == "\t" }).last.map { String($0).lowercased() } ?? ""
            guard !palavra.isEmpty, !conectores.contains(palavra) else { continue }
            fontes.append(ns2.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces))
            texto = (texto as NSString).replacingCharacters(in: m.range, with: "")
        }
        texto = texto.replacingOccurrences(of: #"[ \t]+([.,;!?])"#, with: "$1", options: .regularExpression)
        texto = texto.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        texto = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        return Lida(texto: texto, notas: semRepetir(links(texto) + fontes))
    }

    /// Lê várias linhas (blocos da Ficha) e junta as notas de todas.
    static func ler(linhas: [String]) -> (linhas: [String], notas: [String]) {
        let lidas = linhas.map(ler)
        return (lidas.map(\.texto), semRepetir(lidas.flatMap(\.notas)))
    }

    /// Os [[links]] de um texto, na ordem, sem repetir. "[[Nome|apelido]]" vira "Nome".
    static func links(_ texto: String) -> [String] {
        var achadas: [String] = []
        var resto = Substring(texto)
        while let a = resto.range(of: "[["), let b = resto[a.upperBound...].range(of: "]]") {
            let nome = String(resto[a.upperBound..<b.lowerBound]).components(separatedBy: "|").first!.trimmingCharacters(in: .whitespaces)
            if !nome.isEmpty, !achadas.contains(nome) { achadas.append(nome) }
            resto = resto[b.upperBound...]
        }
        return achadas
    }

    // MARK: por dentro

    /// Palavras que, antes de um link no fim da frase, mostram que o link faz parte da frase.
    private static let conectores: Set<String> = [
        "com", "e", "pro", "pra", "para", "por", "o", "a", "os", "as", "do", "da", "dos", "das",
        "no", "na", "nos", "nas", "de", "ao", "à", "pelo", "pela", "que", "é", "ou", "nem",
        "não", "sem", "sobre", "entre", "até", "como", "quem", "seu", "sua", "um", "uma", "tipo",
    ]
    private static let cachoDeLinks = try! NSRegularExpression(pattern: #"[ \t]*\[\[[^\]]+\]\](?:[ \t,;]*\[\[[^\]]+\]\])+"#)
    private static let linkFonteNoFim = try! NSRegularExpression(
        pattern: #"(?<=[\p{L}\p{N}\)])[ \t]+\[\[([^\]|]+)(?:\|[^\]]+)?\]\](?=[ \t]*(?:[.!?]|$))"#, options: [.anchorsMatchLines])

    private static func semRepetir(_ l: [String]) -> [String] {
        var vistas = Set<String>()
        return l.filter { vistas.insert($0.lowercased()).inserted }
    }
}
