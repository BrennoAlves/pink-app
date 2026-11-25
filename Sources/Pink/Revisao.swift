import Foundation

/// Rascunho editável da ata de uma reunião.
struct AtaRascunho: Equatable {
    var titulo = ""
    var participantes = ""   // separados por vírgula
    var resumo = ""
    var decisoes = ""        // uma por linha
    var anotacoes = ""
    var audio = ""           // nome do arquivo em _fora-do-cofre/audios
    var gravada: URL?

    init(titulo: String = "", participantes: String = "", resumo: String = "", decisoes: String = "", anotacoes: String = "", audio: String = "") {
        self.titulo = titulo
        self.participantes = participantes
        self.resumo = resumo
        self.decisoes = decisoes
        self.anotacoes = anotacoes
        self.audio = audio
    }

    init(_ a: AtaIA, tituloDado: String, anotacoes: String, audio: String) {
        let t = tituloDado.trimmingCharacters(in: .whitespaces)
        self.init(titulo: t.isEmpty ? (a.titulo ?? "Reunião") : t,
                  participantes: (a.participantes ?? []).joined(separator: ", "),
                  resumo: a.resumo ?? "",
                  decisoes: (a.decisoes ?? []).joined(separator: "\n"),
                  anotacoes: anotacoes, audio: audio)
    }

    var listaParticipantes: [String] {
        participantes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    var listaDecisoes: [String] {
        decisoes.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }
    }
}

/// A tela de revisão de um modo de captura (Anotar, Nota de voz, Colar conversa, Gravar reunião).
/// Guarda os itens e a ata que aquele modo produziu, e é o único lugar que manda gravar no cérebro.
/// Regra de ouro: nada grava sem o Brenno apertar "gravar selecionados" (ou o botão de um item).
@MainActor
final class Revisao: ObservableObject, Identifiable {
    let id: UUID
    let criada: Date
    /// Gravação de onde veio (base do arquivo de áudio), se veio de áudio.
    var gravacao: String?
    @Published var itens: [ItemRev] { didSet { aoMudar?() } }
    @Published var ata: AtaRascunho? { didSet { aoMudar?() } }
    /// Quem guarda a revisão em disco liga aqui (toda edição vai pro disco).
    var aoMudar: (() -> Void)?
    /// De onde veio (transcrição do áudio ou o texto), mostrado embaixo da revisão.
    let origem: String
    @Published private(set) var gravando = false

    init(itens: [ItemIA], ata: AtaRascunho? = nil, origem: String = "", id: UUID = UUID(), criada: Date = Date()) {
        self.id = id
        self.criada = criada
        self.itens = itens.map(ItemRev.init)
        self.ata = ata
        self.origem = origem
    }

    var vazia: Bool { itens.isEmpty && ata == nil }

    /// Quantas coisas o botão "gravar selecionados" vai gravar.
    var paraGravar: Int {
        itens.filter { $0.selecionado && !$0.gravado }.count + (ataPendente ? 1 : 0)
    }
    var ataPendente: Bool { ata != nil && ata?.gravada == nil }

    /// GRAVA a ata (se houver) e os itens selecionados. Devolve quantos falharam.
    @discardableResult
    func gravarSelecionados(em cerebro: Cerebro) async -> Int {
        gravando = true
        defer { gravando = false }
        var falhas = 0
        if ataPendente, let a = ata {
            do { ata?.gravada = try cerebro.gravarAta(a) } catch { falhas += 1 }
        }
        for id in itens.filter({ $0.selecionado && !$0.gravado }).map(\.id) {
            if await gravarItem(id, em: cerebro) != true { falhas += 1 }
        }
        return falhas
    }

    /// GRAVA um item só (usado por "é pessoa nova, criar" e "gravar como nova").
    @discardableResult
    func gravarItem(_ id: UUID, criar: String? = nil, nova: Bool = false, em cerebro: Cerebro) async -> Bool? {
        guard let item = itens.first(where: { $0.id == id }) else { return nil }
        mudar(id) { $0.situacao = .gravando }
        let r = await cerebro.gravar(item, criar: criar, nova: nova)
        mudar(id) { $0.situacao = .feito(r) }
        return r.ok
    }

    /// Mexe no item pelo id, não pelo índice: a lista pode mudar enquanto a gravação espera o script.
    private func mudar(_ id: UUID, _ f: (inout ItemRev) -> Void) {
        guard let i = itens.firstIndex(where: { $0.id == id }) else { return }
        f(&itens[i])
    }
}
