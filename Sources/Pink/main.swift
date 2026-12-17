import AVFoundation
import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?
    private var prefs: NSWindow?
    private var relogio: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        montarMenuPrincipal()
        MenuBarra.shared.montar()
        Ilha.shared.montar()
        Ilha.shared.ligarGracinhas()
        Notificacoes.ligar()

        // nada se perde: gravações voltam do disco e a transcrição continua de onde parou
        Lixeira.esvaziarVelhos()
        Reunioes.shared.recarregar(retomar: true)

        Gravador.shared.aoParadaAutomatica = { aviso in
            GravadorJanela.shared.parar(como: .reuniao)
            Estado.shared.falar(aviso)
        }
        Estado.shared.gravandoAgora = { Gravador.shared.gravando }
        let d = DetectorChamada.shared
        d.aoComecarChamada = {
            guard Prefs.shared.perguntarChamada else { return }
            Ilha.shared.perguntarSeGrava()
            Notificacoes.chamada(DetectorChamada.shared.app)
        }
        d.aoAcabarChamada = { Ilha.shared.chamadaAcabou(); Notificacoes.limpar() }
        d.ligar()

        let a = AtalhosGlobais.shared
        a.aoJanela = { JanelaApp.shared.alternar() }
        a.aoGravar = { Gravador.shared.gravando ? GravadorJanela.shared.mostrar() : GravadorJanela.shared.comecar(tipo: .reuniao) }
        a.aoVoz = { Gravador.shared.gravando ? GravadorJanela.shared.alternar() : GravadorJanela.shared.comecar(tipo: .voz) }
        a.instalar()

        Pendencias.shared.carregar()
        // aberto à mão mostra a janela; subindo sozinho com o Mac fica só o ícone
        // "--quieto" é pra reinstalar sem abrir a janela na cara de quem está trabalhando
        if !AppDelegate.abertoNoLogin(notification) && !CommandLine.arguments.contains("--quieto") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { JanelaApp.shared.mostrar(.gravacoes) }
        }
        // o macOS só lista o Pink em Microfone depois que ele pede; pede logo ao abrir
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Permissoes.shared.pedirSeNuncaPediu() }
        // o cérebro muda por fora (outros agentes): relê a cada 10 min, é só um script rápido
        relogio = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            Task { @MainActor in Pendencias.shared.carregar() }
        }
        NotificationCenter.default.addObserver(forName: .pendenciasMudaram, object: nil, queue: .main) { _ in
            Task { @MainActor in Pendencias.shared.carregar() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        JanelaApp.shared.mostrar()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Menu do app (aparece quando o Pink está na frente). Sem o menu Editar, copiar e colar não funcionam nos campos.
    private func montarMenuPrincipal() {
        let principal = NSMenu()
        let app = NSMenu(title: "Pink")
        app.addItem(withTitle: "Preferências...", action: #selector(abrirPrefs), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Esconder o Pink", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Sair do Pink", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let itemApp = NSMenuItem(); itemApp.submenu = app; principal.addItem(itemApp)

        let editar = NSMenu(title: "Editar")
        editar.addItem(withTitle: "Desfazer", action: Selector(("undo:")), keyEquivalent: "z")
        editar.addItem(withTitle: "Refazer", action: Selector(("redo:")), keyEquivalent: "Z")
        editar.addItem(.separator())
        editar.addItem(withTitle: "Recortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editar.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editar.addItem(withTitle: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editar.addItem(withTitle: "Selecionar tudo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let itemEditar = NSMenuItem(); itemEditar.submenu = editar; principal.addItem(itemEditar)

        let ir = NSMenu(title: "Ir")
        ir.addItem(withTitle: "Pendências", action: #selector(irPendencias), keyEquivalent: "1").target = self
        ir.addItem(withTitle: "Gravações", action: #selector(irGravacoes), keyEquivalent: "2").target = self
        ir.addItem(.separator())
        ir.addItem(withTitle: "Gravar reunião", action: #selector(gravarReuniao), keyEquivalent: "r").target = self
        ir.addItem(withTitle: "Ler o cérebro de novo", action: #selector(reler), keyEquivalent: "R").target = self
        let itemIr = NSMenuItem(); itemIr.submenu = ir; principal.addItem(itemIr)

        let janela = NSMenu(title: "Janela")
        janela.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        janela.addItem(withTitle: "Fechar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let itemJanela = NSMenuItem(); itemJanela.submenu = janela; principal.addItem(itemJanela)
        NSApp.mainMenu = principal
        NSApp.windowsMenu = janela
    }

    @objc func abrirPrefs() { abrirPreferencias() }
    @objc func irPendencias() { JanelaApp.shared.mostrar(.pendencias) }
    @objc func irGravacoes() { JanelaApp.shared.mostrar(.gravacoes) }
    @objc func gravarReuniao() { GravadorJanela.shared.comecar(tipo: .reuniao) }
    @objc func reler() { Pendencias.shared.carregar() }

    func applicationDidBecomeActive(_ notification: Notification) {
        Permissoes.shared.atualizar()
    }

    static func abertoNoLogin(_ n: Notification) -> Bool {
        if let e = NSAppleEventManager.shared().currentAppleEvent,
           e.eventID == kAEOpenApplication,
           e.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem { return true }
        return false
    }

    func abrirPreferencias() {
        if prefs == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: PreferenciasVista()))
            w.title = "Preferências do Pink"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            prefs = w
        }
        NSApp.activate(ignoringOtherApps: true)
        prefs?.makeKeyAndOrderFront(nil)
    }

    // Links pink://. Qualquer página ou app pode abrir um, então:
    // - sempre valem só os que não leem nem gravam nada: abrir as pendências e as gravações;
    // - os ganchos de teste só funcionam com `defaults write br.com.f2r.pink ganchosDeTeste -bool true`;
    // - nenhum grava no cérebro, e os que escrevem arquivo escrevem só em <tmp>/pink-teste.
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls { tratar(u) }
    }

    static var ganchosDeTeste: Bool { UserDefaults.standard.bool(forKey: "ganchosDeTeste") }

    private func tratar(_ u: URL) {
        guard u.scheme == "pink" else { return }
        let q = Dictionary((URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                           uniquingKeysWith: { a, _ in a })
        switch u.host {
        case "pendencias": JanelaApp.shared.mostrar(.pendencias)
        case "gravacoes": JanelaApp.shared.mostrar(.gravacoes)
        default:
            guard AppDelegate.ganchosDeTeste else { JanelaApp.shared.mostrar(); return }
            ganchoDeTeste(u.host ?? "", q)
        }
    }

    private func ganchoDeTeste(_ nome: String, _ q: [String: String]) {
        switch nome {
        case "janela":
            // abre uma tela sem pegar o teclado (pra fotografar)
            JanelaApp.shared.mostrar(Secao(rawValue: q["secao"] ?? "gravacoes"), gravacao: q["gravacao"], semFoco: true)
            if q["limpar"] == "1" { JanelaApp.shared.gravacao = nil }
            if let b = q["busca"] { Pendencias.shared.busca = b }
        case "chamada":
            // finge que uma chamada ligou o microfone (só a pergunta, nada grava)
            // só a ilha; notificar=1 manda a notificação de verdade também
            if q["acabou"] == "1" { DetectorChamada.shared.aoAcabarChamada() }
            else if q["notificar"] == "1" { DetectorChamada.shared.aoComecarChamada() }
            else { Ilha.shared.perguntarSeGrava() }
        case "ilha":
            if q["gracinha"] == "1" { Ilha.shared.gracinha() }
            if q["expandir"] == "1" && !Ilha.shared.expandida { Ilha.shared.clicar() }
            if q["expandir"] == "0" && Ilha.shared.expandida { Ilha.shared.clicar() }
            if let h = q["hover"] { Ilha.shared.hover = h == "1" }
        case "folha-radio":
            let r = ImageRenderer(content: FolhaRadio())
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: AppDelegate.saidaDeTeste(q["saida"], padrao: "folha-radio.png"))
            }
        case "gravador":
            // mostra o gravador; gravar=1 grava de verdade e descartar=1 apaga o que gravou (pra fotografar os estados)
            let gj = GravadorJanela.shared
            if let t = q["tipo"], q["gravar"] != "1" { gj.tipo = t == "voz" ? .voz : .reuniao }
            if q["gravar"] == "1" { gj.comecar(tipo: q["tipo"] == "voz" ? .voz : .reuniao) } else { gj.mostrar() }
            if q["marcar"] == "1" { gj.textoMarca = "valor"; gj.marcar() }
            if q["minimizar"] == "1" { gj.esconder() }
            if q["descartar"] == "1" { Gravador.shared.descartar(); Estado.shared.gravandoAgora = { false }; Estado.shared.entrar(.parado)
                Estado.shared.gravandoAgora = { Gravador.shared.gravando }; gj.esconder() }
        case "diagnostico":
            let st = AVCaptureDevice.authorizationStatus(for: .audio)
            let nomes = [0: "naoPedido", 1: "restrito", 2: "negado", 3: "liberado"]
            let p = Pendencias.shared
            let txt = "microfone \(nomes[st.rawValue] ?? "\(st.rawValue)")\nbundle \(Bundle.main.bundlePath)\n"
                + "contador \(p.total.map(String.init) ?? "-")\ncom voce \(p.comVoce.count)\npra hoje \(p.praHoje.count)\n"
                + "com outras pessoas \(p.comOutras.reduce(0) { $0 + $1.itens.count }) itens em \(p.comOutras.count) pessoas\n"
                + "microfones \(DetectorChamada.entradas().count), algum ligado \(DetectorChamada.algumMicrofoneLigado())\n"
            try? txt.write(to: AppDelegate.saidaDeTeste(q["saida"], padrao: "diagnostico.txt"), atomically: true, encoding: .utf8)
        case "foto":
            let alvo: NSWindow? = q["janela"] == "ilha" ? Ilha.shared.janela
                : (q["janela"] == "gravador" ? GravadorJanela.shared.janelaDeTeste : JanelaApp.shared.janela)
            if let w = alvo { fotoJanela(w, AppDelegate.saidaDeTeste(q["saida"], padrao: "foto.png")) }
        default:
            JanelaApp.shared.mostrar()
        }
    }

    /// Arquivo de saída dos ganchos: sempre em <tmp>/pink-teste, só o nome vem da URL.
    static func saidaDeTeste(_ pedido: String?, padrao: String) -> URL {
        let pasta = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pink-teste")
        try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let nome = URL(fileURLWithPath: pedido ?? padrao).lastPathComponent
        return pasta.appendingPathComponent(nome.isEmpty || nome.hasPrefix(".") ? padrao : nome)
    }

    /// Só aceita arquivo que, resolvido, fica dentro da pasta de áudios.
    static func dentroDosAudios(_ caminho: String) -> URL? {
        let pasta = URL(fileURLWithPath: Prefs.shared.audios).standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let url = URL(fileURLWithPath: caminho).standardizedFileURL.resolvingSymlinksInPath()
        return url.path.hasPrefix(pasta) ? url : nil
    }

    /// Foto da própria janela pelo servidor de janelas (pega tudo que está na tela, inclusive ScrollView).
    /// Janela do próprio app não precisa de permissão de gravação de tela.
    private func fotoJanela(_ w: NSWindow, _ destino: URL) {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let f = unsafeBitCast(sym, to: Fn.self)
        guard let img = f(.null, 1 << 3, UInt32(w.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue() else { return }
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: destino)
    }

    private func foto(_ v: NSView, _ destino: URL) {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: destino)
    }
}

// MARK: - main

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--icone"), i + 1 < args.count {
    // usado pelo build.sh pra gerar o ícone do app a partir do desenho
    MainActor.assumeIsolated {
        let pasta = args[i + 1]
        try? FileManager.default.createDirectory(atPath: pasta, withIntermediateDirectories: true)
        for (lado, nome) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"),
                             (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
            if let img = PinkImagem.icone(CGFloat(lado)), let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(pasta)/icon_\(nome).png"))
            }
        }
    }
    exit(0)
}

if let i = args.firstIndex(of: "--transcrever"), i + 1 < args.count {
    // confere o transcritor pelo Terminal, sem abrir o app: Pink --transcrever <cópia do áudio>
    let audio = URL(fileURLWithPath: args[i + 1])
    Task.detached {
        do { print(try await Transcricao.transcrever(audio)); exit(0) }
        catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
    }
    dispatchMain()
}

let app = NSApplication.shared
let delegado = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegado
// na Dock por padrão; dá pra voltar a ser só da barra de menu nas Preferências
app.setActivationPolicy(Prefs.shared.dock ? .regular : .accessory)
app.run()
