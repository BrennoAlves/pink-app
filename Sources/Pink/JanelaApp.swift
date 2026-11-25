import AVFoundation
import AppKit
import SwiftUI

enum Secao: String, CaseIterable, Identifiable {
    case hoje, reunioes, caixa, conversa, pessoas, historico
    var id: String { rawValue }
    var nome: String {
        switch self {
        case .hoje: return "Hoje"
        case .reunioes: return "Reuniões e gravações"
        case .caixa: return "Caixa de revisão"
        case .conversa: return "Conversa"
        case .pessoas: return "Pessoas"
        case .historico: return "Histórico"
        }
    }
    var icone: String {
        switch self {
        case .hoje: return "sun.max"
        case .reunioes: return "waveform"
        case .caixa: return "tray.full"
        case .conversa: return "bubble.left.and.bubble.right"
        case .pessoas: return "person.2"
        case .historico: return "clock.arrow.circlepath"
        }
    }
}

/// A janela normal do Pink (a que abre pela Dock). A barra rápida continua no atalho.
@MainActor
final class JanelaApp: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = JanelaApp()

    @Published var secao: Secao = .hoje
    @Published var gravacao: String?
    @Published var pessoa: String?

    private var janela: NSWindow?

    func mostrar(_ s: Secao? = nil, gravacao g: String? = nil, pessoa p: String? = nil) {
        if let s { secao = s }
        if let g { gravacao = g }
        if let p { pessoa = p }
        if janela == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Pink"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 760, height: 520)
            w.contentView = NSHostingView(rootView: AppRaiz())
            w.setFrameAutosaveName("PinkJanela")
            if w.frame.origin == .zero { w.center() }
            w.delegate = self
            janela = w
        }
        Reunioes.shared.recarregar()
        NSApp.activate(ignoringOtherApps: true)
        janela?.makeKeyAndOrderFront(nil)
    }
}

struct AppRaiz: View {
    @ObservedObject var j = JanelaApp.shared
    @ObservedObject var reunioes = Reunioes.shared
    @ObservedObject var estado = Estado.shared

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { j.secao }, set: { if let s = $0 { j.secao = s } })) {
                ForEach(Secao.allCases) { s in
                    Label(s.nome, systemImage: s.icone)
                        .badge(selo(s))
                        .tag(s)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Button { GravadorJanela.shared.comecar(tipo: .reuniao) } label: { Label("Gravar reunião", systemImage: "record.circle") }
                    Button { GravadorJanela.shared.comecar(tipo: .voz) } label: { Label("Nota de voz", systemImage: "mic") }
                    Text("Barra rápida \(Prefs.shared.atalhoBarra.texto) · voz \(Prefs.shared.atalhoVoz.texto)")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } detail: {
            Group {
                switch j.secao {
                case .hoje: HojeVista()
                case .reunioes: ReunioesVista()
                case .caixa: CaixaVista()
                case .conversa: ConversaVista()
                case .pessoas: PessoasVista()
                case .historico: HistoricoVista()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .tint(Tema.rosa)
    }

    func selo(_ s: Secao) -> Int {
        switch s {
        case .reunioes: return reunioes.lista.filter { $0.situacao == .esperando || $0.situacao == .erro }.count
        case .caixa: return reunioes.esperando.count + Revisoes.todas().filter { $0.gravacao == nil }.count
        default: return 0
        }
    }
}

// MARK: - peças comuns

struct Cabecalho: View {
    var titulo: String
    var sub: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titulo).font(.system(size: 24, weight: .bold, design: .rounded))
            if !sub.isEmpty { Text(sub).font(.system(size: 13)).foregroundStyle(.secondary) }
        }
    }
}

struct Cartao<C: View>: View {
    var titulo: String
    var icone: String = ""
    @ViewBuilder var conteudo: C
    @Environment(\.colorScheme) var esquema
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if !icone.isEmpty { Image(systemName: icone).foregroundStyle(Tema.rosa) }
                Text(titulo.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            }
            conteudo
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tema.sutil(esquema)))
    }
}

struct Chip: View {
    var texto: String
    var cor: Color = .secondary
    var body: some View {
        Text(texto)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(cor.opacity(0.15)))
            .foregroundStyle(cor)
    }
}

extension SituacaoGravacao {
    var cor: Color {
        switch self {
        case .esperando: return Tema.rosa
        case .erro: return .red
        case .salva: return .green
        case .transcrevendo, .montando, .gravando: return .orange
        case .gravada: return .secondary
        }
    }
}

/// Troca [[Nota|apelido]] e [[Nota]] pelo texto, pra ler.
func semLinks(_ s: String) -> String {
    var t = s
    while let r = t.range(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, options: .regularExpression) {
        let dentro = t[r].dropFirst(2).dropLast(2).split(separator: "|")
        t.replaceSubrange(r, with: dentro.last.map(String.init) ?? "")
    }
    return t.replacingOccurrences(of: "[[", with: "").replacingOccurrences(of: "]]", with: "")
}

/// Markdown leve (negrito, itálico, link) num Text.
func textoMD(_ s: String) -> Text {
    if let a = try? AttributedString(markdown: semLinks(s), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) { return Text(a) }
    return Text(semLinks(s))
}

// MARK: - Hoje

struct HojeVista: View {
    @ObservedObject var estado = Estado.shared
    @ObservedObject var radar = Radar.shared
    @ObservedObject var c = Companheiro.shared
    @ObservedObject var reunioes = Reunioes.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Cabecalho(titulo: Hoje.formatar(Date(), "EEEE, d 'de' MMMM").capitalized, sub: c.fala.isEmpty ? "Bom dia, chefe." : c.fala)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                    Cartao(titulo: "Cobrar hoje", icone: "exclamationmark.bubble") {
                        if estado.cobrarHoje.isEmpty { Text("Nada pra cobrar hoje.").foregroundStyle(.secondary) }
                        ForEach(estado.cobrarHoje.prefix(8)) { p in
                            Button { MenuBarra.shared.abrirPendencias() } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.titulo).font(.system(size: 13, weight: .medium)).multilineTextAlignment(.leading)
                                    if !p.com.isEmpty { Text(p.com).font(.system(size: 11)).foregroundStyle(.secondary) }
                                }
                            }.buttonStyle(.plain)
                        }
                    }

                    Cartao(titulo: "Esperando você", icone: "tray") {
                        let esp = reunioes.esperando
                        let outras = Revisoes.todas().filter { $0.gravacao == nil }
                        if esp.isEmpty && outras.isEmpty { Text("Caixa limpa. O rato agradece.").foregroundStyle(.secondary) }
                        ForEach(esp) { g in
                            Button { JanelaApp.shared.mostrar(.reunioes, gravacao: g.base) } label: {
                                HStack { Image(systemName: g.ehReuniao ? "person.3" : "mic"); Text(g.nomeVisivel).lineLimit(1) }
                            }.buttonStyle(.plain)
                        }
                        if !outras.isEmpty {
                            Button("\(outras.count) revisões de anotar ou colar") { JanelaApp.shared.mostrar(.caixa) }.buttonStyle(.link)
                        }
                    }

                    Cartao(titulo: "Compromissos", icone: "calendar") {
                        Text("A agenda do Google que está conectada é a antiga, sem eventos. Conecte a conta atual pra eu lembrar 10 minutos antes (PNK-7.8).")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }

                    Cartao(titulo: "Aniversários da semana", icone: "gift") {
                        if radar.aniversarios.isEmpty { Text("Ninguém nos próximos 7 dias.").foregroundStyle(.secondary) }
                        ForEach(radar.aniversarios) { a in
                            Button { JanelaApp.shared.mostrar(.pessoas, pessoa: a.nome) } label: {
                                HStack { Text(a.nome).font(.system(size: 13, weight: .medium)); Spacer(); Chip(texto: a.quando, cor: a.faltam == 0 ? Tema.rosa : .secondary) }
                            }.buttonStyle(.plain)
                        }
                    }

                    Cartao(titulo: "Corinthians", icone: "sportscourt") {
                        if let f = radar.futebol {
                            Text(f.ultimo).font(.system(size: 13, weight: .medium))
                            Text(f.zoeira).font(.system(size: 12))
                            if !f.proximo.isEmpty { Text("Próximo: \(f.proximo)").font(.system(size: 11)).foregroundStyle(.secondary) }
                        } else { Text("Ainda não vi o jogo.").foregroundStyle(.secondary) }
                    }

                    Cartao(titulo: "Novidades no cérebro hoje", icone: "sparkles") {
                        let n = c.novidades
                        if n.isEmpty { Text("Nada novo ainda hoje.").foregroundStyle(.secondary) }
                        ForEach(n.prefix(12)) { l in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(l.nota).font(.system(size: 12, weight: .semibold))
                                textoMD(l.texto).font(.system(size: 12)).lineLimit(3)
                            }
                        }
                        if n.count > 12 { Text("e mais \(n.count - 12)").font(.system(size: 11)).foregroundStyle(.secondary) }
                        if !c.novidadesNaoVistas.isEmpty { Button("Marcar como vistas") { c.marcarNovidadesVistas() }.buttonStyle(.link) }
                    }
                }
            }
            .padding(24)
        }
        .onAppear { Estado.shared.atualizarPendencias(); Companheiro.shared.avaliar() }
    }
}

// MARK: - Tocador

@MainActor
final class Tocador: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = Tocador()
    @Published private(set) var tocando = false
    @Published private(set) var atual: URL?
    private var p: AVAudioPlayer?

    func carregar(_ u: URL) {
        guard atual != u else { return }
        parar()
        p = try? AVAudioPlayer(contentsOf: u)
        p?.delegate = self
        atual = u
    }

    func alternar() {
        guard let p else { return }
        if p.isPlaying { p.pause(); tocando = false } else { p.play(); tocando = true }
    }

    func ir(_ t: TimeInterval) {
        guard let p else { return }
        p.currentTime = max(0, min(t, p.duration))
        p.play(); tocando = true
    }

    var tempo: TimeInterval { p?.currentTime ?? 0 }
    var duracao: TimeInterval { p?.duration ?? 0 }

    func parar() { p?.stop(); tocando = false }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.tocando = false }
    }
}
