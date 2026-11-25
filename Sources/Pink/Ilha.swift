import AppKit
import Combine
import SwiftUI

/// Painel que pode ficar em cima da barra de menu (o AppKit empurra janelas pra baixo dela).
final class IlhaPainel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Pílula preta no topo da tela, estilo Dynamic Island. Não rouba foco, fica acima de tudo, em todos os espaços.
@MainActor
final class Ilha: ObservableObject {
    static let shared = Ilha()

    @Published var expandida = false
    @Published var aberta = false
    @Published var topoNotch: CGFloat = 0
    @Published var larguraNotch: CGFloat = 0
    /// Altura da barra de menu (tela sem notch: a ilha mora dentro dela).
    @Published var alturaMenu: CGFloat = 24
    /// Outro app ligou o microfone: a ilha pergunta se grava. Some sozinha em 20 s.
    @Published var perguntaChamada = false
    /// Mouse em cima: a ilha cresce e mostra tempo, botões e atalhos.
    @Published var hover = false

    private(set) var janela: NSPanel!
    private var sacola = Set<AnyCancellable>()
    private var fechar: DispatchWorkItem?

    let tamanho = NSSize(width: 560, height: 260)

    func montar() {
        let p = IlhaPainel(contentRect: NSRect(origin: .zero, size: tamanho),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 8)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isFloatingPanel = true
        p.acceptsMouseMovedEvents = true
        p.contentView = NSHostingView(rootView: IlhaVista())
        janela = p
        posicionar()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in Ilha.shared.posicionar() }
        }
        // a ilha aparece enquanto o Pink faz algo, no desfecho (que o Estado tira sozinho depois de 3 s)
        // e enquanto o Brenno deixar ela aberta
        Estado.shared.$fase
            .combineLatest($expandida, Prefs.shared.$mostrarIlha, Gravador.shared.$gravando)
            .combineLatest($perguntaChamada, GravadorJanela.shared.$visivel)
            .map { a, pergunta, walkie in
                let (fase, expandida, mostrar, gravando) = a
                // com o gravador aberto na tela, a ilha não repete a gravação
                if pergunta { return true }
                if gravando && !walkie { return true }
                return mostrar && ((fase != .parado && !(gravando && walkie)) || expandida)
            }
            .removeDuplicates()
            .sink { [weak self] v in self?.mudar(v) }
            .store(in: &sacola)
    }

    func posicionar() {
        guard let tela = NSScreen.screens.first, let janela else { return }
        let f = tela.frame
        topoNotch = tela.safeAreaInsets.top
        alturaMenu = max(22, tela.frame.maxY - tela.visibleFrame.maxY)
        if topoNotch > 0, let e = tela.auxiliaryTopLeftArea, let d = tela.auxiliaryTopRightArea {
            larguraNotch = f.width - e.width - d.width
        } else {
            larguraNotch = 0
        }
        janela.setFrame(NSRect(x: f.midX - tamanho.width / 2, y: f.maxY - tamanho.height, width: tamanho.width, height: tamanho.height), display: true)
    }

    private func mudar(_ visivel: Bool) {
        fechar?.cancel()
        if visivel {
            posicionar()
            janela.orderFrontRegardless()
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.68)) { self.aberta = true }
            }
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
                aberta = false
                expandida = false
            }
            let w = DispatchWorkItem { [weak self] in self?.janela.orderOut(nil) }
            fechar = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
        }
    }

    func perguntarSeGrava() {
        guard Prefs.shared.perguntarChamada, !Gravador.shared.gravando else { return }
        perguntaChamada = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.perguntaChamada = false }
    }

    func clicar() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.72)) { expandida.toggle() }
    }
}

struct IlhaVista: View {
    @ObservedObject var estado = Estado.shared
    @ObservedObject var gravador = Gravador.shared
    @ObservedObject var ilha = Ilha.shared

    var topo: CGFloat { ilha.topoNotch }
    /// Com notch a linha fica embaixo dele; sem notch, a pílula cabe na própria barra de menu.
    var linha: CGFloat { topo > 0 ? 34 : ilha.alturaMenu }
    var largura: CGFloat {
        if !ilha.aberta { return max(ilha.larguraNotch, 120) }
        if ilha.expandida { return 480 }
        if ilha.perguntaChamada { return topo > 0 ? max(ilha.larguraNotch + 40, 380) : 360 }
        // pequena por padrão (o Pink, a fala e a onda); com o mouse em cima cresce e mostra tempo e atalhos
        if ilha.hover { return topo > 0 ? max(ilha.larguraNotch + 40, 460) : 440 }
        return topo > 0 ? max(ilha.larguraNotch + 40, 300) : 230
    }
    var altura: CGFloat {
        if !ilha.aberta { return max(topo, 4) }
        return topo + linha + (ilha.expandida ? 132 : 0)
    }
    var corFundo: Color { estado.fase == .erro ? Tema.rosa : .black }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                UnevenRoundedRectangle(bottomLeadingRadius: ilha.expandida ? 26 : 18, bottomTrailingRadius: ilha.expandida ? 26 : 18, style: .continuous)
                    .fill(corFundo)
                    .shadow(color: .black.opacity(ilha.aberta ? 0.35 : 0), radius: 10, y: 4)
                VStack(spacing: 0) {
                    Color.clear.frame(height: topo)
                    linhaPrincipal
                        .frame(height: linha)
                        .padding(.horizontal, 14)
                    if ilha.expandida { expandido.transition(.opacity) }
                }
                .opacity(ilha.aberta ? 1 : 0)
            }
            .frame(width: largura, height: altura)
            .modifier(Tremor(vezes: CGFloat(estado.tremer)))
            .animation(.linear(duration: 0.5), value: estado.tremer)
            .animation(.spring(response: 0.4, dampingFraction: 0.75), value: estado.fase)
            .contentShape(Rectangle())
            .onHover { h in withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { ilha.hover = h } }
            .onTapGesture { ilha.clicar() }
            Spacer(minLength: 0)
        }
        .frame(width: ilha.tamanho.width, height: ilha.tamanho.height, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder var linhaPrincipal: some View {
        if ilha.perguntaChamada {
            HStack(spacing: 9) {
                PinkDesenho(fase: .gravando).frame(width: 30, height: 27)
                Text("Chamada começou. Gravo a reunião?").font(.system(size: 12.5, weight: .medium, design: .rounded)).foregroundStyle(.white)
                Spacer(minLength: 6)
                botaoIlha("Gravar") { ilha.perguntaChamada = false; GravadorJanela.shared.comecar(tipo: .reuniao) }
                botaoIlha("Agora não", claro: false) { ilha.perguntaChamada = false }
            }
        } else {
            linhaNormal
        }
    }

    func botaoIlha(_ t: String, claro: Bool = true, _ acao: @escaping () -> Void) -> some View {
        Button(action: acao) {
            Text(t).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(claro ? .black : .white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(claro ? Color.white : Color.white.opacity(0.18)))
        }
        .buttonStyle(.plain)
    }

    var textoIlha: String {
        if gravador.gravando && gravador.pausado { return "Pausado. Ninguém tá ouvindo." }
        return estado.status
    }

    /// Fechada: só o Pink, a fala e a onda do som. Com o mouse em cima: tempo, botões e atalhos.
    var linhaNormal: some View {
        HStack(spacing: 8) {
            PinkDesenho(fase: gravador.gravando && !estado.fase.ativo ? .gravando : estado.fase)
                .frame(width: 28, height: min(25, linha - 2))
            Text(textoIlha)
                .font(.system(size: topo > 0 ? 12.5 : 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: textoIlha)
            Spacer(minLength: 4)
            if gravador.gravando {
                Medidor(nivel: gravador.pausado ? 0 : gravador.nivel, cor: .white).frame(width: 30, height: min(14, linha - 8))
            }
            if ilha.hover {
                detalhes.transition(.opacity.combined(with: .move(edge: .trailing)))
            } else if !gravador.gravando {
                direitaCompacta
            }
        }
    }

    /// O que só aparece com o mouse em cima.
    @ViewBuilder var detalhes: some View {
        if gravador.gravando {
            HStack(spacing: 8) {
                RelogioGravacao().foregroundStyle(.white).scaleEffect(0.55).frame(width: 46)
                Button { gravador.alternarPausa() } label: { Image(systemName: gravador.pausado ? "play.fill" : "pause.fill") }
                    .buttonStyle(.plain).foregroundStyle(.white).help(gravador.pausado ? "Retomar (espaço no gravador)" : "Pausar (espaço no gravador)")
                Button { GravadorJanela.shared.alternar() } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(.plain).foregroundStyle(.white).help("Parar e mandar pra revisão")
                Button { GravadorJanela.shared.mostrar() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.75)).help("Abrir o gravador (⌘M marca)")
            }
            .font(.system(size: 11))
        } else {
            HStack(spacing: 8) {
                if estado.fase.ativo {
                    Cronometro(inicio: estado.inicio).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                }
                Text("\(Prefs.shared.atalhoBarra.texto) barra · \(Prefs.shared.atalhoVoz.texto) grava")
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    /// Fechada e sem gravar: só um sinal de pronto ou de erro.
    @ViewBuilder var direitaCompacta: some View {
        switch estado.fase {
        case .sucesso: Image(systemName: "checkmark.circle.fill").foregroundStyle(Tema.rosa).font(.system(size: 13))
        case .erro: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white).font(.system(size: 12))
        default:
            if let p = estado.progresso { ProgressView(value: p).progressViewStyle(.linear).tint(Tema.rosa).frame(width: 40) }
        }
    }

    @ViewBuilder var direita: some View { direitaFase }

    @ViewBuilder var direitaFase: some View {
        switch estado.fase {
        case .gravando:
            HStack(spacing: 7) {
                Circle().fill(Color.red).frame(width: 7, height: 7).modifier(Pulsar())
                Medidor(nivel: gravador.nivel, cor: .white).frame(width: 46, height: 14)
                Cronometro(inicio: estado.inicio).foregroundStyle(.white)
            }
        case .sucesso:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Tema.rosa).font(.system(size: 15))
        case .erro:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white).font(.system(size: 13))
        case .parado:
            EmptyView()
        default:
            if let p = estado.progresso {
                ProgressView(value: p).progressViewStyle(.linear).tint(Tema.rosa).frame(width: 60)
            } else {
                Cronometro(inicio: estado.inicio)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    /// Aberta (clique): o que importa agora. Gravando, o controle completo; parado, o resumo do dia.
    var expandido: some View {
        VStack(alignment: .leading, spacing: 10) {
            if gravador.gravando { painelGravando } else { painelDia }
            HStack(spacing: 8) {
                botaoIlha("Abrir o Pink") { Ilha.shared.expandida = false; JanelaApp.shared.mostrar() }
                if !gravador.gravando {
                    botaoIlha("Gravar", claro: false) { Ilha.shared.expandida = false; GravadorJanela.shared.comecar(tipo: .reuniao) }
                }
                botaoIlha("Barra \(Prefs.shared.atalhoBarra.texto)", claro: false) { Ilha.shared.expandida = false; Painel.shared.mostrar() }
                Spacer()
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var painelGravando: some View {
        HStack(alignment: .center, spacing: 14) {
            RelogioGravacao().foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 3) {
                Text(gravador.pausado ? "Pausado" : "Gravando \(GravadorJanela.shared.tipo.nome.lowercased())")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                Text(gravador.marcas.isEmpty ? "⌘M no gravador marca um momento" : "\(gravador.marcas.count) momentos marcados")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
            botaoIlha(gravador.pausado ? "Retomar" : "Pausar", claro: false) { gravador.alternarPausa() }
            botaoIlha("Marcar", claro: false) { GravadorJanela.shared.marcar() }
            botaoIlha("Parar") { GravadorJanela.shared.alternar() }
        }
    }

    /// Uma linha por coisa que pede atenção; nada vazio.
    var painelDia: some View {
        let r = Reunioes.shared
        let linhas: [(String, String)] = {
            var l: [(String, String)] = []
            if !estado.resultadoCurto.isEmpty && estado.fase != .parado { l.append(("sparkles", semLinks(estado.resultadoCurto))) }
            if let g = r.lista.first(where: { r.processando.contains($0.base) }) {
                let p = g.progresso.map { " \(Int($0 * 100))%" } ?? ""
                l.append(("waveform", "\(g.situacao == .transcrevendo ? "Transcrevendo" : "Montando a ata de") \(g.nomeVisivel)\(p)"))
            }
            if !r.esperando.isEmpty { l.append(("tray", "\(r.esperando.count) esperando sua revisão")) }
            if !estado.cobrarHoje.isEmpty { l.append(("exclamationmark.bubble", "\(estado.cobrarHoje.count) pra cobrar hoje: \(estado.cobrarHoje[0].titulo)")) }
            if let a = Radar.shared.aniversarios.first { l.append(("gift", "Aniversário de \(a.nome), \(a.quando)")) }
            if let f = Radar.shared.futebol { l.append(("sportscourt", f.ultimo)) }
            if l.isEmpty { l.append(("checkmark.circle", "Tudo em dia. Nada pedindo atenção agora.")) }
            return l
        }()
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(linhas.prefix(4).enumerated()), id: \.offset) { _, x in
                HStack(spacing: 8) {
                    Image(systemName: x.0).font(.system(size: 11)).foregroundStyle(Tema.rosa).frame(width: 16)
                    Text(x.1).font(.system(size: 12)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                }
            }
        }
    }
}

/// Treme a ilha quando dá erro.
struct Tremor: GeometryEffect {
    var vezes: CGFloat
    var animatableData: CGFloat { get { vezes } set { vezes = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(vezes * .pi * 6), y: 0))
    }
}
