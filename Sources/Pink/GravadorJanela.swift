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

/// O gravador estilo walkie-talkie. Segurar ⌥⇧V grava e soltar manda pra revisão; tocar deixa gravando livre.
/// Esc só esconde a janela: a gravação continua e a ilha mostra o ponto vermelho. Nada some sem um segundo clique.
@MainActor
final class GravadorJanela: ObservableObject {
    static let shared = GravadorJanela()

    @Published var tipo: TipoGravacao = .voz
    @Published var titulo = ""
    @Published var anotacoes = ""
    @Published var modelo = ModeloReuniao.geral.rawValue
    @Published var textoMarca = ""
    @Published var confirmandoDescarte = false
    @Published var erro: String?
    @Published private(set) var parando = false
    /// A janela do gravador está na tela (a ilha some com a gravação enquanto ela estiver).
    @Published private(set) var visivel = false

    private var janela: GravadorPainel?
    var gravador: Gravador { Gravador.shared }


    func mostrar() {
        if janela == nil {
            let p = GravadorPainel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 440),
                                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .floating
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.hidesOnDeactivate = false
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: GravadorVista())
            p.contentView = host
            if let v = NSScreen.main?.visibleFrame {
                let x = UserDefaults.standard.object(forKey: "gravadorX") as? CGFloat ?? v.maxX - 420
                let y = UserDefaults.standard.object(forKey: "gravadorY") as? CGFloat ?? v.maxY - 470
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
                PainelModelo.shared.escolher(.voz)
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

struct GravadorVista: View {
    @ObservedObject var c = GravadorJanela.shared
    @ObservedObject var g = Gravador.shared
    @Environment(\.colorScheme) var esquema

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                PinkDesenho(fase: g.gravando ? .gravando : .parado).frame(width: 38, height: 34)
                Picker("", selection: $c.tipo) {
                    ForEach(TipoGravacao.allCases) { Text($0.nome).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                Spacer()
                Button { c.esconder() } label: {
                    Label("Minimizar", systemImage: "arrow.down.right.and.arrow.up.left").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered).controlSize(.small)
                .help("Minimiza pra ilha lá em cima. A gravação continua. (esc)")
            }

            TextField(c.tipo == .reuniao ? "Título da reunião (opcional)" : "Do que é essa nota (opcional)", text: $c.titulo)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .medium))

            if c.tipo == .reuniao {
                Picker("Tipo", selection: $c.modelo) {
                    ForEach(ModeloReuniao.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .font(.system(size: 12))
            }

            // o rádio: nível, tempo e o botão grande
            HStack(spacing: 14) {
                Button { c.alternar() } label: {
                    ZStack {
                        Circle().fill(g.gravando ? Color.red : Tema.rosa).frame(width: 58, height: 58)
                        if g.gravando {
                            RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 20, height: 20)
                        } else {
                            Image(systemName: "mic.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(c.parando)
                .help(g.gravando ? "Parar e mandar pra revisão (⌘↩)" : "Gravar")

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if g.gravando && !g.pausado {
                            Circle().fill(.red).frame(width: 8, height: 8).modifier(Pulsar())
                        }
                        RelogioGravacao()
                        if g.pausado { Text("pausado").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange) }
                        if c.parando { ProgressView().controlSize(.small) }
                    }
                    Medidor(nivel: g.pausado ? 0 : g.nivel).frame(height: 18)
                }
            }

            if g.gravando {
                HStack(spacing: 8) {
                    Button(g.pausado ? "Retomar" : "Pausar") { g.alternarPausa() }
                        .keyboardShortcut(.space, modifiers: [])
                    TextField("marcar com uma palavra", text: $c.textoMarca)
                        .textFieldStyle(.roundedBorder).font(.system(size: 12))
                        .onSubmit { c.marcar() }
                    Button("Marcar") { c.marcar() }.keyboardShortcut("m", modifiers: .command)
                }
                .font(.system(size: 12))
            }

            if !g.marcas.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(g.marcas) { m in
                            Text("\(tempoTexto(m.t))\(m.texto.isEmpty ? "" : " " + m.texto)")
                                .font(.system(size: 11, design: .monospaced))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Capsule().fill(Tema.rosa.opacity(0.15)))
                                .foregroundStyle(Tema.rosa)
                        }
                    }
                }
            }

            if c.tipo == .reuniao || !c.anotacoes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Titulo(t: "Minhas anotações")
                    TextEditor(text: $c.anotacoes)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 70, maxHeight: 120)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.sutil(esquema)))
                }
            }

            if let e = c.erro { Text(e).font(.system(size: 12)).foregroundStyle(.red) }

            if g.gravando {
                HStack(spacing: 8) {
                    Menu("Parar e salvar como") {
                        Button("Nota de voz (vira itens pra revisar)") { c.parar(como: .voz) }
                        Button("Reunião (vira ata pra revisar)") { c.parar(como: .reuniao) }
                        Button("Só o áudio (decido depois)") { c.parar(como: .soAudio) }
                    }
                    .fixedSize()
                    Button("Parar") { c.alternar() }.keyboardShortcut(.return, modifiers: .command)
                    Spacer()
                    Button(c.confirmandoDescarte ? "Clique de novo pra apagar" : "Descartar") { c.descartar() }
                        .foregroundStyle(c.confirmandoDescarte ? .red : .secondary)
                }
                .font(.system(size: 12))
            } else {
                Text(c.tipo == .reuniao ? "Grava em pedaços de 5 min. Para sozinho depois de 15 min em silêncio."
                     : "Segure ⌥⇧V pra falar como num rádio. Soltou, eu separo os itens.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 400)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Tema.fundo(esquema))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Tema.linha(esquema)))
        )
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geo in Color.clear.preference(key: AlturaChave.self, value: geo.size.height) })
        .onPreferenceChange(AlturaChave.self) { h in c.ajustar(h) }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Tempo gravado (sem as pausas), atualizado na tela.
struct RelogioGravacao: View {
    @ObservedObject var g = Gravador.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Text(tempoTexto(g.tempo))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }
}
