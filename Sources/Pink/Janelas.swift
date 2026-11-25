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

    func atualizar() {
        if Prefs.shared.mascote { mostrar() } else { janela?.orderOut(nil) }
    }

    private func mostrar() {
        if janela == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 230, height: 240),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.contentView = NSHostingView(rootView: MascoteVista())
            if let v = NSScreen.main?.visibleFrame {
                let x = UserDefaults.standard.object(forKey: "mascoteX") as? CGFloat ?? v.maxX - 260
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
}

struct MascoteVista: View {
    @ObservedObject var estado = Estado.shared
    @State private var inicio: NSPoint?

    var body: some View {
        VStack(spacing: 2) {
            Text(estado.fala)
                .font(Tema.fala)
                .foregroundStyle(Color(hex: 0x221f24))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white)
                        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                )
                .overlay(alignment: .bottom) {
                    Triangulo().fill(Color.white).frame(width: 12, height: 7).offset(x: 18, y: 6)
                }
                .frame(maxWidth: 210)
                .animation(.easeInOut(duration: 0.2), value: estado.fala)
            PinkDesenho(fase: estado.fase)
                .frame(width: 190, height: 172)
                .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
        }
        .frame(width: 230, height: 240, alignment: .bottom)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { g in
                    if inicio == nil { inicio = Mascote.shared.origem }
                    Mascote.shared.arrastar(g.translation, inicio: inicio!)
                }
                .onEnded { _ in inicio = nil }
        )
        .onTapGesture(count: 2) { Prefs.shared.mascote = false; Mascote.shared.atualizar() }
        .onTapGesture { Painel.shared.mostrar() }
        .contextMenu {
            ForEach(Modo.allCases) { m in Button(m.nome) { Painel.shared.mostrar(m) } }
            Divider()
            Button("Voltar pro modo normal") { Prefs.shared.mascote = false; Mascote.shared.atualizar() }
        }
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
                LabeledContent("Barra de comando") { GravadorAtalho(atalho: $p.atalhoBarra) }
                LabeledContent("Nota de voz (segura)") { GravadorAtalho(atalho: $p.atalhoVoz) }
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
                Toggle("Mostrar a ilha", isOn: $p.mostrarIlha)
                Toggle("Modo mascote", isOn: $p.mascote).onChange(of: p.mascote) { _, _ in Mascote.shared.atualizar() }
                Picker("Modelo do Whisper", selection: $p.whisper) {
                    ForEach(["tiny", "base", "small", "medium"], id: \.self) { Text($0).tag($0) }
                }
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
