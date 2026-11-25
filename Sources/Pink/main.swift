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
        MenuBarra.shared.montar()
        Painel.shared.montar()
        Ilha.shared.montar()
        Mascote.shared.atualizar()

        let a = AtalhosGlobais.shared
        a.aoBarra = { Painel.shared.alternar() }
        a.aoVozApertar = { PainelModelo.shared.vozApertou() }
        a.aoVozSoltar = { PainelModelo.shared.vozSoltou() }
        a.instalar()

        Estado.shared.atualizarPendencias()
        // o macOS só lista o Pink em Microfone depois que ele pede; pede logo ao abrir
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Permissoes.shared.pedirSeNuncaPediu() }
        relogio = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { @MainActor in Estado.shared.atualizarPendencias() }
        }
        NotificationCenter.default.addObserver(forName: .pendenciasMudaram, object: nil, queue: .main) { _ in
            Task { @MainActor in Estado.shared.atualizarPendencias() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Permissoes.shared.atualizar()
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

    // pink://abrir?modo=anotar&texto=...&enviar=1
    // pink://voz-arquivo?caminho=/.../audio.m4a
    // pink://foto?janela=painel|ilha|mascote&saida=/tmp/x.png
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls { tratar(u) }
    }

    private func tratar(_ u: URL) {
        guard u.scheme == "pink" else { return }
        let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let m = PainelModelo.shared
        switch u.host {
        case "abrir":
            let pedido = (q["modo"] ?? "").lowercased()
            let modo = pedido.isEmpty ? nil : Modo.allCases.first { $0.nome.lowercased().hasPrefix(pedido) || "\($0)" == pedido }
            Painel.shared.mostrar(modo)
            Painel.shared.fixo = q["fixo"] == "1"
            if let t = q["texto"] { if modo == .colar { m.colado = t } else { m.texto = t } }
            if q["enviar"] == "1" { m.enviar() }
        case "voz-arquivo":
            if let c = q["caminho"] { Painel.shared.mostrar(.voz); m.processarVoz(URL(fileURLWithPath: c)) }
        case "reuniao-arquivo":
            if let c = q["caminho"] {
                Painel.shared.mostrar(.reuniao)
                if let t = q["notas"] { m.anotacoesReuniao = t }
                m.encerrarReuniao(arquivo: URL(fileURLWithPath: c))
            }
        case "acao":
            // ganchos de teste: rascunho de cobrança e cobrei pra um id
            let id = q["id"] ?? ""
            let p = m.pendencias.first { $0.id == id } ?? Pendencia(id: id, status: "aberta", titulo: q["titulo"] ?? id)
            Painel.shared.mostrar(.pendencias)
            Painel.shared.fixo = q["fixo"] == "1"
            if m.pendencias.isEmpty == false, !m.pendencias.contains(where: { $0.id == id }) { m.pendencias.insert(p, at: 0) }
            m.texto = q["filtro"] ?? ""
            switch q["nome"] {
            case "rascunho": m.rascunho(p)
            case "cobrei": m.cobrei(p)
            default: break
            }
        case "ilha":
            if q["expandir"] == "1" && !Ilha.shared.expandida { Ilha.shared.clicar() }
        case "diagnostico":
            let st = AVCaptureDevice.authorizationStatus(for: .audio)
            let nomes = [0: "naoPedido", 1: "restrito", 2: "negado", 3: "liberado"]
            let txt = "microfone \(nomes[st.rawValue] ?? "\(st.rawValue)")\nbundle \(Bundle.main.bundlePath)\nid \(Bundle.main.bundleIdentifier ?? "-")\ndispositivos \(AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices.map(\.localizedName))\n"
            try? txt.write(toFile: q["saida"] ?? NSTemporaryDirectory() + "pink-diag.txt", atomically: true, encoding: .utf8)
        case "tecla":
            // gancho de teste: manda uma tecla pela mesma porta do teclado (sendEvent da janela)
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
        case "foto":
            let saida = q["saida"] ?? NSTemporaryDirectory() + "pink.png"
            let alvo: NSWindow? = {
                switch q["janela"] {
                case "ilha": return Ilha.shared.janela
                default: return Painel.shared.janela
                }
            }()
            if let v = alvo?.contentView { foto(v, saida) }
        case "pendencias":
            MenuBarra.shared.abrirPendencias()
        default:
            Painel.shared.mostrar()
        }
    }

    private func foto(_ v: NSView, _ caminho: String) {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: caminho))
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
app.setActivationPolicy(.accessory)
app.run()
