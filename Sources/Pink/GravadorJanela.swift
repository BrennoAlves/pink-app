import AppKit
import SwiftUI

enum TipoGravacao: String, CaseIterable, Identifiable {
    case voz, reuniao
    var id: String { rawValue }
    var nome: String { self == .voz ? "Nota de voz" : "Reunião" }
}

enum SalvarComo { case voz, reuniao, soAudio }

final class GravadorPainel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { MainActor.assumeIsolated { GravadorJanela.shared.esconder() } }
}

/// O gravador estilo walkie-talkie. ⌥⇧R começa uma reunião, ⌥⇧V uma nota de voz.
/// Esc só esconde a janela: a gravação continua e a ilha mostra o ponto vermelho. Nada some sem um segundo clique.
@MainActor
final class GravadorJanela: ObservableObject {
    static let shared = GravadorJanela()

    @Published var tipo: TipoGravacao = .voz
    @Published var titulo = ""
    @Published var anotacoes = ""
    @Published var modelo = ModeloReuniao.geral.rawValue
    @Published var textoMarca = ""
    /// Bloquinho de anotações aberto (botão NOTAS do rádio).
    @Published var anotando = false
    @Published var confirmandoDescarte = false
    @Published var erro: String?
    @Published private(set) var parando = false
    /// A janela do gravador está na tela (a ilha some com a gravação enquanto ela estiver).
    @Published private(set) var visivel = false

    private var janela: GravadorPainel?
    var gravador: Gravador { Gravador.shared }
    /// A janela, pros ganchos de teste fotografarem.
    var janelaDeTeste: NSWindow? { janela }


    func mostrar() {
        if janela == nil {
            let p = GravadorPainel(contentRect: NSRect(x: 0, y: 0, width: 296, height: 480),
                                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .floating
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false // a sombra é do próprio aparelho
            p.hidesOnDeactivate = false
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: GravadorVista())
            p.contentView = host
            if let v = NSScreen.main?.visibleFrame {
                let x = UserDefaults.standard.object(forKey: "gravadorX") as? CGFloat ?? v.maxX - 330
                let y = UserDefaults.standard.object(forKey: "gravadorY") as? CGFloat ?? v.maxY - 560
                p.setFrameOrigin(NSPoint(x: x, y: y))
            }
            NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: p, queue: .main) { _ in
                Task { @MainActor in
                    if let o = GravadorJanela.shared.janela?.frame.origin {
                        UserDefaults.standard.set(o.x, forKey: "gravadorX"); UserDefaults.standard.set(o.y, forKey: "gravadorY")
                    }
                }
            }
            janela = p
        }
        janela?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        visivel = true
    }

    /// Minimiza: a gravação continua e o controle passa pra ilha, lá em cima.
    func esconder() {
        janela?.orderOut(nil)
        visivel = false
        if gravador.gravando { Estado.shared.falar("Tô gravando. O controle tá lá em cima.") }
    }

    func alternarJanela() { visivel ? esconder() : mostrar() }

    /// Canal 1 reunião, canal 2 nota de voz. Gravando não troca.
    func trocarCanal() {
        guard !gravador.gravando else { return }
        tipo = tipo == .reuniao ? .voz : .reuniao
    }

    /// A janela acompanha a altura do conteúdo, presa pelo topo.
    func ajustar(_ h: CGFloat) {
        guard let j = janela, h > 50, abs(j.frame.height - h) > 1 else { return }
        var f = j.frame
        f.origin.y += f.height - h
        f.size.height = h
        j.setFrame(f, display: true)
    }

    /// Abre a janela e começa a gravar.
    func comecar(tipo: TipoGravacao, titulo: String = "") {
        guard !gravador.gravando else { mostrar(); return }
        self.tipo = tipo
        if !titulo.isEmpty { self.titulo = titulo }
        erro = nil
        confirmandoDescarte = false
        mostrar()
        Task {
            do {
                try await gravador.comecar(sufixo: tipo.rawValue, pedacos: tipo == .reuniao)
                Estado.shared.entrar(.gravando)
            } catch {
                erro = error.localizedDescription
                Estado.shared.erro(error.localizedDescription)
            }
        }
    }

    /// Botão grande: grava, ou para salvando como o tipo escolhido.
    func alternar() {
        if gravador.gravando { parar(como: tipo == .reuniao ? .reuniao : .voz) } else { comecar(tipo: tipo) }
    }

    func marcar() {
        gravador.marcar(textoMarca)
        textoMarca = ""
        Estado.shared.falar("Marquei aos \(tempoTexto(gravador.tempo)).")
    }

    /// Para e manda pro lugar certo. Nada vai pro cérebro daqui: tudo cai na revisão.
    func parar(como: SalvarComo) {
        guard gravador.gravando, !parando else { return }
        parando = true
        let t = titulo, a = anotacoes, mod = modelo
        Task {
            defer { parando = false }
            let duracao = gravador.tempo
            let marcas = gravador.marcas
            guard let url = await gravador.parar() else { Estado.shared.entrar(.parado); return }
            let r = Reunioes.shared
            switch como {
            case .voz:
                r.registrar(audio: url, tipo: "voz", titulo: t, duracao: duracao, marcas: marcas, anotacoes: a)
            case .reuniao:
                r.registrar(audio: url, tipo: "reuniao", titulo: t, duracao: duracao, marcas: marcas, anotacoes: a, modelo: mod)
            case .soAudio:
                r.registrar(audio: url, tipo: tipo.rawValue, titulo: t, duracao: duracao, marcas: marcas, anotacoes: a, processar: false)
                Estado.shared.entrar(.sucesso, resultado: "Áudio guardado.", frase: "Guardei o áudio. Fica em Reuniões.")
            }
            titulo = ""; anotacoes = ""; textoMarca = ""
            esconder()
        }
    }

    /// Primeiro clique pede confirmação; o segundo apaga o áudio.
    func descartar() {
        guard confirmandoDescarte else {
            confirmandoDescarte = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.confirmandoDescarte = false }
            return
        }
        confirmandoDescarte = false
        gravador.descartar()
        titulo = ""; anotacoes = ""; textoMarca = ""
        Estado.shared.entrar(.parado)
        Estado.shared.falar("Apaguei. Ninguém ouviu nada.")
        esconder()
    }
}

/// As cores do rádio. Tudo chapado, no mesmo traço do desenho do Pink.
struct PeleRadio {
    var corpo: Color, lado: Color, fenda: Color, detalhe: Color, ponta: Color
    var tecla: Color, teclaLado: Color, teclaTinta: Color
    var falar: Color, falarLado: Color, falarTinta: Color
    var marca: Color

    static let rosa = PeleRadio(corpo: Color(hex: 0xef6f93), lado: Color(hex: 0xc64d72), fenda: Color(hex: 0xc64d72),
                                detalhe: Color(hex: 0x3a2a30), ponta: Color(hex: 0xfbf8f5),
                                tecla: Color(hex: 0xf7bccb), teclaLado: Color(hex: 0xc64d72), teclaTinta: Color(hex: 0x7a2c45),
                                falar: Color(hex: 0xfbf8f5), falarLado: Color(hex: 0xc64d72), falarTinta: Color(hex: 0xe0233f),
                                marca: Color.white.opacity(0.92))
    static let preto = PeleRadio(corpo: Color(hex: 0x2b282e), lado: Color(hex: 0x121114), fenda: Color(hex: 0x121114),
                                 detalhe: Color(hex: 0x46424b), ponta: Color(hex: 0xef6f93),
                                 tecla: Color(hex: 0x46424b), teclaLado: Color(hex: 0x121114), teclaTinta: Color.white.opacity(0.9),
                                 falar: Color(hex: 0xef6f93), falarLado: Color(hex: 0xa63b5c), falarTinta: .white,
                                 marca: Color.white.opacity(0.4))
    static let creme = PeleRadio(corpo: Color(hex: 0xf7f3ef), lado: Color(hex: 0xcfc3ba), fenda: Color(hex: 0xd6cbc3), 
                                 detalhe: Color(hex: 0x3a2a30), ponta: Color(hex: 0xef6f93),
                                 tecla: Color(hex: 0xf7bccb), teclaLado: Color(hex: 0xd98aa2), teclaTinta: Color(hex: 0x7a2c45),
                                 falar: Color(hex: 0xef6f93), falarLado: Color(hex: 0xb9456a), falarTinta: .white,
                                 marca: Color(hex: 0x3a2a30).opacity(0.55))

    static func nome(_ n: String) -> PeleRadio { n == "preto" ? .preto : (n == "creme" ? .creme : .rosa) }
}

/// Tecla de brinquedo: tem lateral e afunda quando aperta.
struct Tecla<F: InsettableShape>: ButtonStyle {
    var forma: F
    var cor: Color
    var lado: Color
    var altura: CGFloat = 5
    func makeBody(configuration: Configuration) -> some View {
        let ap = configuration.isPressed
        configuration.label
            .background(forma.fill(cor))
            .offset(y: ap ? altura - 1 : 0)
            .background(forma.fill(lado).offset(y: altura))
            .padding(.bottom, altura)
            .animation(.easeOut(duration: 0.07), value: ap)
    }
}

/// O gravador é um walkie-talkie de brinquedo do Pink: ele em cima, antena, botão de canal,
/// alto-falante, visor e a tecla grande de falar. O bloquinho de anotações sai por baixo.
struct GravadorVista: View {
    var pele: PeleRadio? = nil
    @ObservedObject var c = GravadorJanela.shared
    @ObservedObject var g = Gravador.shared
    @ObservedObject var estado = Estado.shared
    @ObservedObject var prefs = Prefs.shared

    var p: PeleRadio { pele ?? PeleRadio.nome(prefs.corRadio) }
    static let largura: CGFloat = 252
    static let visorFundo = Color(hex: 0x17151a)
    static let papel = Color(hex: 0xfffdf8)
    static let tintaPapel = Color(hex: 0x2a2520)

    var body: some View {
        VStack(spacing: 0) {
            emCima.zIndex(0)
            corpo.zIndex(1)
            if mostrarBloco { bloco.padding(.horizontal, 14).padding(.top, -16).zIndex(0) }
        }
        .frame(width: GravadorVista.largura)
        .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 30)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geo in Color.clear.preference(key: AlturaChave.self, value: geo.size.height) })
        .onPreferenceChange(AlturaChave.self) { h in c.ajustar(h) }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    var mostrarBloco: Bool { c.anotando || g.gravando || c.erro != nil }

    // MARK: em cima do rádio: antena, o Pink e o botão de canal

    var emCima: some View {
        ZStack(alignment: .bottom) {
            HStack(alignment: .bottom) {
                antena
                Spacer()
                botaoCanal
            }
            .padding(.leading, 26).padding(.trailing, 24)
            // o Pink debruçado atrás do rádio; o corpo do aparelho cobre os pés
            PinkDesenho(fase: g.gravando && !g.pausado ? .gravando : .parado, animado: c.visivel)
                .frame(width: 118, height: 107)
                .offset(x: -14, y: 17)
        }
        .frame(height: 100)
    }

    var antena: some View {
        VStack(spacing: 0) {
            Circle().fill(p.ponta).frame(width: 15, height: 15).padding(.bottom, -3).zIndex(1)
            Capsule().fill(p.detalhe).frame(width: 10, height: 62)
            UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(p.detalhe).frame(width: 20, height: 9)
        }
    }

    /// Botão de canal visto de lado: o pino vai pra esquerda (reunião) ou pra direita (voz).
    var botaoCanal: some View {
        Button { c.trocarCanal() } label: {
            UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6).fill(p.detalhe)
                .frame(width: 40, height: 17)
                .overlay {
                    Capsule().fill(p.ponta).frame(width: 12, height: 6)
                        .offset(x: c.tipo == .reuniao ? -9 : 9)
                        .animation(.spring(response: 0.28, dampingFraction: 0.6), value: c.tipo)
                }
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .help(g.gravando ? "Gravando no canal \(c.tipo.nome.lowercased())" : "Trocar o canal: reunião ou nota de voz")
    }

    // MARK: o aparelho

    var corpo: some View {
        VStack(spacing: 13) {
            HStack(spacing: 7) {
                luz
                Text("PINK").font(.system(size: 13, weight: .black, design: .rounded)).tracking(2.5).foregroundStyle(p.marca)
                Spacer()
                miudo("square.and.pencil", "Anotações, título e tipo de reunião") { c.anotando.toggle() }
                miudo("chevron.down", "Minimiza. A gravação continua. (esc)") { c.esconder() }
            }
            // furinhos do alto-falante, em fileiras desencontradas
            VStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { l in
                    HStack(spacing: 0) {
                        ForEach(0..<(l == 1 ? 15 : 16), id: \.self) { i in
                            if i > 0 { Spacer(minLength: 0) }
                            Circle().fill(p.fenda).frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, l == 1 ? 9 : 2)
                }
            }
            visor
            teclas
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(p.corpo))
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(p.lado).offset(y: 7)
            .shadow(color: .black.opacity(0.32), radius: 13, y: 9))
        .padding(.bottom, 7)
    }

    /// Verde pronto, vermelho piscando gravando, amarelo em pausa.
    var luz: some View {
        let cor: Color = g.gravando ? (g.pausado ? Color(hex: 0xffc83d) : Color(hex: 0xe0233f)) : Color(hex: 0x62d26f)
        return Circle().fill(cor).frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 1))
            .modifier(PulsarSe(ativo: g.gravando && !g.pausado))
    }

    func miudo(_ icone: String, _ ajuda: String, _ acao: @escaping () -> Void) -> some View {
        Button(action: acao) {
            Image(systemName: icone).font(.system(size: 10, weight: .heavy)).foregroundStyle(p.marca)
                .frame(width: 24, height: 24).background(Circle().fill(Color.black.opacity(0.12)))
        }
        .buttonStyle(Apertar()).help(ajuda)
    }

    // MARK: visor

    var visor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Button { c.trocarCanal() } label: {
                    Text(c.tipo == .reuniao ? "CH1 REUNIÃO" : "CH2 VOZ")
                        .font(.system(size: 9.5, weight: .heavy, design: .rounded)).tracking(0.8).foregroundStyle(Tema.rosa)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Tema.rosa.opacity(0.17)))
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                if !g.marcas.isEmpty {
                    Label("\(g.marcas.count)", systemImage: "star.fill").labelStyle(.titleAndIcon)
                        .font(.system(size: 9.5, weight: .heavy, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                }
                situacao
            }
            HStack(alignment: .center, spacing: 10) {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text(tempoTexto(g.tempo)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.white.opacity(g.gravando ? 1 : 0.28))
                }
                Spacer(minLength: 0)
                Medidor(nivel: g.gravando && !g.pausado ? g.nivel : 0).frame(width: 78, height: 26)
            }
            Text(fala).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.72))
                .lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 13).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(GravadorVista.visorFundo))
    }

    @ViewBuilder var situacao: some View {
        let fonte = Font.system(size: 9.5, weight: .heavy, design: .rounded)
        if g.gravando && !g.pausado {
            HStack(spacing: 4) {
                Circle().fill(Color(hex: 0xff4d5e)).frame(width: 6, height: 6).modifier(Pulsar())
                Text("REC").font(fonte).tracking(0.8).foregroundStyle(Color(hex: 0xff4d5e))
            }
        } else if g.gravando {
            Text("PAUSA").font(fonte).tracking(0.8).foregroundStyle(Color(hex: 0xffc83d))
        } else {
            Text("PRONTO").font(fonte).tracking(0.8).foregroundStyle(.white.opacity(0.32))
        }
    }

    var fala: String {
        if c.parando { return "Guardando a fita..." }
        if g.gravando { return g.pausado ? "Pausado. Ninguém tá ouvindo." : estado.fala }
        return c.tipo == .reuniao ? "Aperta que eu monto a ata." : "Fala que eu anoto."
    }

    // MARK: teclas

    var teclas: some View {
        HStack(alignment: .center, spacing: 18) {
            pequena(g.pausado ? "play.fill" : "pause.fill", g.pausado ? "Retomar (⌘P)" : "Pausar (⌘P)") { g.alternarPausa() }
                .keyboardShortcut("p", modifiers: .command)
            Button { c.alternar() } label: {
                Group {
                    if c.parando { ProgressView().controlSize(.small) }
                    else if g.gravando { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white).frame(width: 24, height: 24) }
                    else { Image(systemName: "mic.fill").font(.system(size: 30, weight: .bold)).foregroundStyle(p.falarTinta) }
                }
                .frame(width: 84, height: 84)
            }
            .buttonStyle(Tecla(forma: Circle(), cor: g.gravando ? Color(hex: 0xe0233f) : p.falar,
                               lado: g.gravando ? Color(hex: 0x9c1429) : p.falarLado, altura: 6))
            .disabled(c.parando)
            .keyboardShortcut(.return, modifiers: .command)
            .help(g.gravando ? (c.tipo == .reuniao ? "Parar e montar a ata (⌘↩)" : "Parar e separar os itens (⌘↩)") : "Gravar (⌘↩)")
            pequena("star.fill", "Marcar esse momento (⌘M)") { c.marcar() }
                .keyboardShortcut("m", modifiers: .command)
        }
        .padding(.top, 3)
    }

    func pequena(_ icone: String, _ ajuda: String, _ acao: @escaping () -> Void) -> some View {
        Button(action: acao) {
            Image(systemName: icone).font(.system(size: 15, weight: .bold)).foregroundStyle(p.teclaTinta)
                .frame(width: 46, height: 46)
        }
        .buttonStyle(Tecla(forma: Circle(), cor: p.tecla, lado: p.teclaLado, altura: 4))
        .disabled(!g.gravando)
        .opacity(g.gravando ? 1 : 0.55)
        .help(ajuda)
    }

    // MARK: o bloquinho que sai por baixo

    var bloco: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField(c.tipo == .reuniao ? "Título da reunião" : "Do que é essa nota", text: $c.titulo)
                .textFieldStyle(.plain).font(.system(size: 14, weight: .bold, design: .rounded))
            if c.tipo == .reuniao {
                Menu {
                    ForEach(ModeloReuniao.allCases) { m in Button(m.rawValue) { c.modelo = m.rawValue } }
                } label: {
                    HStack(spacing: 4) {
                        Text(c.modelo).font(.system(size: 10.5, weight: .bold, design: .rounded))
                        Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .heavy))
                    }
                    .foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(Tema.rosa))
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()
                .help("Que reunião é. Muda o que a ata procura.")
            }
            if g.gravando {
                HStack(spacing: 6) {
                    Image(systemName: "star.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Tema.rosa)
                    TextField("marcar esse momento", text: $c.textoMarca)
                        .textFieldStyle(.plain).font(.system(size: 12)).onSubmit { c.marcar() }
                }
                .padding(.horizontal, 9).frame(height: 27)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.05)))
                if !g.marcas.isEmpty {
                    Text(g.marcas.suffix(4).map { tempoTexto($0.t) + ($0.texto.isEmpty ? "" : " " + $0.texto) }.joined(separator: "  ·  "))
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded)).foregroundStyle(Tema.rosa).lineLimit(1)
                }
            }
            ZStack(alignment: .topLeading) {
                if c.anotacoes.isEmpty {
                    Text("Minhas anotações...").font(.system(size: 12.5)).foregroundStyle(GravadorVista.tintaPapel.opacity(0.38))
                        .padding(.leading, 5).allowsHitTesting(false)
                }
                TextEditor(text: $c.anotacoes).font(.system(size: 12.5))
                    .scrollContentBackground(.hidden).frame(minHeight: 40, maxHeight: 110)
            }
            if let e = c.erro { Text(e).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color(hex: 0xe0233f)) }
            if g.gravando {
                Rectangle().fill(Color.black.opacity(0.07)).frame(height: 1)
                HStack {
                    Button("Só guardar o áudio") { c.parar(como: .soAudio) }.foregroundStyle(GravadorVista.tintaPapel.opacity(0.7))
                    Spacer()
                    Button(c.confirmandoDescarte ? "Apagar mesmo?" : "Descartar") { c.descartar() }
                        .foregroundStyle(c.confirmandoDescarte ? Color(hex: 0xe0233f) : GravadorVista.tintaPapel.opacity(0.5))
                }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold, design: .rounded))
            }
        }
        .foregroundStyle(GravadorVista.tintaPapel)
        .tint(Tema.rosa)
        .environment(\.colorScheme, .light)
        .padding(.horizontal, 14).padding(.top, 28).padding(.bottom, 13)
        .background(UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18, style: .continuous).fill(GravadorVista.papel)
            .shadow(color: .black.opacity(0.22), radius: 8, y: 5))
    }
}

/// As três cores lado a lado, pros testes de foto.
struct FolhaRadio: View {
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            GravadorVista(pele: .rosa); GravadorVista(pele: .preto); GravadorVista(pele: .creme)
        }
        .padding(20)
        .background(Color(hex: 0x8d8a93))
    }
}

/// Tempo gravado (sem as pausas), atualizado na tela.
struct RelogioGravacao: View {
    var tamanho: CGFloat = 22
    @ObservedObject var g = Gravador.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Text(tempoTexto(g.tempo))
                .font(.system(size: tamanho, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }
}
