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
            let p = GravadorPainel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 520),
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

/// O gravador com cara de walkie-talkie: antena, botão de canal (reunião ou voz), luz, grade do alto-falante
/// com o Pink colado de adesivo, visor de LCD, o botão grande de falar e os botões de borracha.
/// Embaixo, um bloquinho preso no aparelho pras anotações, o tipo de reunião e como encerrar.
struct GravadorVista: View {
    @ObservedObject var c = GravadorJanela.shared
    @ObservedObject var g = Gravador.shared
    @ObservedObject var estado = Estado.shared

    static let plastico = Color(hex: 0x232126)
    static let plasticoEscuro = Color(hex: 0x141316)
    static let lcd = Color(hex: 0xc3d1ab)
    static let lcdTinta = Color(hex: 0x1d2816)

    var body: some View {
        VStack(spacing: 0) {
            topo
            corpo
            if mostrarBloco { bloco.padding(.horizontal, 22).padding(.top, -10).zIndex(-1) }
        }
        .frame(width: 300)
        .padding(.bottom, 14)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geo in Color.clear.preference(key: AlturaChave.self, value: geo.size.height) })
        .onPreferenceChange(AlturaChave.self) { h in c.ajustar(h) }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    var mostrarBloco: Bool { c.tipo == .reuniao || g.gravando || !c.anotacoes.isEmpty || c.erro != nil }

    // MARK: antena e botão de canal

    var topo: some View {
        HStack(alignment: .bottom) {
            // antena
            VStack(spacing: 0) {
                Capsule().fill(Tema.rosa).frame(width: 13, height: 16)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x3a373e), GravadorVista.plasticoEscuro], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 11, height: 46)
            }
            .padding(.leading, 46)
            Spacer()
            // botão de canal: troca entre reunião e nota de voz
            Button { if !g.gravando { c.tipo = c.tipo == .reuniao ? .voz : .reuniao } } label: {
                ZStack {
                    Circle().fill(LinearGradient(colors: [Color(hex: 0x4a464f), GravadorVista.plasticoEscuro], startPoint: .top, endPoint: .bottom))
                    ForEach(0..<12, id: \.self) { i in
                        Capsule().fill(Color.black.opacity(0.45)).frame(width: 1.6, height: 5)
                            .offset(y: -12).rotationEffect(.degrees(Double(i) * 30))
                    }
                    Capsule().fill(Tema.rosa).frame(width: 2.5, height: 8).offset(y: -6)
                        .rotationEffect(.degrees(c.tipo == .reuniao ? -40 : 40))
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: c.tipo)
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(Apertar())
            .disabled(g.gravando)
            .help(g.gravando ? "Gravando no canal \(c.tipo.nome.lowercased())" : "Trocar o canal: reunião ou nota de voz")
            .padding(.trailing, 44).padding(.bottom, -4)
        }
        .frame(height: 62)
    }

    // MARK: o aparelho

    var corpo: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center) {
                luz
                Text("PINK").font(.system(size: 12, weight: .black, design: .rounded)).tracking(3)
                    .foregroundStyle(Color.white.opacity(0.28))
                Spacer()
                Button { c.esconder() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.55))
                        .frame(width: 22, height: 22).background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(Apertar()).help("Minimiza. A gravação continua e a ilha mostra lá em cima. (esc)")
            }
            grade
            visor
            falar
            botoesBorracha
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 20)
        .background(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(LinearGradient(colors: [GravadorVista.plastico, GravadorVista.plasticoEscuro], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
                .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
        )
        .overlay(alignment: .leading) {
            // botão lateral de falar, como nos rádios de verdade
            RoundedRectangle(cornerRadius: 3).fill(Tema.rosa.opacity(0.85)).frame(width: 5, height: 58).offset(x: -3, y: -40)
        }
        .padding(.horizontal, 12)
    }

    /// Verde parado, vermelho piscando gravando, amarelo em pausa.
    var luz: some View {
        let cor: Color = g.gravando ? (g.pausado ? .yellow : .red) : Color(hex: 0x5fd068)
        return Circle().fill(cor).frame(width: 9, height: 9)
            .shadow(color: cor.opacity(0.9), radius: 4)
            .modifier(PulsarSe(ativo: g.gravando && !g.pausado))
            .help(g.gravando ? (g.pausado ? "Pausado" : "Gravando") : "Pronto")
    }

    /// Grade do alto-falante com o Pink colado de adesivo.
    var grade: some View {
        ZStack(alignment: .topTrailing) {
            Canvas { ctx, tam in
                let passo: CGFloat = 9
                var y: CGFloat = 5
                var linha = 0
                while y < tam.height - 3 {
                    var x: CGFloat = 5 + (linha % 2 == 0 ? 0 : passo / 2)
                    while x < tam.width - 3 {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(.black.opacity(0.75)))
                        x += passo
                    }
                    y += passo * 0.86
                    linha += 1
                }
            }
            .frame(height: 74)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            ZStack {
                Circle().fill(Color(hex: 0xfbf8f5)).frame(width: 64, height: 64)
                    .overlay(Circle().strokeBorder(Tema.rosa, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
                PinkDesenho(fase: g.gravando && !g.pausado ? .gravando : .parado, animado: c.visivel)
                    .frame(width: 52, height: 47).offset(y: 2)
            }
            .rotationEffect(.degrees(-9))
            .offset(x: 6, y: -10)
        }
    }

    // MARK: visor de LCD

    var visor: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(c.tipo == .reuniao ? "CH1 REUNIÃO" : "CH2 VOZ")
                Spacer()
                Text(g.gravando ? (g.pausado ? "PAUSA" : "● REC") : "PRONTO")
                if !g.marcas.isEmpty { Text("★\(g.marcas.count)") }
            }
            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text(tempoTexto(g.tempo)).font(.system(size: 32, weight: .semibold, design: .monospaced))
                        .opacity(g.gravando ? 1 : 0.35)
                }
                Spacer(minLength: 0)
                segmentos
            }
            Text(fala).font(.system(size: 11, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.tail)
                .opacity(0.8)
        }
        .foregroundStyle(GravadorVista.lcdTinta)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(GravadorVista.lcd)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.black.opacity(0.35), lineWidth: 2))
                .shadow(color: GravadorVista.lcd.opacity(g.gravando ? 0.35 : 0), radius: 8)
        )
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.black.opacity(0.55)))
    }

    var fala: String {
        if c.parando { return "Guardando a fita..." }
        if g.gravando { return g.pausado ? "Ninguém tá ouvindo." : estado.fala }
        return c.tipo == .reuniao ? "Aperta e eu monto a ata." : "Fala que eu anoto."
    }

    /// Nível do som em barrinhas, como num rádio.
    var segmentos: some View {
        let n = 10
        let aceso = g.gravando && !g.pausado ? Int((Double(g.nivel) * Double(n)).rounded()) : 0
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<n, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(GravadorVista.lcdTinta.opacity(i < aceso ? 0.9 : 0.15))
                    .frame(width: 4, height: 6 + CGFloat(i) * 1.6)
            }
        }
    }

    // MARK: botão grande de falar

    var falar: some View {
        Button { c.alternar() } label: {
            HStack(spacing: 10) {
                if c.parando { ProgressView().controlSize(.small).tint(.white) }
                else if g.gravando { RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 14, height: 14) }
                else { Image(systemName: "mic.fill").font(.system(size: 17, weight: .bold)) }
                Text(g.gravando ? (c.tipo == .reuniao ? "PARAR E MONTAR A ATA" : "PARAR E SEPARAR") : "APERTA E FALA")
                    .font(.system(size: 13, weight: .heavy, design: .rounded)).tracking(0.6)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: 58)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: g.gravando ? [Color(hex: 0xf0454f), Color(hex: 0xb8202b)] : [Color(hex: 0xf48aa7), Tema.rosa],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                    .shadow(color: (g.gravando ? Color.red : Tema.rosa).opacity(0.45), radius: 8, y: 3)
            )
        }
        .buttonStyle(Apertar())
        .disabled(c.parando)
        .keyboardShortcut(.return, modifiers: .command)
        .help(g.gravando ? "Parar e mandar pra revisão (⌘↩)" : "Gravar (⌘↩)")
    }

    // MARK: botões de borracha

    var botoesBorracha: some View {
        HStack(spacing: 0) {
            borracha(g.pausado ? "play.fill" : "pause.fill", g.pausado ? "VOLTA" : "PAUSA", ativo: g.gravando) { g.alternarPausa() }
                .keyboardShortcut("p", modifiers: .command)
            Spacer()
            borracha("star.fill", "MARCA", ativo: g.gravando) { c.marcar() }
                .keyboardShortcut("m", modifiers: .command)
            Spacer()
            borracha("square.and.pencil", "NOTAS", ativo: true) { c.anotando.toggle() }
        }
        .padding(.horizontal, 14)
    }

    func borracha(_ icone: String, _ rotulo: String, ativo: Bool, _ acao: @escaping () -> Void) -> some View {
        Button(action: acao) {
            VStack(spacing: 4) {
                Image(systemName: icone).font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(ativo ? 0.85 : 0.3))
                    .frame(width: 40, height: 30)
                    .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0x3b3840), Color(hex: 0x1c1b1f)], startPoint: .top, endPoint: .bottom))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1)))
                Text(rotulo).font(.system(size: 8.5, weight: .heavy, design: .rounded)).tracking(1).foregroundStyle(.white.opacity(0.35))
            }
        }
        .buttonStyle(Apertar())
        .disabled(!ativo)
    }

    // MARK: o bloquinho preso embaixo

    var bloco: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(c.tipo == .reuniao ? "Título da reunião" : "Do que é essa nota", text: $c.titulo)
                .textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(hex: 0x2a2520))
            if c.tipo == .reuniao && !g.gravando || c.tipo == .reuniao && c.anotando {
                FlowLayout(espaco: 5) {
                    ForEach(ModeloReuniao.allCases) { m in
                        Button { c.modelo = m.rawValue } label: {
                            Text(m.rawValue).font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(c.modelo == m.rawValue ? Tema.rosa : Color.black.opacity(0.07)))
                                .foregroundStyle(c.modelo == m.rawValue ? Color.white : Color(hex: 0x2a2520).opacity(0.8))
                        }
                        .buttonStyle(Apertar())
                    }
                }
            }
            if g.gravando {
                HStack(spacing: 6) {
                    TextField("uma palavra pra marcar esse momento", text: $c.textoMarca)
                        .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Color(hex: 0x2a2520)).onSubmit { c.marcar() }
                    if !g.marcas.isEmpty {
                        Text(g.marcas.suffix(3).map { tempoTexto($0.t) + ($0.texto.isEmpty ? "" : " " + $0.texto) }.joined(separator: " · "))
                            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Tema.rosa).lineLimit(1)
                    }
                }
            }
            if c.anotando || !c.anotacoes.isEmpty || c.tipo == .reuniao {
                ZStack(alignment: .topLeading) {
                    if c.anotacoes.isEmpty {
                        Text("Minhas anotações...").font(.system(size: 12.5)).foregroundStyle(Color(hex: 0x2a2520).opacity(0.4)).padding(.top, 1)
                    }
                    TextEditor(text: $c.anotacoes).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0x2a2520))
                        .scrollContentBackground(.hidden).frame(minHeight: 46, maxHeight: 110)
                }
            }
            if let e = c.erro { Text(e).font(.system(size: 11.5)).foregroundStyle(.red) }
            if g.gravando {
                HStack(spacing: 6) {
                    Button("Só guardar o áudio") { c.parar(como: .soAudio) }
                    Spacer()
                    Button(c.confirmandoDescarte ? "Apagar mesmo?" : "Descartar") { c.descartar() }
                        .foregroundStyle(c.confirmandoDescarte ? Color.red : Color(hex: 0x2a2520).opacity(0.55))
                }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(hex: 0x2a2520).opacity(0.75))
            }
        }
        .environment(\.colorScheme, .light)
        .padding(.leading, 40).padding(.trailing, 14).padding(.top, 20).padding(.bottom, 12)
        .background(
            // papel com pauta, preso por baixo do aparelho
            // as linhas ficam por cima do papel e são cortadas nele: o papel manda no tamanho
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: 0xfbf6e9))
                .overlay(alignment: .top) {
                    VStack(spacing: 19) { ForEach(0..<14, id: \.self) { _ in Rectangle().fill(Color(hex: 0x9ab5d6).opacity(0.25)).frame(height: 1) } }
                        .padding(.top, 34)
                }
                .overlay(alignment: .leading) { Rectangle().fill(Tema.rosa.opacity(0.35)).frame(width: 1).padding(.leading, 30) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
        )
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
