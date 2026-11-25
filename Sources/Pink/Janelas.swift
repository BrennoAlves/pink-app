import AppKit
import Combine
import ServiceManagement
import SwiftUI

// MARK: - Barra de menu

@MainActor
final class MenuBarra: NSObject, NSMenuDelegate {
    static let shared = MenuBarra()
    private var item: NSStatusItem!
    private var sacola = Set<AnyCancellable>()

    func montar() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = PinkImagem.barra()
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "Pink"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        // o número ao lado do Pink segue o Estado
        Estado.shared.$pendenciasAbertas
            .sink { [weak self] n in self?.redesenhar(n) }
            .store(in: &sacola)
    }

    private func redesenhar(_ abertas: Int?) {
        guard let b = item?.button else { return }
        if let n = abertas {
            b.attributedTitle = NSAttributedString(string: " \(n)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
        } else {
            b.title = ""
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let e = Estado.shared
        Permissoes.shared.atualizar()
        if Permissoes.shared.microfone != .liberado {
            menu.addItem(acao("Liberar o microfone...", #selector(liberarMicrofone)))
            if Permissoes.shared.microfone == .negado {
                menu.addItem(acao("Já liberei, reabrir o Pink", #selector(reabrir)))
            }
            menu.addItem(.separator())
        }
        let total = e.pendenciasAbertas.map { $0 == 1 ? "1 pendência com você" : "\($0) pendências com você" } ?? "Pendências"
        menu.addItem(acao(total, #selector(abrirPendencias)))
        if !e.cobrarHoje.isEmpty {
            let cab = NSMenuItem(title: "Pra hoje", action: nil, keyEquivalent: "")
            cab.isEnabled = false
            menu.addItem(cab)
            for p in e.cobrarHoje.prefix(6) {
                let it = acao("   " + (p.titulo.count > 46 ? String(p.titulo.prefix(45)) + "…" : p.titulo), #selector(abrirCobranca(_:)))
                it.representedObject = p.titulo
                it.toolTip = [p.cobrarAgora ? "cobrar hoje, bola com " + nomesBonitos(p.com) : nomesBonitos(p.com), p.proximo].filter { !$0.isEmpty }.joined(separator: " · ")
                menu.addItem(it)
            }
        }
        menu.addItem(.separator())
        menu.addItem(acao("Abrir o Pink", #selector(abrirApp)))
        menu.addItem(acao(Gravador.shared.gravando ? "Gravando... (abrir o gravador)" : "Gravar reunião", #selector(gravar)))
        menu.addItem(acao("Conversar", #selector(conversar)))
        let esp = Reunioes.shared.esperando.count + Revisoes.todas().filter { $0.gravacao == nil }.count
        if esp > 0 { menu.addItem(acao("Caixa de revisão (\(esp))", #selector(caixa))) }
        menu.addItem(.separator())
        for m in Modo.allCases {
            let it = acao(m.nome, #selector(abrirModo(_:)), tecla: "\(m.rawValue + 1)")
            it.tag = m.rawValue
            menu.addItem(it)
        }
        menu.addItem(.separator())
        let masc = acao("Modo mascote", #selector(alternarMascote))
        masc.state = Prefs.shared.mascote ? .on : .off
        menu.addItem(masc)
        menu.addItem(acao("Preferências...", #selector(preferencias), tecla: ","))
        menu.addItem(acao("Sair do Pink", #selector(sair), tecla: "q"))
    }

    private func acao(_ t: String, _ s: Selector, tecla: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: t, action: s, keyEquivalent: tecla)
        i.target = self
        return i
    }

    @objc func abrirPendencias() { PainelModelo.shared.texto = ""; Painel.shared.mostrar(.pendencias); PainelModelo.shared.carregarPendencias() }
    @objc func abrirCobranca(_ s: NSMenuItem) {
        Painel.shared.mostrar(.pendencias)
        PainelModelo.shared.texto = s.representedObject as? String ?? ""
        PainelModelo.shared.carregarPendencias()
    }
    @objc func abrirModo(_ s: NSMenuItem) { Painel.shared.mostrar(Modo(rawValue: s.tag)) }
    @objc func abrirApp() { JanelaApp.shared.mostrar() }
    @objc func gravar() { Gravador.shared.gravando ? GravadorJanela.shared.mostrar() : GravadorJanela.shared.comecar(tipo: .reuniao) }
    @objc func conversar() { JanelaApp.shared.mostrar(.conversa) }
    @objc func caixa() { JanelaApp.shared.mostrar(.caixa) }
    @objc func alternarMascote() { Prefs.shared.mascote.toggle(); Mascote.shared.atualizar() }
    @objc func liberarMicrofone() { Permissoes.shared.pedirMicrofone() }
    @objc func reabrir() { Permissoes.shared.reabrir() }
    @objc func preferencias() { AppDelegate.shared?.abrirPreferencias() }
    @objc func sair() { NSApp.terminate(nil) }
}

// MARK: - Mascote

@MainActor
final class Mascote {
    static let shared = Mascote()
    private var janela: NSPanel?

    /// Aparece se o modo mascote está ligado e ele não foi expulso.
    func atualizar() {
        let expulso = (Companheiro.shared.expulsoAte ?? .distantPast) > Date()
        if Prefs.shared.mascote && !expulso { mostrar() } else { janela?.orderOut(nil) }
    }

    private func mostrar() {
        if janela == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 440),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.contentView = NSHostingView(rootView: MascoteVista())
            if let v = NSScreen.main?.visibleFrame {
                let x = UserDefaults.standard.object(forKey: "mascoteX") as? CGFloat ?? v.maxX - 320
                let y = UserDefaults.standard.object(forKey: "mascoteY") as? CGFloat ?? v.minY + 40
                p.setFrameOrigin(NSPoint(x: x, y: y))
            }
            janela = p
        }
        janela?.orderFrontRegardless()
    }

    func arrastar(_ d: CGSize, inicio: NSPoint) {
        guard let j = janela else { return }
        let o = NSPoint(x: inicio.x + d.width, y: inicio.y - d.height)
        j.setFrameOrigin(o)
        UserDefaults.standard.set(o.x, forKey: "mascoteX")
        UserDefaults.standard.set(o.y, forKey: "mascoteY")
    }
    var origem: NSPoint { janela?.frame.origin ?? .zero }
    var janelaDeTeste: NSWindow? { janela }

    /// Abre o que o recado oferece.
    func abrir(_ a: Recado.Acao) {
        switch a {
        case .hoje: JanelaApp.shared.mostrar(.hoje)
        case .reuniao(let b): JanelaApp.shared.mostrar(.reunioes, gravacao: b)
        case .caixa: JanelaApp.shared.mostrar(.caixa)
        case .pessoa(let n): JanelaApp.shared.mostrar(.pessoas, pessoa: n)
        case .conversa: JanelaApp.shared.mostrar(.conversa)
        case .pendencias: MenuBarra.shared.abrirPendencias()
        }
    }
}

/// O Pink com o que ele carrega em cada humor. É o mesmo bicho na tela, na lateral da janela e nos testes.
struct Bicho: View {
    var humor: Humor
    var fase: Fase
    var ganhos: [String] = []
    var pilha = 0
    var animado = true
    var body: some View {
        ZStack {
            PinkDesenho(fase: fase, animado: animado, dormindo: humor == .cochilando, bravo: humor == .emburrado)
                .opacity(humor == .toca ? 0.4 : 1)
            Acessorios(humor: humor, ganhos: ganhos, pilha: pilha)
        }
    }
}

struct MascoteVista: View {
    @ObservedObject var estado = Estado.shared
    @ObservedObject var c = Companheiro.shared
    @State private var inicio: NSPoint?
    @State private var menu = false
    @State private var sobre = false
    @State private var falaVisivel = false
    @State private var geracao = 0

    var texto: String { c.recado?.texto ?? (estado.fase.ativo ? estado.fala : (c.fala.isEmpty ? estado.fala : c.fala)) }
    /// O balão não fica na tela o tempo todo: aparece com recado, quando o Pink trabalha, com o mouse em cima,
    /// e por uns segundos quando a fala muda.
    var mostraBalao: Bool { !menu && (c.recado != nil || estado.fase.ativo || sobre || falaVisivel) }
    var semMovimento: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var body: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            if menu {
                MenuRapido(fechar: { menu = false })
                    .transition(.scale(scale: 0.95, anchor: .bottom).combined(with: .opacity))
            } else if mostraBalao {
                balao.transition(.scale(scale: 0.95, anchor: .bottom).combined(with: .opacity))
            }
            bicho
        }
        .frame(width: 300, height: 440, alignment: .bottom)
        .animation(semMovimento ? nil : .easeOut(duration: 0.18), value: menu)
        .animation(semMovimento ? nil : .easeOut(duration: 0.18), value: mostraBalao)
        .onChange(of: texto) { _, _ in mostrarUmPouco() }
        .onAppear { mostrarUmPouco() }
        .onReceive(NotificationCenter.default.publisher(for: .mascoteMenu)) { n in menu = (n.object as? Bool) ?? false }
    }

    func mostrarUmPouco() {
        falaVisivel = true
        geracao += 1
        let minha = geracao
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { if geracao == minha { falaVisivel = false } }
    }

    var bicho: some View {
        Bicho(humor: c.humor, fase: estado.fase.ativo ? estado.fase : c.humor.fase, ganhos: c.acessorios, pilha: estado.pendenciasAbertas ?? 0)
            .frame(width: 190, height: 172)
            .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
            .contentShape(Rectangle())
            .onHover { sobre = $0 }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { g in
                        if inicio == nil { inicio = Mascote.shared.origem }
                        Mascote.shared.arrastar(g.translation, inicio: inicio!)
                    }
                    .onEnded { g in
                        inicio = nil
                        // peteleco: soltou com força, some por 1 hora
                        let v = hypot(g.predictedEndTranslation.width - g.translation.width, g.predictedEndTranslation.height - g.translation.height)
                        if v > 900 { Companheiro.shared.expulsar() }
                    }
            )
            .onTapGesture(count: 2) { menu = false; JanelaApp.shared.mostrar(.conversa) }
            .onTapGesture { menu.toggle() }
            .contextMenu {
                Button("Abrir o Pink") { JanelaApp.shared.mostrar(.hoje) }
                Button("Conversar") { JanelaApp.shared.mostrar(.conversa) }
                Divider()
                Button("Some por 1 hora") { Companheiro.shared.expulsar() }
                Button("Desligar o mascote") { Prefs.shared.mascote = false; Mascote.shared.atualizar() }
            }
            .help("Clique: ações. Dois cliques: conversar. Peteleco: me expulsa por 1 hora.")
    }

    /// Balão de gibi: branco com letra escura nos dois temas. Recado traz os botões.
    var balao: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(texto)
                .font(Tema.fala)
                .foregroundStyle(Color(hex: 0x221f24))
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            if let r = c.recado {
                HStack(spacing: 6) {
                    if let a = r.acao {
                        Button { Mascote.shared.abrir(a); Companheiro.shared.fecharRecado() } label: {
                            Text(r.rotuloAcao).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.rosa))
                        }.buttonStyle(Apertar())
                    }
                    Button { Companheiro.shared.agoraNao() } label: {
                        Text("Agora não").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: 0x221f24).opacity(0.75))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.07)))
                    }.buttonStyle(Apertar())
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white).shadow(color: .black.opacity(0.2), radius: 6, y: 2))
        .overlay(alignment: .bottom) { Triangulo().fill(Color.white).frame(width: 12, height: 7).offset(x: 18, y: 6) }
        .frame(maxWidth: 264)
        .padding(.bottom, 2)
    }
}

/// Ações rápidas do clique no mascote, na cara da barra.
struct MenuRapido: View {
    var fechar: () -> Void
    @ObservedObject var reunioes = Reunioes.shared
    @ObservedObject var estado = Estado.shared
    @State private var sobre = ""
    @Environment(\.colorScheme) var esquema

    var body: some View {
        let esperando = reunioes.esperando.count + Revisoes.todas().filter { $0.gravacao == nil }.count
        VStack(alignment: .leading, spacing: 1) {
            item("H", "Hoje", estado.cobrarHoje.isEmpty ? "o que tem pra hoje" : "\(estado.cobrarHoje.count) pra cobrar", atencao: !estado.cobrarHoje.isEmpty) { JanelaApp.shared.mostrar(.hoje) }
            item("V", "Nota de voz", "fala que eu anoto", atalho: Prefs.shared.atalhoVoz.texto) { GravadorJanela.shared.comecar(tipo: .voz) }
            item("R", "Gravar reunião", "gravo e monto a ata") { GravadorJanela.shared.comecar(tipo: .reuniao) }
            item("A", "Anotar", "eu separo os itens", atalho: Prefs.shared.atalhoBarra.texto) { Painel.shared.mostrar(.anotar) }
            item("C", "Conversar", "pergunta, pede, desabafa") { JanelaApp.shared.mostrar(.conversa) }
            if esperando > 0 {
                item("\(esperando)", "Caixa de revisão", "esperando você", atencao: true) { JanelaApp.shared.mostrar(esperando == reunioes.esperando.count ? .reunioes : .caixa) }
            }
        }
        .padding(6)
        .frame(width: 264)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tema.fundo(esquema)).shadow(color: .black.opacity(0.3), radius: 10, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tema.linha(esquema), lineWidth: 1))
        .padding(.bottom, 4)
    }

    func item(_ letra: String, _ titulo: String, _ sub: String, atalho: String = "", atencao: Bool = false, _ acao: @escaping () -> Void) -> some View {
        Button { fechar(); acao() } label: {
            Linha(letra: letra, titulo: titulo, sub: sub, atalho: atalho, selecionada: sobre == titulo, atencao: atencao)
        }
        .buttonStyle(.plain)
        .onHover { h in sobre = h ? titulo : (sobre == titulo ? "" : sobre) }
    }
}

/// O que o mascote carrega em cada humor (sem nada de gambá: é quase um rato).
/// Tudo desenhado no espaço do pink.svg (220 x 200), pra acompanhar o tamanho do bicho.
struct Acessorios: View {
    var humor: Humor
    var ganhos: [String]
    var pilha: Int

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / 220, g.size.height / 200)
            let ox = (g.size.width - 220 * s) / 2, oy = (g.size.height - 200 * s) / 2
            ZStack(alignment: .topLeading) {
                // ganhos por semana limpa, sempre com ele
                if ganhos.contains("gravata") {
                    Path { p in
                        p.move(to: CGPoint(x: 133, y: 119)); p.addLine(to: CGPoint(x: 139, y: 124)); p.addLine(to: CGPoint(x: 135, y: 143))
                        p.addLine(to: CGPoint(x: 129, y: 148)); p.addLine(to: CGPoint(x: 126, y: 141)); p.closeSubpath()
                    }.fill(Tema.rosa)
                    Circle().fill(Color(hex: 0xd0547a)).frame(width: 8, height: 8).position(x: 135, y: 121)
                }
                if ganhos.contains("tapa-olho") {
                    Capsule().fill(Color(hex: 0x1f1d21)).frame(width: 22, height: 12).rotationEffect(.degrees(8)).position(x: 150, y: 86)
                    Path { p in p.move(to: CGPoint(x: 140, y: 84)); p.addLine(to: CGPoint(x: 118, y: 78)) }
                        .stroke(Color(hex: 0x1f1d21), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
                if humor == .festeiro {
                    Chapeu().fill(LinearGradient(colors: [Tema.rosa, Color(hex: 0xf2c14e)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 28, height: 36).rotationEffect(.degrees(-10)).position(x: 121, y: 34)
                    Circle().fill(Color.white).frame(width: 9, height: 9).position(x: 117, y: 16)
                } else if ganhos.contains("coroa") {
                    Coroa().fill(Color(hex: 0xf2c14e)).frame(width: 32, height: 19).rotationEffect(.degrees(-10)).position(x: 123, y: 41)
                } else if ganhos.contains("cartola") {
                    VStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x1f1d21)).frame(width: 24, height: 22)
                        Rectangle().fill(Tema.rosa).frame(width: 24, height: 4)
                        Capsule().fill(Color(hex: 0x1f1d21)).frame(width: 40, height: 6)
                    }.rotationEffect(.degrees(-10)).position(x: 122, y: 36)
                }
                switch humor {
                case .cochilando:
                    Text("z").font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundStyle(Tema.rosa).position(x: 176, y: 62)
                    Text("z").font(.system(size: 18, weight: .heavy, design: .rounded)).foregroundStyle(Tema.rosa).position(x: 188, y: 46)
                    Text("Z").font(.system(size: 24, weight: .heavy, design: .rounded)).foregroundStyle(Tema.rosa).position(x: 203, y: 26)
                case .fuxiqueiro:
                    Text("!").font(.system(size: 19, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                        .frame(width: 27, height: 27).background(Circle().fill(Tema.rosa)).position(x: 178, y: 44)
                case .atolado:
                    // pilha de papel do lado, que cresce com as pendências
                    VStack(spacing: 1.5) {
                        ForEach(0..<min(9, max(3, pilha / 16)), id: \.self) { i in
                            RoundedRectangle(cornerRadius: 1).fill(Color.white).frame(width: 36, height: 4.5)
                                .overlay(RoundedRectangle(cornerRadius: 1).stroke(Color(hex: 0xb9aea8), lineWidth: 0.7))
                                .offset(x: CGFloat((i * 7) % 5) - 2)
                        }
                    }.position(x: 26, y: 186 - CGFloat(min(9, max(3, pilha / 16))) * 3)
                case .apressado:
                    ZStack {
                        Circle().fill(Color.white).frame(width: 26, height: 26)
                        Circle().stroke(Color(hex: 0x3a2a30), lineWidth: 2).frame(width: 26, height: 26)
                        Path { p in p.move(to: CGPoint(x: 13, y: 13)); p.addLine(to: CGPoint(x: 13, y: 5)); p.move(to: CGPoint(x: 13, y: 13)); p.addLine(to: CGPoint(x: 19, y: 15)) }
                            .stroke(Tema.rosa, style: StrokeStyle(lineWidth: 2, lineCap: .round)).frame(width: 26, height: 26)
                    }.position(x: 184, y: 138)
                    Text("!").font(.system(size: 20, weight: .heavy, design: .rounded)).foregroundStyle(Tema.rosa).position(x: 182, y: 50)
                case .torcedor:
                    // cachecol do Timão no pescoço
                    Cachecol().frame(width: 52, height: 40).position(x: 131, y: 119)
                case .emburrado:
                    Image(systemName: "cloud.fill").font(.system(size: 28)).foregroundStyle(Color(hex: 0x8a8590)).position(x: 150, y: 34)
                    Image(systemName: "bolt.fill").font(.system(size: 11)).foregroundStyle(Color(hex: 0xf2c14e)).position(x: 150, y: 54)
                case .escutando:
                    // ondinhas de som chegando na orelha
                    ForEach(0..<3, id: \.self) { i in
                        Circle().trim(from: 0.58, to: 0.92).stroke(Tema.rosa.opacity(1 - Double(i) * 0.28), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .frame(width: CGFloat(22 + i * 16), height: CGFloat(22 + i * 16)).position(x: 112, y: 58)
                    }
                case .satisfeito:
                    Image(systemName: "heart.fill").font(.system(size: 15)).foregroundStyle(Tema.rosa).position(x: 180, y: 52)
                default:
                    EmptyView()
                }
            }
            .frame(width: 220, height: 200, alignment: .topLeading)
            .scaleEffect(s, anchor: .topLeading)
            .offset(x: ox, y: oy)
        }
        .allowsHitTesting(false)
    }
}

/// Cachecol listrado preto e branco, com a ponta caindo.
struct Cachecol: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            listras(8).frame(width: 46, height: 10).clipShape(Capsule()).rotationEffect(.degrees(-24)).position(x: 26, y: 12)
            listras(5).frame(width: 9, height: 24).clipShape(RoundedRectangle(cornerRadius: 2)).rotationEffect(.degrees(8)).position(x: 14, y: 28)
        }
    }
    func listras(_ n: Int) -> some View {
        GeometryReader { g in
            let vertical = g.size.height > g.size.width
            Group {
                if vertical {
                    VStack(spacing: 0) { ForEach(0..<n, id: \.self) { i in Rectangle().fill(i % 2 == 0 ? Color(hex: 0x1f1d21) : Color.white) } }
                } else {
                    HStack(spacing: 0) { ForEach(0..<n, id: \.self) { i in Rectangle().fill(i % 2 == 0 ? Color(hex: 0x1f1d21) : Color.white) } }
                }
            }
        }
    }
}

/// Todos os humores lado a lado (pra conferir os desenhos).
struct FolhaMascote: View {
    var body: some View {
        let humores = Humor.allCases
        VStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { l in
                HStack(spacing: 10) {
                    ForEach(humores[(l * 4)..<min(l * 4 + 4, humores.count)], id: \.self) { h in
                        celula(h.rawValue, humor: h, ganhos: [])
                    }
                }
            }
            HStack(spacing: 10) {
                celula("gravata", humor: .atento, ganhos: ["gravata"])
                celula("tapa-olho", humor: .atento, ganhos: ["tapa-olho"])
                celula("cartola", humor: .atento, ganhos: ["cartola"])
                celula("coroa", humor: .atento, ganhos: ["coroa", "gravata", "tapa-olho"])
            }
        }
        .padding(16)
        .background(Color(hex: 0x3b4a5a))
    }
    func celula(_ nome: String, humor: Humor, ganhos: [String]) -> some View {
        VStack(spacing: 2) {
            Bicho(humor: humor, fase: humor.fase, ganhos: ganhos, pilha: 80, animado: false).frame(width: 190, height: 172)
            Text(nome).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
        }
    }
}

struct Chapeu: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

struct Coroa: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.3))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.25, y: r.minY + r.height * 0.6))
        p.addLine(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - r.width * 0.25, y: r.minY + r.height * 0.6))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.3))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

struct Triangulo: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX - 2, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Preferências

struct PreferenciasVista: View {
    @ObservedObject var p = Prefs.shared
    @ObservedObject var perm = Permissoes.shared
    @State private var aoIniciar = SMAppService.mainApp.status == .enabled
    @State private var erroLogin: String?

    var body: some View {
        Form {
            Section("Permissões") {
                LabeledContent("Microfone") {
                    HStack {
                        Text(perm.texto).foregroundStyle(perm.microfone == .liberado ? Color.secondary : Tema.rosa)
                        if perm.microfone == .naoPedido { Button("Pedir acesso") { perm.pedirMicrofone() } }
                        if perm.microfone == .negado {
                            Button("Abrir Ajustes") { perm.abrirAjustesMicrofone() }
                            Button("Já liberei, reabrir") { perm.reabrir() }
                        }
                    }
                }
                Text("É a única permissão que o Pink usa, pra gravar nota de voz e reunião. Depois de liberar nos Ajustes, o Pink precisa reabrir pra enxergar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Atalhos") {
                LabeledContent("Barra rápida") { GravadorAtalho(atalho: $p.atalhoBarra) }
                LabeledContent("Gravador (segura e fala)") { GravadorAtalho(atalho: $p.atalhoVoz) }
                Text("⌥Espaço abre a barra. Segurar ⌥⇧V grava como rádio; tocar deixa gravando.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Caminhos") {
                caminho("Cofre", $p.cofre, pasta: true)
                caminho("claude", $p.claude, pasta: false, sugestoes: Prefs.candidatosClaude)
                caminho("python3", $p.python, pasta: false, sugestoes: Prefs.candidatosPython)
            }
            Section("Geral") {
                Toggle("Abrir ao iniciar o Mac", isOn: $aoIniciar)
                    .onChange(of: aoIniciar) { _, v in
                        do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; erroLogin = nil }
                        catch { erroLogin = error.localizedDescription }
                    }
                if let erroLogin { Text(erroLogin).font(.caption).foregroundStyle(Tema.rosa) }
                Toggle("Pink na Dock (desligado, fica só na barra de menu)", isOn: $p.dock)
                    .onChange(of: p.dock) { _, v in NSApp.setActivationPolicy(v ? .regular : .accessory); if !v { NSApp.activate(ignoringOtherApps: true) } }
                Toggle("Mostrar a ilha", isOn: $p.mostrarIlha)
                Toggle("Perguntar se gravo quando uma chamada liga o microfone", isOn: $p.perguntarChamada)
            }
            Section("Mascote") {
                Toggle("Mascote na tela", isOn: $p.mascote).onChange(of: p.mascote) { _, _ in Mascote.shared.atualizar() }
                Stepper("Até \(p.avisosPorDia) avisos por dia sem eu chamar", value: $p.avisosPorDia, in: 0...10)
                Stepper("Boletim da manhã às \(p.boletimManha)h", value: $p.boletimManha, in: 5...12)
                Stepper("Boletim do fim do dia às \(p.boletimTarde)h", value: $p.boletimTarde, in: 13...23)
                Text("Ele fica quieto em chamada, gravando ou com app em tela cheia. Esc ou um peteleco expulsa por 1 hora.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Transcrição") {
                Picker("Modelo do Whisper", selection: $p.whisper) {
                    ForEach(["tiny", "base", "small", "medium"], id: \.self) { Text($0).tag($0) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nomes que eu erro (separados por vírgula)")
                    TextEditor(text: $p.dicionario).font(.system(size: 12)).frame(height: 60)
                    Text("Ajuda a acertar Joana, Torre A 505, Horizonte... Corrigiu um nome na ata? Põe aqui.").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Conversa responde em voz", isOn: $p.falarRespostas)
            }
            Section("Inteligência") {
                Picker("Modelo das respostas e atas", selection: $p.modeloIA) {
                    Text("Haiku (mais barato)").tag("haiku")
                    Text("Sonnet (recomendado)").tag("sonnet")
                    Text("Opus (mais caro)").tag("opus")
                }
                Text("Vale pra perguntas, atas, fichas e rascunhos. O Sonnet custa cerca de um terço do Opus.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { perm.atualizar() }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    func caminho(_ t: String, _ b: Binding<String>, pasta: Bool, sugestoes: [String] = []) -> some View {
        LabeledContent(t) {
            HStack {
                TextField("", text: b).textFieldStyle(.roundedBorder).frame(minWidth: 240)
                    .foregroundStyle(FileManager.default.fileExists(atPath: Shell.resolver(b.wrappedValue)) ? Color.primary : Tema.rosa)
                if !sugestoes.isEmpty {
                    Menu("") {
                        ForEach(sugestoes, id: \.self) { s in
                            Button(s + (FileManager.default.isExecutableFile(atPath: s) ? "" : " (não existe)")) { b.wrappedValue = s }
                        }
                    }
                    .menuStyle(.borderlessButton).frame(width: 22)
                }
                Button("Escolher...") {
                    let o = NSOpenPanel()
                    o.canChooseDirectories = pasta
                    o.canChooseFiles = !pasta
                    o.directoryURL = URL(fileURLWithPath: (b.wrappedValue as NSString).deletingLastPathComponent)
                    if o.runModal() == .OK, let u = o.url { b.wrappedValue = u.path }
                }
            }
        }
    }
}

struct GravadorAtalho: View {
    @Binding var atalho: Atalho
    @State private var gravando = false
    @State private var monitor: Any?
    var body: some View {
        Button(gravando ? "Aperte o atalho..." : atalho.texto) {
            gravando ? parar() : comecar()
        }
        .frame(minWidth: 130)
    }
    func comecar() {
        gravando = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { parar(); return nil }
            let m = Atalho.carbonMods(e.modifierFlags)
            guard m != 0 else { return nil }
            atalho = Atalho(tecla: UInt32(e.keyCode), mods: m)
            parar()
            return nil
        }
    }
    func parar() {
        gravando = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
