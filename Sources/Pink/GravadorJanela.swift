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
    /// A janela, pros ganchos de teste fotografarem.
    var janelaDeTeste: NSWindow? { janela }


    func mostrar() {
        if janela == nil {
            let p = GravadorPainel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 300),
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
                let x = UserDefaults.standard.object(forKey: "gravadorX") as? CGFloat ?? v.maxX - 450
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
    @ObservedObject var estado = Estado.shared
    @Environment(\.colorScheme) var esquema

    var body: some View {
        VStack(spacing: 0) {
            cabecalho
            Divider().overlay(Tema.linha(esquema))
            VStack(alignment: .leading, spacing: 14) {
                radio
                if g.gravando { marcar }
                if c.tipo == .reuniao { tipoReuniao }
                if c.tipo == .reuniao || !c.anotacoes.isEmpty || g.gravando { anotacoes }
                if let e = c.erro { Text(e).font(.system(size: 12)).foregroundStyle(Tema.rosa) }
                if g.gravando { fechar }
            }
            .padding(14)
            Divider().overlay(Tema.linha(esquema))
            rodape
        }
        .frame(width: 430)
        .background(Tema.fundo(esquema))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Tema.linha(esquema), lineWidth: 1))
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geo in Color.clear.preference(key: AlturaChave.self, value: geo.size.height) })
        .onPreferenceChange(AlturaChave.self) { h in c.ajustar(h) }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: cabeçalho, igual ao da barra: o Pink, a pílula do modo e o título

    var cabecalho: some View {
        HStack(spacing: 10) {
            PinkDesenho(fase: g.gravando && !g.pausado ? .gravando : .parado).frame(width: 40, height: 36)
            HStack(spacing: 4) {
                ForEach(TipoGravacao.allCases) { t in
                    Button { c.tipo = t } label: {
                        Text(t.nome).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(c.tipo == t ? Tema.rosa : Tema.tinta(esquema).opacity(0.55))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(c.tipo == t ? Tema.rosa.opacity(0.13) : .clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 4)
            Button { c.esconder() } label: {
                Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold)).foregroundStyle(Tema.tinta(esquema).opacity(0.7))
                    .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.sutil(esquema)))
            }
            .buttonStyle(Apertar())
            .help("Minimiza pra ilha lá em cima. A gravação continua. (esc)")
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
    }

    // MARK: o rádio: botão grande, tempo e a onda

    var radio: some View {
        HStack(spacing: 16) {
            Button { c.alternar() } label: {
                ZStack {
                    Circle().fill(g.gravando ? Color.red : Tema.rosa).frame(width: 62, height: 62)
                    if g.gravando {
                        RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 21, height: 21)
                    } else {
                        Image(systemName: "mic.fill").font(.system(size: 23, weight: .semibold)).foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(Apertar())
            .disabled(c.parando)
            .keyboardShortcut(.return, modifiers: .command)
            .help(g.gravando ? "Parar e mandar pra revisão (⌘↩)" : "Gravar (⌘↩)")

            VStack(alignment: .leading, spacing: 7) {
                TextField(c.tipo == .reuniao ? "Título da reunião (opcional)" : "Do que é essa nota (opcional)", text: $c.titulo)
                    .textFieldStyle(.plain).font(.system(size: 16, weight: .medium)).foregroundStyle(Tema.tinta(esquema))
                HStack(spacing: 10) {
                    if g.gravando && !g.pausado { Circle().fill(.red).frame(width: 8, height: 8).modifier(Pulsar()) }
                    RelogioGravacao(tamanho: 24).foregroundStyle(Tema.tinta(esquema).opacity(g.gravando ? 1 : 0.35))
                    Medidor(nivel: g.pausado ? 0 : g.nivel).frame(height: 20)
                    if c.parando { ProgressView().controlSize(.small) }
                }
            }
        }
    }

    var marcar: some View {
        HStack(spacing: 8) {
            BotaoPink(titulo: g.pausado ? "Retomar" : "Pausar") { g.alternarPausa() }
                .keyboardShortcut("p", modifiers: .command)
            TextField("uma palavra pra marcar esse momento", text: $c.textoMarca)
                .textFieldStyle(.plain).font(.system(size: 12.5)).onSubmit { c.marcar() }
                .padding(.horizontal, 9).frame(height: 27)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.sutil(esquema)))
            BotaoPink(titulo: "Marcar") { c.marcar() }.keyboardShortcut("m", modifiers: .command)
        }
        .overlay(alignment: .bottomLeading) {
            if !g.marcas.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(g.marcas) { m in Chip(texto: "\(tempoTexto(m.t))\(m.texto.isEmpty ? "" : " " + m.texto)", cor: Tema.rosa) }
                    }
                }
                .offset(y: 26)
            }
        }
        .padding(.bottom, g.marcas.isEmpty ? 0 : 26)
    }

    var tipoReuniao: some View {
        VStack(alignment: .leading, spacing: 5) {
            Titulo(t: "Que reunião é")
            FlowLayout(espaco: 6) {
                ForEach(ModeloReuniao.allCases) { m in
                    Button { c.modelo = m.rawValue } label: {
                        Text(m.rawValue).font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(c.modelo == m.rawValue ? Tema.rosa : Tema.sutil(esquema)))
                            .foregroundStyle(c.modelo == m.rawValue ? Color.white : Tema.tinta(esquema).opacity(0.8))
                    }
                    .buttonStyle(Apertar())
                }
            }
        }
    }

    var anotacoes: some View {
        VStack(alignment: .leading, spacing: 5) {
            Titulo(t: "Minhas anotações")
            TextEditor(text: $c.anotacoes)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 64, maxHeight: 120)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.sutil(esquema)))
        }
    }

    /// Como terminar: mandar pra revisão, guardar só o áudio ou jogar fora (dois cliques).
    var fechar: some View {
        HStack(spacing: 8) {
            BotaoPink(titulo: c.tipo == .reuniao ? "Parar e montar a ata" : "Parar e separar os itens", primario: true) { c.alternar() }
            BotaoPink(titulo: "Só guardar o áudio") { c.parar(como: .soAudio) }
            Spacer(minLength: 4)
            Button { c.descartar() } label: {
                Text(c.confirmandoDescarte ? "Apagar mesmo?" : "Descartar")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(c.confirmandoDescarte ? Color.white : Tema.tinta(esquema).opacity(0.6))
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(c.confirmandoDescarte ? Color.red : .clear))
            }
            .buttonStyle(Apertar())
        }
    }

    // MARK: rodapé, igual ao da barra: a fala do Pink e os atalhos

    var rodape: some View {
        HStack(spacing: 10) {
            Text(g.gravando ? (g.pausado ? "Pausado. Ninguém tá ouvindo." : estado.fala)
                 : (c.tipo == .reuniao ? "Grava que eu monto a ata." : "Segura \(Prefs.shared.atalhoVoz.texto) e fala, tipo rádio."))
                .font(Tema.fala).foregroundStyle(Tema.tinta(esquema).opacity(0.75)).lineLimit(1)
            Spacer()
            Group {
                if g.gravando { Text("⌘P pausa"); Text("⌘M marca") }
                Text(g.gravando ? "⌘↩ para" : "⌘↩ grava")
                Text("esc minimiza")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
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
