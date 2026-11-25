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
        let total = e.pendenciasAbertas.map { "\($0) pendências abertas" } ?? "Pendências"
        menu.addItem(acao(total, #selector(abrirPendencias)))
        if !e.cobrarHoje.isEmpty {
            let cab = NSMenuItem(title: "Cobrar hoje", action: nil, keyEquivalent: "")
            cab.isEnabled = false
            menu.addItem(cab)
            for p in e.cobrarHoje.prefix(6) {
                let it = acao("   " + (p.titulo.count > 46 ? String(p.titulo.prefix(45)) + "…" : p.titulo), #selector(abrirCobranca(_:)))
                it.representedObject = p.titulo
                it.toolTip = [p.com, p.proximo].filter { !$0.isEmpty }.joined(separator: " · ")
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
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 300),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.contentView = NSHostingView(rootView: MascoteVista())
            if let v = NSScreen.main?.visibleFrame {
                let x = UserDefaults.standard.object(forKey: "mascoteX") as? CGFloat ?? v.maxX - 300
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

struct MascoteVista: View {
    @ObservedObject var estado = Estado.shared
    @ObservedObject var c = Companheiro.shared
    @State private var inicio: NSPoint?
    @State private var menuRapido = false

    var body: some View {
        VStack(spacing: 4) {
            balao
            ZStack {
                PinkDesenho(fase: estado.fase.ativo ? estado.fase : c.humor.fase)
                    .frame(width: 190, height: 172)
                    .scaleEffect(c.humor == .cochilando ? 0.96 : 1, anchor: .bottom)
                    .opacity(c.humor == .toca ? 0.35 : 1)
                Acessorios(humor: c.humor, ganhos: c.acessorios, pilha: estado.pendenciasAbertas ?? 0)
                    .frame(width: 190, height: 172)
            }
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
        }
        .frame(width: 280, height: 300, alignment: .bottom)
        .contentShape(Rectangle())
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
        .onTapGesture(count: 2) { JanelaApp.shared.mostrar(.conversa) }
        .onTapGesture { menuRapido.toggle() }
        .popover(isPresented: $menuRapido, arrowEdge: .leading) { MenuRapido(fechar: { menuRapido = false }) }
        .contextMenu {
            Button("Abrir o Hoje") { JanelaApp.shared.mostrar(.hoje) }
            Button("Conversar") { JanelaApp.shared.mostrar(.conversa) }
            Button("Gravar") { GravadorJanela.shared.comecar(tipo: .voz) }
            Divider()
            ForEach(Modo.allCases) { m in Button(m.nome) { Painel.shared.mostrar(m) } }
            Divider()
            Button("Some por 1 hora") { Companheiro.shared.expulsar() }
            Button("Desligar o mascote") { Prefs.shared.mascote = false; Mascote.shared.atualizar() }
        }
    }

    @ViewBuilder var balao: some View {
        let texto = c.recado?.texto ?? (estado.fase.ativo ? estado.fala : (c.fala.isEmpty ? estado.fala : c.fala))
        VStack(alignment: .leading, spacing: 6) {
            Text(texto)
                .font(Tema.fala)
                .foregroundStyle(Color(hex: 0x221f24))
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            if let r = c.recado {
                HStack(spacing: 6) {
                    if let a = r.acao {
                        Button(r.rotuloAcao) { Mascote.shared.abrir(a); Companheiro.shared.fecharRecado() }
                            .buttonStyle(.borderedProminent).tint(Tema.rosa).controlSize(.small)
                    }
                    Button("Agora não") { Companheiro.shared.agoraNao() }.controlSize(.small)
                    Spacer()
                    Button { Companheiro.shared.fecharRecado() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white)
                .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
        )
        .overlay(alignment: .bottom) {
            Triangulo().fill(Color.white).frame(width: 12, height: 7).offset(x: 18, y: 6)
        }
        .frame(maxWidth: 260)
        .animation(.easeInOut(duration: 0.2), value: texto)
        // recado novo cresce do mascote (de baixo), sem pular na tela
        .scaleEffect(c.recado == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 1, anchor: .bottom)
        .id(c.recado?.id)
        .transition(.scale(scale: 0.95, anchor: .bottom).combined(with: .opacity))
        .animation(.easeOut(duration: 0.2), value: c.recado?.id)
    }
}

/// Ações rápidas do clique no mascote.
struct MenuRapido: View {
    var fechar: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            botao("O que tem hoje", "sun.max") { JanelaApp.shared.mostrar(.hoje) }
            botao("Gravar nota de voz", "mic") { GravadorJanela.shared.comecar(tipo: .voz) }
            botao("Gravar reunião", "record.circle") { GravadorJanela.shared.comecar(tipo: .reuniao) }
            botao("Anotar", "square.and.pencil") { Painel.shared.mostrar(.anotar) }
            botao("Conversar", "bubble.left.and.bubble.right") { JanelaApp.shared.mostrar(.conversa) }
            botao("Caixa de revisão", "tray") { JanelaApp.shared.mostrar(.caixa) }
        }
        .padding(10)
        .frame(width: 210)
    }
    func botao(_ t: String, _ icone: String, _ acao: @escaping () -> Void) -> some View {
        Button { fechar(); acao() } label: {
            Label(t, systemImage: icone).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 3)
    }
}

/// O que o mascote carrega em cada humor (sem nada de gambá: é quase um rato).
struct Acessorios: View {
    var humor: Humor
    var ganhos: [String]
    var pilha: Int

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / 220, g.size.height / 200)
            ZStack(alignment: .topLeading) {
                // ganhos da semana limpa, sempre
                if ganhos.contains("gravata") {
                    Path { p in p.move(to: CGPoint(x: 128 * s, y: 118 * s)); p.addLine(to: CGPoint(x: 122 * s, y: 140 * s)); p.addLine(to: CGPoint(x: 128 * s, y: 148 * s)); p.addLine(to: CGPoint(x: 134 * s, y: 140 * s)); p.closeSubpath() }
                        .fill(Color(hex: 0x2b2b2e))
                }
                if ganhos.contains("óculos escuros") {
                    Capsule().fill(Color.black.opacity(0.85)).frame(width: 30 * s, height: 11 * s).position(x: 152 * s, y: 86 * s)
                }
                if ganhos.contains("coroa") && humor != .festeiro {
                    Coroa().fill(Color(hex: 0xf2c14e)).frame(width: 34 * s, height: 20 * s).position(x: 124 * s, y: 46 * s)
                } else if ganhos.contains("cartola") && humor != .festeiro {
                    VStack(spacing: 0) {
                        Rectangle().fill(Color(hex: 0x1f1d21)).frame(width: 26 * s, height: 22 * s)
                        Capsule().fill(Color(hex: 0x1f1d21)).frame(width: 42 * s, height: 6 * s)
                    }.position(x: 124 * s, y: 42 * s)
                }
                switch humor {
                case .cochilando:
                    Text("z z z").font(.system(size: 16 * s, weight: .bold, design: .rounded)).foregroundStyle(Tema.rosa)
                        .position(x: 185 * s, y: 50 * s)
                case .festeiro:
                    Chapeu().fill(LinearGradient(colors: [Tema.rosa, Color(hex: 0xf2c14e)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 30 * s, height: 38 * s).position(x: 124 * s, y: 36 * s)
                case .fuxiqueiro:
                    // tem novidade: um "!" rosa em cima da cabeça
                    Text("!").font(.system(size: 20 * s, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                        .frame(width: 28 * s, height: 28 * s).background(Circle().fill(Tema.rosa))
                        .position(x: 176 * s, y: 44 * s)
                case .atolado:
                    VStack(spacing: 1.5 * s) {
                        ForEach(0..<min(8, max(3, pilha / 8)), id: \.self) { i in
                            Rectangle().fill(Color.white).frame(width: 34 * s, height: 4 * s)
                                .overlay(Rectangle().stroke(Color(hex: 0xcbbfb8), lineWidth: 0.6))
                                .offset(x: CGFloat((i % 3) - 1) * 2 * s)
                        }
                    }.position(x: 40 * s, y: 150 * s)
                case .apressado:
                    ZStack {
                        Circle().fill(Color.white).frame(width: 22 * s)
                        Circle().stroke(Color(hex: 0x3a2a30), lineWidth: 1.5).frame(width: 22 * s)
                        Rectangle().fill(Color(hex: 0x3a2a30)).frame(width: 1.5, height: 8 * s).offset(y: -4 * s)
                    }.position(x: 170 * s, y: 132 * s)
                case .torcedor:
                    HStack(spacing: 3 * s) {
                        ForEach(0..<4) { i in Rectangle().fill(i % 2 == 0 ? Color.black : Color.white).frame(width: 9 * s, height: 30 * s) }
                    }.opacity(0.85).position(x: 96 * s, y: 138 * s)
                case .emburrado:
                    Text("hmpf").font(.system(size: 13 * s, weight: .heavy, design: .rounded)).foregroundStyle(Color(hex: 0x3a2a30))
                        .position(x: 190 * s, y: 60 * s)
                case .escutando:
                    Image(systemName: "waveform").font(.system(size: 18 * s, weight: .bold)).foregroundStyle(Tema.rosa)
                        .position(x: 92 * s, y: 52 * s)
                default:
                    EmptyView()
                }
            }
        }
        .allowsHitTesting(false)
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
