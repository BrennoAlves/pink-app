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
        Painel.shared.montar()
        Ilha.shared.montar()

        // nada se perde: revisões e gravações voltam do disco
        PainelModelo.shared.restaurarRevisoes()
        Lixeira.esvaziarVelhos()
        Reunioes.shared.recarregar(retomar: true)
        Companheiro.shared.ligar()
        Mascote.shared.atualizar()

        PainelModelo.shared.aoPedirPainel = { Painel.shared.mostrar() }
        Gravador.shared.aoParadaAutomatica = { aviso in
            GravadorJanela.shared.parar(como: .reuniao)
            Estado.shared.falar(aviso)
        }
        DetectorChamada.shared.aoComecarChamada = { Ilha.shared.perguntarSeGrava() }
        Estado.shared.gravandoAgora = { Gravador.shared.gravando }
        DetectorChamada.shared.ligar()

        let a = AtalhosGlobais.shared
        a.aoBarra = { Painel.shared.alternar() }
        a.aoVozApertar = { PainelModelo.shared.vozApertou() }
        a.aoVozSoltar = { PainelModelo.shared.vozSoltou() }
        a.instalar()

        Estado.shared.atualizarPendencias()
        Radar.shared.atualizar()
        // aberto à mão mostra a barra; subindo sozinho com o Mac fica só o ícone
        if !AppDelegate.abertoNoLogin(notification) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { Painel.shared.mostrar() }
        }
        // o macOS só lista o Pink em Microfone depois que ele pede; pede logo ao abrir
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Permissoes.shared.pedirSeNuncaPediu() }
        relogio = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in Estado.shared.atualizarPendencias(); Radar.shared.atualizar() }
        }
        NotificationCenter.default.addObserver(forName: .pendenciasMudaram, object: nil, queue: .main) { _ in
            Task { @MainActor in Estado.shared.atualizarPendencias() }
        }
    }

    /// Abrir o Pink de novo (Spotlight, Launchpad, Finder) com ele já rodando mostra a barra de comando.
    /// Clicar no Pink na Dock (ou abrir de novo pelo Spotlight) abre a janela do app.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        JanelaApp.shared.mostrar()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Menu do app (aparece quando o Pink está na frente). Sem o menu Editar, copiar e colar não funcionam nos campos.
    private func montarMenuPrincipal() {
        let principal = NSMenu()
        let app = NSMenu(title: "Pink")
        app.addItem(withTitle: "Abrir o Pink", action: #selector(abrirJanela), keyEquivalent: "0").target = self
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
        for (i, s) in Secao.allCases.enumerated() {
            let it = NSMenuItem(title: s.nome, action: #selector(irPara(_:)), keyEquivalent: "")
            it.tag = i; it.target = self
            if i < 6 { it.keyEquivalent = "\(i + 1)"; it.keyEquivalentModifierMask = [.command, .option] }
            ir.addItem(it)
        }
        ir.addItem(.separator())
        ir.addItem(withTitle: "Gravar reunião", action: #selector(gravarReuniao), keyEquivalent: "r").target = self
        let itemIr = NSMenuItem(); itemIr.submenu = ir; principal.addItem(itemIr)

        let janela = NSMenu(title: "Janela")
        janela.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        janela.addItem(withTitle: "Fechar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let itemJanela = NSMenuItem(); itemJanela.submenu = janela; principal.addItem(itemJanela)
        NSApp.mainMenu = principal
        NSApp.windowsMenu = janela
    }

    @objc func abrirJanela() { JanelaApp.shared.mostrar() }
    @objc func abrirPrefs() { abrirPreferencias() }
    @objc func irPara(_ s: NSMenuItem) { JanelaApp.shared.mostrar(Secao.allCases[s.tag]) }
    @objc func gravarReuniao() { GravadorJanela.shared.comecar(tipo: .reuniao) }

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
    // - sempre valem só os que não leem nem gravam nada: abrir um modo e abrir as pendências;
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
        let m = PainelModelo.shared
        switch u.host {
        case "abrir":
            let modo = Modo.pelo(nome: q["modo"] ?? "")
            let semFoco = AppDelegate.ganchosDeTeste && q["foco"] == "0"
            Painel.shared.mostrar(modo, semFoco: semFoco)
            guard AppDelegate.ganchosDeTeste else { return }
            if q["fechar"] == "1" { Painel.shared.esconder(); return }
            Painel.shared.fixo = semFoco || q["fixo"] == "1"
            if let t = q["texto"] { if modo == .colar { m.colado = t } else { m.texto = t } }
            if q["enviar"] == "1" { m.enviar() }
        case "pendencias":
            MenuBarra.shared.abrirPendencias()
        default:
            guard AppDelegate.ganchosDeTeste else { Painel.shared.mostrar(); return }
            ganchoDeTeste(u.host ?? "", q)
        }
    }

    private func ganchoDeTeste(_ nome: String, _ q: [String: String]) {
        let m = PainelModelo.shared
        switch nome {
        case "conversa":
            // conversa de exemplo pra fotografar; a de verdade não é tocada nem salva
            let c = Conversa.shared
            JanelaApp.shared.mostrar(.conversa, semFoco: true)
            if q["amostra"] == "0" { c.sairDaAmostra(); return }
            if q["amostra"] == "1" { c.mostrarAmostra(Conversa.exemplo) }
            guard c.amostra else { return }
            if let n = Int(q["citar"] ?? ""), c.mensagens.indices.contains(n) { c.citar(c.mensagens[n]) }
            if let r = q["selecionar"]?.split(separator: "-").compactMap({ Int($0) }), r.count == 2,
               c.mensagens.indices.contains(r[0]), c.mensagens.indices.contains(r[1]) {
                c.comecarSelecao(c.mensagens[r[0]]); c.tocar(c.mensagens[r[1]], shift: true)
            }
            if q["sair-selecao"] == "1" { c.sairSelecao() }
            if q["acao"] == "1", let m = c.mensagens.last(where: { !$0.deMim && $0.acoes.contains { $0.tipo == .pendencia } }),
               let a = m.acoes.first(where: { $0.tipo == .pendencia }) { c.executar(a, em: m) }
            if let t = q["enviar"] { c.enviar(t) }
        case "descartar":
            // joga fora a revisão que está aberta na barra (pra limpar depois de um teste)
            m.descartar(m.modo)
        case "com-outras":
            ComOutrasPessoas.abertaDeTeste = q["abrir"] == "1"
            if ComOutrasPessoas.abertaDeTeste { Estado.shared.carregarComOutras() }
        case "pendencia-aberta":
            // mostra os botões da n-ésima pendência, como se o mouse estivesse em cima
            let lista = m.pendenciasFiltradas
            let n = Int(q["n"] ?? "") ?? -1
            LinhaPendencia.abertaDeTeste = lista.indices.contains(n) ? lista[n].id : nil
            m.objectWillChange.send()
        case "voz-arquivo", "reuniao-arquivo":
            // só áudio que já está na pasta de áudios (a transcrição grava o .txt do lado)
            guard let c = q["caminho"], let url = AppDelegate.dentroDosAudios(c) else { return }
            if nome == "voz-arquivo" {
                Painel.shared.mostrar(.voz)
                m.processarVoz(url)
            } else {
                Painel.shared.mostrar(.reuniao)
                if let t = q["notas"] { m.anotacoesReuniao = t }
                m.encerrarReuniao(arquivo: url)
            }
        case "rascunho":
            // rascunho de cobrança de uma pendência que está na lista (só lê)
            guard let p = m.pendencias.first(where: { $0.id == q["id"] }) else { return }
            Painel.shared.mostrar(.pendencias)
            Painel.shared.fixo = q["fixo"] == "1"
            m.texto = q["filtro"] ?? ""
            m.rascunho(p)
        case "ilha":
            if q["expandir"] == "1" && !Ilha.shared.expandida { Ilha.shared.clicar() }
            if q["expandir"] == "0" && Ilha.shared.expandida { Ilha.shared.clicar() }
            if let h = q["hover"] { Ilha.shared.hover = h == "1" }
        case "mascote":
            if let l = q["ligar"] { Prefs.shared.mascote = l == "1"; Mascote.shared.atualizar() }
            if let h = q["humor"] { Companheiro.shared.humorForcado = Humor(rawValue: h) }
            if let r = q["recado"] {
                Companheiro.shared.recadoDeTeste(r.isEmpty ? nil : Recado(tema: "teste", texto: r, urgencia: 2, acao: .hoje, rotuloAcao: "Abrir o Hoje"))
            }
            if q["menu"] != nil { NotificationCenter.default.post(name: .mascoteMenu, object: q["menu"] == "1") }
        case "folha-mascote":
            let r = ImageRenderer(content: FolhaMascote())
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: AppDelegate.saidaDeTeste(q["saida"], padrao: "folha.png"))
            }
        case "gravador":
            // mostra o gravador; gravar=1 grava de verdade e descartar=1 apaga o que gravou (pra fotografar os estados)
            let gj = GravadorJanela.shared
            if q["gravar"] == "1" { gj.comecar(tipo: q["tipo"] == "voz" ? .voz : .reuniao) } else { gj.mostrar() }
            if q["marcar"] == "1" { gj.textoMarca = "valor"; gj.marcar() }
            if q["minimizar"] == "1" { gj.esconder() }
            if q["descartar"] == "1" { Gravador.shared.descartar(); Estado.shared.gravandoAgora = { false }; Estado.shared.entrar(.parado)
                Estado.shared.gravandoAgora = { Gravador.shared.gravando }; gj.esconder() }
        case "tecla":
            // manda uma tecla pela mesma porta do teclado (sendEvent da janela)
            if let j = Painel.shared.janela, let c = UInt16(q["codigo"] ?? "") {
                var f: NSEvent.ModifierFlags = []
                if q["shift"] == "1" { f.insert(.shift) }
                if q["cmd"] == "1" { f.insert(.command) }
                let ch = q["char"] ?? (c == 48 ? "\t" : c == 53 ? "\u{1b}" : "")
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: j.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch,
                                            isARepeat: false, keyCode: c) {
                    j.sendEvent(e)
                }
            }
        case "diagnostico":
            let st = AVCaptureDevice.authorizationStatus(for: .audio)
            let nomes = [0: "naoPedido", 1: "restrito", 2: "negado", 3: "liberado"]
            let saida = AppDelegate.saidaDeTeste(q["saida"], padrao: "diagnostico.txt")
            Task { @MainActor in
                let a = await Cerebro.real.abertas()
                let e = await Cerebro.real.esperando()
                let txt = "microfone \(nomes[st.rawValue] ?? "\(st.rawValue)")\nbundle \(Bundle.main.bundlePath)\n"
                    + "contador \(Estado.shared.pendenciasAbertas.map(String.init) ?? "-")\n"
                    + "lista com o Brenno \(a.lista.count) (rodapé \(a.total))\n"
                    + "com outras pessoas \(e.grupos.reduce(0) { $0 + $1.itens.count }) itens em \(e.grupos.count) pessoas\n"
                try? txt.write(to: saida, atomically: true, encoding: .utf8)
            }
        case "janela":
            // abre uma tela da janela do app (pra fotografar)
            JanelaApp.shared.mostrar(Secao(rawValue: q["secao"] ?? "hoje"), gravacao: q["gravacao"], pessoa: q["pessoa"], semFoco: true)
        case "foto":
            let alvo: NSWindow? = q["janela"] == "ilha" ? Ilha.shared.janela : (q["janela"] == "app" ? JanelaApp.shared.janela
                                  : (q["janela"] == "gravador" ? GravadorJanela.shared.janelaDeTeste
                                     : (q["janela"] == "mascote" ? Mascote.shared.janelaDeTeste : Painel.shared.janela)))
            if q["janela"] != nil, let w = alvo {
                fotoJanela(w, AppDelegate.saidaDeTeste(q["saida"], padrao: "foto.png"))
            } else if let v = alvo?.contentView { foto(v, AppDelegate.saidaDeTeste(q["saida"], padrao: "foto.png")) }
        default:
            Painel.shared.mostrar()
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

let app = NSApplication.shared
let delegado = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegado
// na Dock por padrão; dá pra voltar a ser só da barra de menu nas Preferências
app.setActivationPolicy(Prefs.shared.dock ? .regular : .accessory)
app.run()
