import AppKit
import SwiftUI

/// Todas as pendências do cérebro, do jeito da regra: "com você" é o que é ação do Brenno
/// (aberta, ou aguardando com a data de cobrar vencida); "com outras pessoas" é o resto das aguardando.
/// Só lê. Escrever é só pelos botões Cobrei e Resolvida (essa com segundo clique).
@MainActor
final class Pendencias: ObservableObject {
    static let shared = Pendencias()

    @Published private(set) var comVoce: [Pendencia] = []
    @Published private(set) var comOutras: [GrupoEsperando] = []
    /// O número da barra de menu: só o que está com o Brenno.
    @Published private(set) var total: Int?
    @Published private(set) var carregando = false
    @Published private(set) var erro: String?
    @Published private(set) var lidoEm: Date?
    @Published var busca = ""
    @Published var confirmando: String?
    @Published private(set) var cobradas: Set<String> = []
    @Published private(set) var resolvidas: Set<String> = []

    private let cerebro: () -> Cerebro

    init(cerebro: @escaping () -> Cerebro = { .real }) { self.cerebro = cerebro }

    func carregar() {
        guard !carregando else { return }
        carregando = true
        let c = cerebro()
        Task {
            async let a = c.abertas()
            async let e = c.esperando()
            let (ab, es) = await (a, e)
            carregando = false
            if let x = ab.erro { erro = x; return }
            erro = nil
            comVoce = ab.lista.filter(\.comOBrenno)
            total = ab.total
            if es.erro == nil { comOutras = es.grupos }
            lidoEm = Date()
            resolvidas = []
        }
    }

    /// Cobrar hoje ou atrasada, já com o Brenno.
    var praHoje: [Pendencia] { comVoce.filter { $0.atrasada } }
    /// Com o Brenno, sem data vencida: primeiro as com data, na ordem.
    var depois: [Pendencia] {
        comVoce.filter { !$0.atrasada }.sorted { ($0.cobrar.isEmpty ? "9" : $0.cobrar) < ($1.cobrar.isEmpty ? "9" : $1.cobrar) }
    }

    func filtrar(_ l: [Pendencia]) -> [Pendencia] {
        let f = busca.trimmingCharacters(in: .whitespaces).lowercased()
        guard !f.isEmpty else { return l }
        return l.filter { "\($0.titulo) \($0.com) \($0.proximo)".lowercased().contains(f) }
    }

    func filtrar(_ g: [GrupoEsperando]) -> [GrupoEsperando] {
        let f = busca.trimmingCharacters(in: .whitespaces).lowercased()
        guard !f.isEmpty else { return g }
        return g.compactMap { x in
            if x.pessoa.lowercased().contains(f) { return x }
            let i = filtrar(x.itens)
            return i.isEmpty ? nil : GrupoEsperando(pessoa: x.pessoa, itens: i)
        }
    }

    /// GRAVA: fato "cobrado pelo Brenno" na nota da pendência.
    func cobrei(_ p: Pendencia) {
        Task {
            let r = await cerebro().marcarCobrado(p)
            if r.ok { cobradas.insert(p.id); Estado.shared.entrar(.sucesso, resultado: "Anotei que você cobrou.") }
            else { Estado.shared.erro(Pendencias.texto(r)) }
        }
    }

    /// Primeiro clique pergunta; o segundo GRAVA a pendência como resolvida.
    func resolver(_ p: Pendencia) {
        guard confirmando == p.id else {
            confirmando = p.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.confirmando == p.id { self?.confirmando = nil } }
            return
        }
        confirmando = nil
        Task {
            let r = await cerebro().resolver(p)
            if r.ok {
                resolvidas.insert(p.id)
                Estado.shared.entrar(.sucesso, resultado: "Resolvida.", frase: Pendencias.frasesResolvida.randomElement())
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.carregar() }
            } else { Estado.shared.erro(Pendencias.texto(r)) }
        }
    }

    func abrirNota(_ id: String) {
        let c = cerebro()
        Task {
            if let p = await c.caminho(daNota: id) { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
            else { Estado.shared.falar("Não achei a nota \(id).") }
        }
    }

    static func texto(_ r: ResultadoGravacao) -> String {
        switch r {
        case .gravado(let s): return s
        case .notaNaoExiste: return "Não achei a nota dessa pendência."
        case .parecida(let s), .erro(let s): return s
        }
    }

    static let frasesResolvida = ["Uma a menos. Muahaha.", "Riscada do dossiê.", "Caso encerrado.", "Menos uma pra eu te lembrar."]

    /// O que o Pink fala na tela de pendências.
    var frase: String {
        let dia = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 0
        func uma(_ o: [String]) -> String { o[dia % o.count] }
        if erro != nil { return "Não consegui ler o cérebro. Alguém mexeu nas minhas gavetas." }
        if total == nil { return "Abrindo as gavetas..." }
        let hoje = praHoje.count
        let cobrar = praHoje.filter(\.cobrarAgora).count
        if cobrar > 0 { return uma(["\(cobrar) te devendo resposta. Bora infernizar?", "Tem \(cobrar) na lista negra de hoje.", "\(cobrar) pra cobrar. Adoro ver gente suando."]) }
        if hoje > 0 { return uma(["\(hoje) com o seu nome pra hoje.", "\(hoje) pra hoje. A bola tá com você.", "Hoje tem \(hoje). Eu só aponto."]) }
        if comVoce.isEmpty { return uma(["Nada com o seu nome. Desconfio.", "Tudo em dia. Estranho, mas aceito."]) }
        return uma(["Nada vencendo hoje. Por enquanto.", "Dia calmo. Aproveita.", "Tô de olho em tudo."])
    }
}

// MARK: - Tela

struct PendenciasVista: View {
    @ObservedObject var p = Pendencias.shared
    @State private var outrasAberta = false
    @Environment(\.colorScheme) var esquema

    var body: some View {
        let hoje = p.filtrar(p.praHoje), depois = p.filtrar(p.depois), outras = p.filtrar(p.comOutras)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 12) {
                Cabecalho(titulo: "Pendências", sub: subtitulo)
                Spacer()
                CampoBusca(dica: "Filtrar", texto: $p.busca).frame(width: 220)
                Button { p.carregar() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                        .rotationEffect(.degrees(p.carregando ? 360 : 0))
                        .animation(p.carregando ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: p.carregando)
                        .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.sutil(esquema)))
                }
                .buttonStyle(Apertar()).help("Ler o cérebro de novo")
            }
            .padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 14)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let e = p.erro {
                        Text(e).font(.system(size: 12)).foregroundStyle(Tema.rosa).padding(.horizontal, 8).padding(.bottom, 8)
                    }
                    Rotulo(t: "Pra hoje", n: hoje.count).padding(.leading, 8)
                    if hoje.isEmpty {
                        Text(p.busca.isEmpty ? "Nada vencendo hoje com você." : "Nada com isso pra hoje.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 4)
                    }
                    ForEach(hoje) { LinhaPendencia(x: $0) }

                    Rotulo(t: "Com você, depois", n: depois.count).padding(.leading, 8).padding(.top, 18)
                    ForEach(depois) { LinhaPendencia(x: $0) }

                    outrasCabecalho.padding(.top, 18)
                    if outrasAberta || !p.busca.isEmpty {
                        if outras.isEmpty {
                            Text("Ninguém te devendo nada.").font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 8)
                        }
                        ForEach(outras) { g in grupo(g) }
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 26)
            }
        }
        .onAppear { if p.lidoEm.map({ Date().timeIntervalSince($0) > 60 }) ?? true { p.carregar() } }
    }

    var subtitulo: String {
        guard let t = p.total else { return p.carregando ? "Lendo o cérebro..." : "" }
        let quando = p.lidoEm.map { " · lido às " + Hoje.formatar($0, "HH:mm") } ?? ""
        return (t == 1 ? "1 com você" : "\(t) com você") + quando
    }

    /// Recolhida por padrão e sem número: não é com ele.
    var outrasCabecalho: some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { outrasAberta.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(outrasAberta || !p.busca.isEmpty ? 90 : 0))
                Text("COM OUTRAS PESSOAS").font(.system(size: 10.5, weight: .semibold))
                Text("a bola não tá com você, volta pra cá na data de cobrar").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
            }
            .foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func grupo(_ g: GrupoEsperando) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 9) {
                Inicial(nome: g.pessoa, destaque: false)
                Text(g.pessoa == "sem nome" ? "Sem nome" : g.pessoa).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tema.tinta(esquema))
            }
            .padding(.horizontal, 8).padding(.top, 8)
            ForEach(g.itens) { x in
                Button { p.abrirNota(x.id) } label: {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(x.titulo).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema).opacity(0.9)).lineLimit(1)
                            if !x.proximo.isEmpty { Text(semAspas(x.proximo)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer(minLength: 6)
                        Chip(texto: x.cobrar.isEmpty ? "sem data" : "cobrar " + dataCurta(x.cobrar), cor: .secondary)
                    }
                    .padding(.leading, 45).padding(.trailing, 8).padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Abrir a nota")
            }
        }
    }
}

/// Uma pendência com o Brenno. Botões só com o mouse em cima.
struct LinhaPendencia: View {
    var x: Pendencia
    @ObservedObject var p = Pendencias.shared
    @State private var hover = false
    @Environment(\.colorScheme) var esquema

    var feita: Bool { p.resolvidas.contains(x.id) }

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Inicial(nome: nomesBonitos(x.com).isEmpty ? x.titulo : nomesBonitos(x.com), destaque: x.atrasada && !feita)
            VStack(alignment: .leading, spacing: 3) {
                Text(x.titulo).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema).opacity(feita ? 0.45 : 1))
                    .strikethrough(feita).lineLimit(2)
                HStack(spacing: 6) {
                    if x.cobrarAgora {
                        Chip(texto: "cobrar hoje", cor: Tema.rosa)
                        if !x.com.isEmpty { Text("bola com " + nomesBonitos(x.com)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
                    } else {
                        if !x.com.isEmpty { Text(nomesBonitos(x.com)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
                        if !x.cobrar.isEmpty { Chip(texto: (x.atrasada ? "pra " : "até ") + dataCurta(x.cobrar), cor: x.atrasada ? Tema.rosa : .secondary) }
                    }
                    if p.cobradas.contains(x.id) { Chip(texto: "cobrado agora", cor: .green) }
                }
                if !x.proximo.isEmpty {
                    Text(semAspas(x.proximo)).font(.system(size: 12)).foregroundStyle(Tema.tinta(esquema).opacity(0.65)).lineLimit(hover ? 6 : 2)
                }
            }
            Spacer(minLength: 6)
            if (hover || p.confirmando == x.id) && !feita {
                HStack(spacing: 5) {
                    if x.cobrarAgora || x.status == "aguardando" {
                        BotaoPink(titulo: p.cobradas.contains(x.id) ? "Cobrado" : "Cobrei", primario: !p.cobradas.contains(x.id)) { p.cobrei(x) }
                            .disabled(p.cobradas.contains(x.id))
                    }
                    BotaoPink(titulo: p.confirmando == x.id ? "Resolvida mesmo?" : "Resolvida", primario: p.confirmando == x.id) { p.resolver(x) }
                    Button { p.abrirNota(x.id) } label: {
                        Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .bold)).foregroundStyle(Tema.tinta(esquema).opacity(0.75))
                            .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.sutil(esquema)))
                    }
                    .buttonStyle(Apertar()).help("Abrir a nota")
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hover ? Tema.sutil(esquema) : .clear))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}
