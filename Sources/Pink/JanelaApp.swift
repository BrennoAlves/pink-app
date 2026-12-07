import AVFoundation
import AppKit
import SwiftUI

enum Secao: String, CaseIterable, Identifiable {
    case gravacoes, pendencias
    var id: String { rawValue }
    var nome: String { self == .pendencias ? "Pendências" : "Gravações" }
    var icone: String { self == .pendencias ? "checklist" : "waveform" }
}

/// A janela do Pink: pendências do cérebro e as gravações. O Pink em pessoa na lateral, falando.
@MainActor
final class JanelaApp: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = JanelaApp()

    @Published var secao: Secao = .gravacoes
    @Published var gravacao: String?
    /// A janela está de fato na tela (não fechada, minimizada nem coberta). O Pink só se mexe se estiver.
    @Published private(set) var visivel = false

    private(set) var janela: NSWindow?

    func windowDidChangeOcclusionState(_ notification: Notification) {
        visivel = janela?.occlusionState.contains(.visible) ?? false
    }

    /// `semFoco` é só pras fotos de teste: aparece sem ativar o app nem pegar o teclado de quem está digitando.
    func mostrar(_ s: Secao? = nil, gravacao g: String? = nil, semFoco: Bool = false) {
        if let s { secao = s }
        if let g { gravacao = g; secao = .gravacoes }
        if janela == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Pink"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 860, height: 560)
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

    func alternar() {
        if let j = janela, j.isVisible, j.isKeyWindow { j.orderOut(nil) } else { mostrar() }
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
                case .pendencias: PendenciasVista()
                case .gravacoes: ReunioesVista()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Tema.fundo(esquema))
        .ignoresSafeArea()
        .tint(Tema.rosa)
    }
}

// MARK: - Lateral: o Pink, as duas telas e o botão de gravar

struct Lateral: View {
    @ObservedObject var j = JanelaApp.shared
    @ObservedObject var reunioes = Reunioes.shared
    @ObservedObject var estado = Estado.shared
    @ObservedObject var pend = Pendencias.shared
    @ObservedObject var g = Gravador.shared
    @Environment(\.colorScheme) var esquema

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 30) // os três botões da janela
            palco
            VStack(spacing: 2) { ForEach(Secao.allCases) { item($0) } }
                .padding(.horizontal, 10).padding(.top, 6)
            Spacer(minLength: 12)
            gravar
        }
        .frame(width: 230)
        .background(Tema.sutil(esquema).opacity(0.55))
    }

    var fala: String {
        if estado.fase.ativo || estado.fase == .sucesso || estado.fase == .erro { return estado.fala }
        if g.gravando { return g.pausado ? "Pausado. Ninguém tá ouvindo." : estado.fala }
        switch j.secao {
        case .pendencias: return pend.frase
        case .gravacoes:
            let n = reunioes.esperando.count
            if n > 0 { return n == 1 ? "Tem um dossiê esperando a sua canetada." : "\(n) dossiês esperando a sua canetada." }
            return "Tudo que eu ouvi tá guardado aqui."
        }
    }

    /// O Pink e a fala dele. Só se mexe enquanto trabalha: parado, fica parado (e não gasta nada).
    var palco: some View {
        VStack(spacing: 4) {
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
                .frame(maxWidth: 200)
                .id(fala)
                .transition(.scale(scale: 0.95, anchor: .bottom).combined(with: .opacity))
            PinkDesenho(fase: g.gravando && !estado.fase.ativo ? .gravando : estado.fase, animado: j.visivel)
                .frame(width: 124, height: 112)
        }
        .frame(height: 210, alignment: .bottom)
        .frame(maxWidth: .infinity)
        .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.2), value: fala)
    }

    func item(_ s: Secao) -> some View {
        let sel = j.secao == s
        let n = s == .pendencias ? pend.praHoje.count : reunioes.lista.filter { $0.situacao == .esperando || $0.situacao == .erro }.count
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
            if !g.gravando {
                Button { GravadorJanela.shared.comecar(tipo: .voz) } label: {
                    Text("Nota de voz").font(.system(size: 12, weight: .medium)).foregroundStyle(Tema.tinta(esquema).opacity(0.8))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.sutil(esquema).opacity(0.6)))
                }
                .buttonStyle(Apertar())
            }
            Text("\(Prefs.shared.atalhoGravar.texto) reunião  ·  \(Prefs.shared.atalhoVoz.texto) voz  ·  \(Prefs.shared.atalhoJanela.texto) Pink")
                .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
        }
        .padding(12)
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
            PinkDesenho(fase: .parado, animado: false).frame(width: 96, height: 86)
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


// MARK: - Tocador de áudio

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
