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
    /// Outro app ligou o microfone: a ilha pergunta se grava. Some quando a chamada acaba ou o Brenno responde.
    @Published var perguntaChamada = false
    /// Mouse em cima: a ilha cresce e mostra tempo, botões e atalhos.
    @Published var hover = false
    /// O que o Pink fala parado. Troca de tempos em tempos, com uma mexidinha.
    @Published private(set) var frase = "Tô de olho."
    /// Uns segundos de animação quando ele solta uma gracinha. Parado, o desenho fica parado (não gasta nada).
    @Published private(set) var animando = false
    private var relogioGracinha: Timer?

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
        // a ilha só aparece quando tem o que mostrar: gravando, transcrevendo ou montando a ata,
        // o desfecho (3 s) e a pergunta de chamada. Parado, o Pink fica só no ícone da barra de menu.
        Estado.shared.$fase
            .combineLatest(Prefs.shared.$mostrarIlha, Gravador.shared.$gravando, $perguntaChamada)
            .map { fase, mostrar, gravando, pergunta in pergunta || (mostrar && (gravando || fase != .parado)) }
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
    }

    func chamadaAcabou() { perguntaChamada = false }

    /// Solta uma frase nova e se mexe uns segundos. Roda a cada 20 min e quando as pendências mudam.
    func gracinha() {
        frase = Ilha.sortearFrase(atual: frase)
        guard janela?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        animando = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.animando = false }
    }

    func ligarGracinhas() {
        relogioGracinha?.invalidate()
        relogioGracinha = Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { _ in
            Task { @MainActor in Ilha.shared.gracinha() }
        }
        Pendencias.shared.$total.removeDuplicates().dropFirst()
            .sink { _ in DispatchQueue.main.async { Ilha.shared.gracinha() } }
            .store(in: &sacola)
    }

    static let frasesSoltas = ["Tô de olho.", "Ninguém fala nada que eu não escute.", "Esfregando as patinhas...", "Pronto pra espionar.",
                               "O dossiê tá em dia.", "Quieto, mas ouvindo.", "Chama que eu gravo.", "Tramando o próximo golpe..."]

    static func sortearFrase(atual: String) -> String {
        let p = Pendencias.shared
        var opcoes = frasesSoltas
        let cobrar = p.praHoje.filter(\.cobrarAgora).count
        let hoje = p.praHoje.count
        if cobrar > 0 { opcoes += ["\(cobrar) te devendo. Bora infernizar?", "\(cobrar) na lista negra de hoje."] }
        if hoje > 0 { opcoes += ["\(hoje) com o seu nome pra hoje.", "Hoje tem \(hoje). Eu só aponto."] }
        let esp = Reunioes.shared.esperando.count
        if esp > 0 { opcoes += [esp == 1 ? "Um dossiê esperando sua canetada." : "\(esp) dossiês esperando sua canetada."] }
        return opcoes.filter { $0 != atual }.randomElement() ?? atual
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
        if ilha.perguntaChamada { return topo > 0 ? max(ilha.larguraNotch + 40, 470) : 460 }
        // pequena por padrão (o Pink, a fala e a onda); com o mouse em cima cresce e mostra tempo e atalhos
        if ilha.hover { return topo > 0 ? max(ilha.larguraNotch + 40, 460) : 440 }
        return topo > 0 ? max(ilha.larguraNotch + 40, 300) : 230
    }
    var altura: CGFloat {
        if !ilha.aberta { return max(topo, 4) }
        return topo + linha + (ilha.expandida ? alturaAberta : 0)
    }
    /// A ilha aberta tem a altura do que mostra: nada de caixa preta sobrando.
    var alturaAberta: CGFloat {
        if gravador.gravando { return 82 }
        return CGFloat(min(linhasDoDia.count, 4)) * 30 + 46
    }
    var corFundo: Color { estado.fase == .erro ? Tema.rosa : .black }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if topo == 0 && !ilha.expandida {
                    // sem notch: uma pílula dentro da barra de menu, sem ficar pendurada
                    Capsule(style: .continuous).fill(corFundo).padding(.vertical, 2)
                } else {
                    UnevenRoundedRectangle(bottomLeadingRadius: ilha.expandida ? 26 : 18, bottomTrailingRadius: ilha.expandida ? 26 : 18, style: .continuous)
                        .fill(corFundo)
                        .shadow(color: .black.opacity(ilha.aberta ? 0.35 : 0), radius: 10, y: 4)
                }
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
                PinkDesenho(fase: .gravando, animado: ilha.aberta).frame(width: 30, height: 27)
                Text(DetectorChamada.shared.app.map { "Chamada no \($0). Gravo?" } ?? "Chamada começou. Gravo a reunião?").font(.system(size: 12.5, weight: .medium, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 6)
                botaoIlha("Gravar") { ilha.perguntaChamada = false; Notificacoes.limpar(); GravadorJanela.shared.comecar(tipo: .reuniao) }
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
        if !gravador.gravando && estado.fase == .parado { return ilha.frase }
        return estado.status
    }

    /// Parado, o Pink só se mexe quando solta uma gracinha.
    var faseDoPink: Fase {
        if gravador.gravando && !estado.fase.ativo { return .gravando }
        if estado.fase == .parado && ilha.animando { return .pensando }
        return estado.fase
    }

    /// Fechada: só o Pink, a fala e a onda do som. Com o mouse em cima: tempo, botões e atalhos.
    var linhaNormal: some View {
        HStack(spacing: 8) {
            PinkDesenho(fase: faseDoPink, animado: ilha.aberta)
                .frame(width: topo > 0 ? 28 : 22, height: topo > 0 ? 25 : max(14, linha - 8))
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

    /// Botãozinho redondo da ilha.
    func bolinha(_ icone: String, ajuda: String, destaque: Bool = false, _ acao: @escaping () -> Void) -> some View {
        Button(action: acao) {
            Image(systemName: icone).font(.system(size: 9.5, weight: .bold)).foregroundStyle(destaque ? Color.black : Color.white)
                .frame(width: 20, height: 20).background(Circle().fill(destaque ? Color.white : Color.white.opacity(0.18)))
        }
        .buttonStyle(Apertar()).help(ajuda)
    }

    /// O que só aparece com o mouse em cima.
    @ViewBuilder var detalhes: some View {
        if gravador.gravando {
            HStack(spacing: 6) {
                RelogioGravacao(tamanho: 12.5).foregroundStyle(.white).padding(.trailing, 2)
                bolinha(gravador.pausado ? "play.fill" : "pause.fill", ajuda: gravador.pausado ? "Retomar" : "Pausar") { gravador.alternarPausa() }
                bolinha("mappin", ajuda: "Marcar esse momento") { GravadorJanela.shared.marcar() }
                bolinha("stop.fill", ajuda: "Parar e mandar pra revisão", destaque: true) { GravadorJanela.shared.alternar() }
                bolinha("chevron.down", ajuda: "Abrir o gravador") { GravadorJanela.shared.mostrar() }
            }
        } else {
            HStack(spacing: 6) {
                if estado.fase.ativo {
                    Cronometro(inicio: estado.inicio).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                }
                bolinha("record.circle", ajuda: "Gravar reunião (\(Prefs.shared.atalhoGravar.texto))", destaque: true) { GravadorJanela.shared.comecar(tipo: .reuniao) }
                bolinha("mic.fill", ajuda: "Nota de voz (\(Prefs.shared.atalhoVoz.texto))") { GravadorJanela.shared.comecar(tipo: .voz) }
                bolinha("checklist", ajuda: "Pendências") { JanelaApp.shared.mostrar(.pendencias) }
                bolinha("waveform", ajuda: "Gravações (\(Prefs.shared.atalhoJanela.texto))") { JanelaApp.shared.mostrar(.gravacoes) }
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
        VStack(alignment: .leading, spacing: 8) {
            if gravador.gravando { painelGravando } else { painelDia }
            if !gravador.gravando {
                HStack(spacing: 6) {
                    botaoIlha("Abrir o Pink") { fecharE { JanelaApp.shared.mostrar() } }
                    botaoIlha("Gravar", claro: false) { fecharE { GravadorJanela.shared.comecar(tipo: .reuniao) } }
                    Spacer()
                    Text(Prefs.shared.atalhoJanela.texto + " abre o Pink").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                }
                .padding(.horizontal, 6)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func fecharE(_ acao: () -> Void) { Ilha.shared.expandida = false; acao() }

    var painelGravando: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                RelogioGravacao(tamanho: 26).foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text(gravador.pausado ? "Pausado" : "Gravando \(GravadorJanela.shared.tipo.nome.lowercased())")
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    Text(gravador.marcas.isEmpty ? "nenhum momento marcado" : (gravador.marcas.count == 1 ? "1 momento marcado" : "\(gravador.marcas.count) momentos marcados"))
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Medidor(nivel: gravador.pausado ? 0 : gravador.nivel, cor: .white).frame(width: 90, height: 22)
            }
            HStack(spacing: 6) {
                botaoIlha("Parar e revisar") { GravadorJanela.shared.alternar() }
                botaoIlha(gravador.pausado ? "Retomar" : "Pausar", claro: false) { gravador.alternarPausa() }
                botaoIlha("Marcar", claro: false) { GravadorJanela.shared.marcar() }
                Spacer()
                botaoIlha("Abrir o gravador", claro: false) { fecharE { GravadorJanela.shared.mostrar() } }
            }
        }
        .padding(.horizontal, 6)
    }

    struct LinhaDia: Identifiable {
        var letra: String
        var texto: String
        var destaque = false
        var secao: Secao?
        var id: String { letra + texto }
    }

    /// Uma linha por coisa que pede atenção, na mesma cara das linhas da barra.
    var linhasDoDia: [LinhaDia] {
        let r = Reunioes.shared
        var l: [LinhaDia] = []
        if let g = r.lista.first(where: { r.processando.contains($0.base) }) {
            let p = g.andamento.map { ", \($0.texto)" } ?? ""
            l.append(LinhaDia(letra: "R", texto: "\(g.situacao == .transcrevendo ? "Transcrevendo" : "Montando a ata de") \(g.nomeVisivel)\(p)", secao: .gravacoes))
        }
        if !r.esperando.isEmpty {
            l.append(LinhaDia(letra: "\(r.esperando.count)", texto: r.esperando.count == 1 ? "\(r.esperando[0].nomeVisivel) esperando sua revisão" : "gravações esperando sua revisão",
                              destaque: true, secao: .gravacoes))
        }
        let hoje = Pendencias.shared.praHoje
        if !hoje.isEmpty {
            l.append(LinhaDia(letra: "\(hoje.count)", texto: "pra hoje, começando por \(hoje[0].titulo)", destaque: true, secao: .pendencias))
        }
        if l.isEmpty { l.append(LinhaDia(letra: "✓", texto: "Tudo em dia. Nada pedindo atenção agora.")) }
        return l
    }

    var painelDia: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(linhasDoDia.prefix(4)) { x in
                Button { if let s = x.secao { fecharE { JanelaApp.shared.mostrar(s) } } } label: {
                    HStack(spacing: 9) {
                        Text(x.letra).font(.system(size: 11, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.white).frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(x.destaque ? Tema.rosa : Color.white.opacity(0.14)))
                        Text(x.texto).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6).frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
