import AVFoundation
import AppKit
import SwiftUI

enum Secao: String, CaseIterable, Identifiable {
    case hoje, reunioes, caixa, conversa, pessoas, historico
    var id: String { rawValue }
    var nome: String {
        switch self {
        case .hoje: return "Hoje"
        case .reunioes: return "Reuniões"
        case .caixa: return "Caixa de revisão"
        case .conversa: return "Conversa"
        case .pessoas: return "Pessoas"
        case .historico: return "Histórico"
        }
    }
    var icone: String {
        switch self {
        case .hoje: return "sun.max.fill"
        case .reunioes: return "waveform"
        case .caixa: return "tray.full.fill"
        case .conversa: return "bubble.left.and.bubble.right.fill"
        case .pessoas: return "person.2.fill"
        case .historico: return "clock.arrow.circlepath"
        }
    }
}

/// A janela normal do Pink (a que abre pela Dock). Mesma cara da barra rápida: fundo escuro neutro, rosa só de acento,
/// e o Pink em pessoa na lateral, falando o que importa em cada tela.
@MainActor
final class JanelaApp: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = JanelaApp()

    @Published var secao: Secao = .hoje
    @Published var gravacao: String?
    @Published var pessoa: String?

    private(set) var janela: NSWindow?

    /// `semFoco` é só pras fotos de teste: aparece sem ativar o app nem pegar o teclado de quem está digitando.
    func mostrar(_ s: Secao? = nil, gravacao g: String? = nil, pessoa p: String? = nil, semFoco: Bool = false) {
        if let s { secao = s }
        if let g { gravacao = g }
        if let p { pessoa = p }
        if janela == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Pink"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 920, height: 600)
            w.contentView = NSHostingView(rootView: AppRaiz())
            w.setFrameAutosaveName("PinkJanela")
            if w.frame.origin == .zero { w.center() }
            w.delegate = self
            janela = w
        }
        Reunioes.shared.recarregar()
        if semFoco { janela?.orderFrontRegardless(); return }
        NSApp.activate(ignoringOtherApps: true)
        janela?.makeKeyAndOrderFront(nil)
    }
}

struct AppRaiz: View {
    @ObservedObject var j = JanelaApp.shared
    @Environment(\.colorScheme) var esquema

    var body: some View {
        HStack(spacing: 0) {
            Lateral()
            Rectangle().fill(Tema.linha(esquema)).frame(width: 1)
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
        .background(Tema.fundo(esquema))
        .ignoresSafeArea()
        .tint(Tema.rosa)
    }
}

// MARK: - Lateral: o Pink, as telas e o botão de gravar

struct Lateral: View {
    @ObservedObject var j = JanelaApp.shared
    @ObservedObject var reunioes = Reunioes.shared
    @ObservedObject var estado = Estado.shared
    @ObservedObject var c = Companheiro.shared
    @ObservedObject var g = Gravador.shared
    @Environment(\.colorScheme) var esquema

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 30) // os três botões da janela
            palco
            VStack(spacing: 2) {
                ForEach(Secao.allCases) { item($0) }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            Spacer(minLength: 12)
            gravar
        }
        .frame(width: 240)
        .background(Tema.sutil(esquema).opacity(0.55))
    }

    /// O Pink e a fala dele. É a única coisa "barulhenta" da janela; o resto fica quieto.
    var palco: some View {
        let fala = estado.fase.ativo ? estado.fala : c.falaDaJanela(j.secao)
        return VStack(spacing: 4) {
            Text(fala)
                .font(Tema.fala)
                .foregroundStyle(Color(hex: 0x221f24))
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white)
                    .shadow(color: .black.opacity(0.18), radius: 5, y: 2))
                .overlay(alignment: .bottom) { Triangulo().fill(Color.white).frame(width: 12, height: 7).offset(x: 14, y: 6) }
                .frame(maxWidth: 208)
                .id(fala)
                .transition(.scale(scale: 0.95, anchor: .bottom).combined(with: .opacity))
            Bicho(humor: c.humor, fase: estado.fase.ativo ? estado.fase : c.humor.fase, ganhos: c.acessorios, pilha: estado.pendenciasAbertas ?? 0)
                .frame(width: 128, height: 116)
        }
        .frame(height: 216, alignment: .bottom)
        .frame(maxWidth: .infinity)
        .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.2), value: fala)
        .contentShape(Rectangle())
        .onTapGesture { j.secao = .conversa }
        .help("Clica pra conversar comigo")
    }

    func item(_ s: Secao) -> some View {
        let sel = j.secao == s
        let n = selo(s)
        return Button { j.secao = s } label: {
            HStack(spacing: 10) {
                Image(systemName: s.icone)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(sel ? Color.white : Tema.tinta(esquema).opacity(0.75))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(sel ? Tema.rosa : Tema.sutil(esquema)))
                Text(s.nome)
                    .font(.system(size: 13.5, weight: sel ? .semibold : .medium))
                    .foregroundStyle(Tema.tinta(esquema).opacity(sel ? 1 : 0.85))
                Spacer(minLength: 4)
                if n > 0 {
                    Text("\(n)").font(.system(size: 11, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(Capsule().fill(Tema.rosa))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(sel ? Tema.sutil(esquema) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var gravar: some View {
        VStack(spacing: 8) {
            Button {
                g.gravando ? GravadorJanela.shared.mostrar() : GravadorJanela.shared.comecar(tipo: .reuniao)
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(Color.red).frame(width: 9, height: 9).modifier(PulsarSe(ativo: g.gravando && !g.pausado))
                    if g.gravando {
                        Text(g.pausado ? "Pausado" : "Gravando").font(.system(size: 13, weight: .semibold))
                        RelogioGravacao(tamanho: 13)
                    } else {
                        Text("Gravar reunião").font(.system(size: 13, weight: .semibold))
                    }
                }
                .foregroundStyle(Tema.tinta(esquema))
                .frame(maxWidth: .infinity).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tema.sutil(esquema)))
            }
            .buttonStyle(Apertar())
            HStack(spacing: 8) {
                atalho("Nota de voz", Prefs.shared.atalhoVoz.texto) { GravadorJanela.shared.comecar(tipo: .voz) }
                atalho("Barra", Prefs.shared.atalhoBarra.texto) { Painel.shared.mostrar() }
            }
        }
        .padding(12)
    }

    func atalho(_ nome: String, _ tecla: String, _ acao: @escaping () -> Void) -> some View {
        Button(action: acao) {
            VStack(spacing: 1) {
                Text(nome).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema).opacity(0.85))
                Text(tecla).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.sutil(esquema).opacity(0.6)))
        }
        .buttonStyle(Apertar())
    }

    func selo(_ s: Secao) -> Int {
        switch s {
        case .hoje: return estado.cobrarHoje.count
        case .reunioes: return reunioes.lista.filter { $0.situacao == .esperando || $0.situacao == .erro }.count
        case .caixa: return Revisoes.todas().filter { $0.gravacao == nil }.count
        default: return 0
        }
    }
}

struct PulsarSe: ViewModifier {
    var ativo: Bool
    func body(content: Content) -> some View {
        if ativo { content.modifier(Pulsar()) } else { content }
    }
}

// MARK: - peças comuns da janela

/// Título de tela: grande, arredondado, com uma linha de apoio.
struct Cabecalho: View {
    var titulo: String
    var sub: String = ""
    @Environment(\.colorScheme) var esquema
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(titulo).font(.system(size: 27, weight: .bold, design: .rounded)).foregroundStyle(Tema.tinta(esquema))
            if !sub.isEmpty { Text(sub).font(.system(size: 13)).foregroundStyle(.secondary) }
        }
    }
}

/// Rótulo de bloco, igual ao da barra, com contagem.
struct Rotulo: View {
    var t: String
    var n: Int? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text(t.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.4).foregroundStyle(.secondary)
            if let n, n > 0 {
                Text("\(n)").font(.system(size: 10.5, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Tema.rosa)
            }
        }
    }
}

/// Bloco com rótulo em cima e o conteúdo numa caixa sutil (o mesmo desenho de "Minhas anotações" na barra).
struct Cartao<C: View>: View {
    var titulo: String
    var icone: String = ""
    var n: Int? = nil
    @ViewBuilder var conteudo: C
    @Environment(\.colorScheme) var esquema
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rotulo(t: titulo, n: n).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 8) { conteudo }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tema.sutil(esquema)))
        }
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

/// Link de texto no rosa do Pink (o .link do sistema sai azul).
struct LinkPink: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(Tema.rosa).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Campo de uma linha pra pedir algo ao Pink (dentro de um bloco).
struct CampoPedido: View {
    var dica: String
    @Binding var texto: String
    var botao: String
    var ocupado = false
    var acao: () -> Void
    @Environment(\.colorScheme) var esquema
    var body: some View {
        HStack(spacing: 8) {
            TextField(dica, text: $texto).textFieldStyle(.plain).font(.system(size: 13)).onSubmit(acao)
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.fundo(esquema)))
            if ocupado { ProgressView().controlSize(.small) }
            BotaoPink(titulo: botao, primario: !texto.isEmpty, acao: acao).disabled(texto.isEmpty || ocupado).opacity(texto.isEmpty ? 0.6 : 1)
        }
    }
}

/// Campo de busca na cara do Pink.
struct CampoBusca: View {
    var dica: String
    @Binding var texto: String
    @Environment(\.colorScheme) var esquema
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TextField(dica, text: $texto).textFieldStyle(.plain).font(.system(size: 13))
            if !texto.isEmpty {
                Button { texto = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Tema.sutil(esquema)))
    }
}

/// Quadradinho com a inicial de uma pessoa ou nota.
struct Inicial: View {
    var nome: String
    var destaque = false
    var lado: CGFloat = 26
    @Environment(\.colorScheme) var esquema
    var body: some View {
        Text(String(nome.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
            .font(.system(size: lado * 0.46, weight: .bold, design: .rounded))
            .foregroundStyle(destaque ? Color.white : Tema.tinta(esquema).opacity(0.8))
            .frame(width: lado, height: lado)
            .background(RoundedRectangle(cornerRadius: lado * 0.27, style: .continuous).fill(destaque ? Tema.rosa : Tema.sutil(esquema)))
    }
}

/// Tela vazia com o Pink e uma frase dele.
struct Vazio: View {
    var frase: String
    var sub: String = ""
    var body: some View {
        VStack(spacing: 8) {
            PinkDesenho(fase: .parado).frame(width: 96, height: 86)
            Text(frase).font(.system(size: 15, weight: .semibold, design: .rounded))
            if !sub.isEmpty { Text(sub).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}

extension SituacaoGravacao {
    var cor: Color {
        switch self {
        case .esperando: return Tema.rosa
        case .erro: return .red
        case .salva: return .green
        case .transcrevendo, .montando, .gravando, .pausada: return .orange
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

/// Texto de nota: markdown leve e os "- " do começo da linha viram marcadores.
func textoNota(_ s: String) -> Text {
    let linhas = s.components(separatedBy: "\n").map { l -> String in
        let t = l.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("- ") { return (l.hasPrefix("  ") ? "      ◦  " : "•  ") + t.dropFirst(2) }
        return l
    }
    return textoMD(linhas.joined(separator: "\n"))
}

/// Seções "## Título" de uma nota, na ordem.
func secoesDaNota(_ t: String) -> [(titulo: String, texto: String)] {
    var saida: [(String, String)] = []
    var titulo = ""
    var buf: [String] = []
    for l in t.components(separatedBy: "\n") {
        if l.hasPrefix("## ") {
            if !titulo.isEmpty { saida.append((titulo, buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))) }
            titulo = String(l.dropFirst(3)); buf = []
        } else if !titulo.isEmpty { buf.append(l) }
    }
    if !titulo.isEmpty { saida.append((titulo, buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))) }
    return saida
}

/// "quarta-feira, 25 de novembro" com só a primeira letra maiúscula.
func dataPorExtenso(_ d: Date = Date()) -> String {
    let s = Hoje.formatar(d, "EEEE, d 'de' MMMM")
    return s.prefix(1).uppercased() + s.dropFirst()
}

/// "2026-11-25" vira "hoje", "amanhã", "ontem" ou "25/11".
func dataCurta(_ iso: String, hoje: Date = Date()) -> String {
    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.locale = Locale(identifier: "pt_BR")
    guard let d = df.date(from: String(iso.prefix(10))) else { return iso }
    let cal = Calendar.current
    let dias = cal.dateComponents([.day], from: cal.startOfDay(for: hoje), to: cal.startOfDay(for: d)).day ?? 0
    switch dias {
    case 0: return "hoje"
    case 1: return "amanhã"
    case -1: return "ontem"
    default: return Hoje.formatar(d, cal.component(.year, from: d) == cal.component(.year, from: hoje) ? "dd/MM" : "dd/MM/yy")
    }
}

/// Tira as aspas que às vezes vêm em volta do próximo passo.
func semAspas(_ s: String) -> String {
    var t = s.trimmingCharacters(in: .whitespaces)
    let aspas: Set<Character> = ["\"", "“", "”", "'"]
    if t.count > 1, let a = t.first, let b = t.last, aspas.contains(a), aspas.contains(b) { t = String(t.dropFirst().dropLast()) }
    return t
}

/// "Bruno Gomes,Otávio" vira "Bruno Gomes, Otávio".
func nomesBonitos(_ com: String) -> String {
    com.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
}

func ehPessoa(_ nome: String) -> Bool {
    let base = Prefs.shared.cofre + "/Pessoas/"
    return FileManager.default.fileExists(atPath: base + nome + ".md") || FileManager.default.fileExists(atPath: base + "Provisórias/" + nome + ".md")
}

// MARK: - Hoje

struct HojeVista: View {
    @ObservedObject var estado = Estado.shared
    @ObservedObject var radar = Radar.shared
    @ObservedObject var c = Companheiro.shared
    @ObservedObject var reunioes = Reunioes.shared
    @ObservedObject var m = PainelModelo.shared
    @State private var sobre: String?
    @State private var todasNovidades = false
    @Environment(\.colorScheme) var esquema

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Cabecalho(titulo: dataPorExtenso(), sub: resumo)
                HStack(alignment: .top, spacing: 26) {
                    VStack(alignment: .leading, spacing: 24) {
                        cobrar
                        novidades
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 20) {
                        placar
                        esperando
                        aniversarios
                    }
                    .frame(width: 300)
                }
            }
            .padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 30)
        }
        .onAppear { Estado.shared.atualizarPendencias(); Companheiro.shared.avaliar() }
    }

    var resumo: String {
        var p: [String] = []
        if let n = estado.pendenciasAbertas { p.append(n == 1 ? "1 pendência com você" : "\(n) pendências com você") }
        let esp = reunioes.esperando.count
        if esp > 0 { p.append("\(esp) esperando revisão") }
        if !c.novidades.isEmpty { p.append("\(c.novidades.count) novidades no cérebro") }
        return p.joined(separator: ", ")
    }

    // MARK: cobrar hoje

    var cobrar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rotulo(t: "Pra hoje", n: estado.cobrarHoje.count).padding(.leading, 8)
            if estado.cobrarHoje.isEmpty {
                Text("Nada com o seu nome hoje. Estranho, mas aceito.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).padding(.leading, 8).padding(.top, 2)
            }
            ForEach(estado.cobrarHoje) { p in linhaCobrar(p) }
            ComOutrasPessoas().padding(.top, 10)
        }
    }

    func linhaCobrar(_ p: Pendencia) -> some View {
        let cobrada = m.cobradas.contains(p.id)
        let pessoas = p.com.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return HStack(spacing: 11) {
            Inicial(nome: pessoas.first ?? p.titulo, destaque: !cobrada)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.titulo).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema).opacity(cobrada ? 0.5 : 1))
                    .strikethrough(cobrada).lineLimit(1)
                Text((p.cobrarAgora ? "cobrar hoje, bola com " : "") + pessoas.joined(separator: ", ") + (p.proximo.isEmpty ? "" : "  ·  " + semAspas(p.proximo)))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if cobrada {
                Chip(texto: "cobrado", cor: .green)
            } else if sobre == p.id {
                BotaoPink(titulo: "Rascunho") { abrir(p, rascunho: true) }
                BotaoPink(titulo: "Cobrei", primario: true) { m.cobrei(p); Companheiro.shared.alimentar() }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(sobre == p.id ? Tema.sutil(esquema) : .clear))
        .contentShape(Rectangle())
        .onHover { h in sobre = h ? p.id : (sobre == p.id ? nil : sobre) }
        .onTapGesture { abrir(p, rascunho: false) }
    }

    /// Abre a pendência na barra rápida (lá tem rascunho, cobrei e resolvida).
    func abrir(_ p: Pendencia, rascunho: Bool) {
        Painel.shared.mostrar(.pendencias)
        m.texto = p.titulo
        m.carregarPendencias()
        if rascunho { m.rascunho(p) }
    }

    // MARK: novidades

    var grupos: [(nota: String, linhas: [String])] {
        var ordem: [String] = []
        var mapa: [String: [String]] = [:]
        for l in c.novidades {
            if mapa[l.nota] == nil { ordem.append(l.nota) }
            mapa[l.nota, default: []].append(l.texto)
        }
        return ordem.map { ($0, mapa[$0] ?? []) }
    }

    var novidades: some View {
        let g = grupos
        let mostrar = todasNovidades ? g : Array(g.prefix(5))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Rotulo(t: "Entrou no cérebro hoje", n: c.novidades.count).padding(.leading, 8)
                Spacer()
                if !c.novidadesNaoVistas.isEmpty {
                    Button("Marcar como visto") { c.marcarNovidadesVistas() }.buttonStyle(LinkPink()).font(.system(size: 11.5, weight: .medium))
                }
            }
            if g.isEmpty {
                Text("Nada novo ainda. O cofre tá quieto.").font(.system(size: 13)).foregroundStyle(.secondary).padding(.leading, 8)
            }
            ForEach(mostrar, id: \.nota) { grupo in
                HStack(alignment: .top, spacing: 11) {
                    Inicial(nome: grupo.nota)
                    VStack(alignment: .leading, spacing: 4) {
                        Button(grupo.nota) {
                            if ehPessoa(grupo.nota) { JanelaApp.shared.mostrar(.pessoas, pessoa: grupo.nota) } else { m.abrirNota(grupo.nota) }
                        }
                        .buttonStyle(.plain).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Tema.tinta(esquema))
                        ForEach(Array(grupo.linhas.prefix(todasNovidades ? 20 : 2).enumerated()), id: \.offset) { _, t in
                            textoMD(t).font(.system(size: 12.5)).foregroundStyle(Tema.tinta(esquema).opacity(0.75))
                                .lineLimit(todasNovidades ? nil : 2).lineSpacing(2)
                        }
                        if !todasNovidades && grupo.linhas.count > 2 {
                            Text("e mais \(grupo.linhas.count - 2)").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
            }
            if g.count > 5 || g.contains(where: { $0.linhas.count > 2 }) {
                Button(todasNovidades ? "Mostrar menos" : "Ver tudo que entrou") { todasNovidades.toggle() }
                    .buttonStyle(LinkPink()).font(.system(size: 12, weight: .medium)).padding(.leading, 8)
            }
        }
    }

    // MARK: lateral direita

    var placar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rotulo(t: "Timão").padding(.leading, 4)
            VStack(alignment: .leading, spacing: 10) {
                if let f = radar.futebol {
                    if let p = Placar(f.ultimo) {
                        VStack(spacing: 4) {
                            linhaPlacar(p.casa, p.golsCasa, ganhou: p.golsCasa > p.golsFora)
                            linhaPlacar(p.fora, p.golsFora, ganhou: p.golsFora > p.golsCasa)
                        }
                        if !p.resto.isEmpty { Text(p.resto).font(.system(size: 11)).foregroundStyle(.secondary) }
                    } else {
                        Text(f.ultimo).font(.system(size: 13, weight: .semibold))
                    }
                    Text(f.zoeira).font(.system(size: 12.5)).foregroundStyle(Tema.tinta(esquema).opacity(0.85)).lineSpacing(2)
                    if !f.proximo.isEmpty {
                        Text("Próximo: \(f.proximo)").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Ainda não vi o jogo. Já já eu fuço.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tema.sutil(esquema)))
            .overlay(alignment: .top) { Listras().frame(height: 5).clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous)) }
        }
    }

    func linhaPlacar(_ time: String, _ gols: Int, ganhou: Bool) -> some View {
        HStack {
            Text(time).font(.system(size: 14, weight: ganhou ? .bold : .medium, design: .rounded))
                .foregroundStyle(Tema.tinta(esquema).opacity(ganhou ? 1 : 0.6)).lineLimit(1)
            Spacer()
            Text("\(gols)").font(.system(size: 26, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundStyle(Tema.tinta(esquema).opacity(ganhou ? 1 : 0.5))
        }
    }

    var esperando: some View {
        let outras = Revisoes.todas().filter { $0.gravacao == nil }
        return VStack(alignment: .leading, spacing: 6) {
            Rotulo(t: "Esperando você", n: reunioes.esperando.count + outras.count).padding(.leading, 4)
            if reunioes.esperando.isEmpty && outras.isEmpty {
                Text("Caixa limpa. O rato agradece.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            ForEach(reunioes.esperando) { g in
                Button { JanelaApp.shared.mostrar(.reunioes, gravacao: g.base) } label: {
                    Linha(letra: g.ehReuniao ? "R" : "V", titulo: g.nomeVisivel, sub: g.ehReuniao ? "ata pra revisar" : "itens pra revisar", atencao: true)
                }.buttonStyle(.plain)
            }
            if !outras.isEmpty {
                Button { JanelaApp.shared.mostrar(.caixa) } label: {
                    Linha(letra: "A", titulo: "\(outras.count) de anotar ou colar", sub: "na caixa de revisão", atencao: true)
                }.buttonStyle(.plain)
            }
        }
    }

    var aniversarios: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rotulo(t: "Aniversários da semana", n: radar.aniversarios.count).padding(.leading, 4)
            if radar.aniversarios.isEmpty {
                Text("Ninguém sopra velinha essa semana.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            ForEach(radar.aniversarios) { a in
                Button { JanelaApp.shared.mostrar(.pessoas, pessoa: a.nome) } label: {
                    Linha(letra: String(a.nome.prefix(1)), titulo: a.nome, atalho: a.quando, atencao: a.faltam == 0)
                }.buttonStyle(.plain)
            }
        }
    }
}

/// "Corinthians 4 x 0 Botafogo, 18/11, Brasileirão" em pedaços.
struct Placar: Equatable {
    var casa: String, fora: String, golsCasa: Int, golsFora: Int, resto: String

    init?(_ s: String) {
        guard let r = s.range(of: #"\s(\d+)\s*x\s*(\d+)\s"#, options: .regularExpression) else { return nil }
        let nums = s[r].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard nums.count == 2 else { return nil }
        casa = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        let depois = s[r.upperBound...]
        let partes = depois.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        fora = partes.first ?? ""
        resto = partes.count > 1 ? partes[1] : ""
        golsCasa = nums[0]; golsFora = nums[1]
        if casa.isEmpty || fora.isEmpty { return nil }
    }
}

/// Listras preto e branco (o Timão).
struct Listras: View {
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(0..<Int(g.size.width / 10) + 1, id: \.self) { i in
                    Rectangle().fill(i % 2 == 0 ? Color.black : Color.white).frame(width: 10)
                }
            }
        }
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
