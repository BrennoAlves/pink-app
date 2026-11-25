import AppKit
import SwiftUI

final class PainelJanela: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Toda tecla da janela passa aqui antes do campo de texto: tab, esc, setas e ⌘ com o número do modo são do Pink.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, MainActor.assumeIsolated({ Painel.shared.tecla(event) }) { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, MainActor.assumeIsolated({ Painel.shared.tecla(event) }) { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// Esc padrão de painel fecha a janela; aqui quem decide é o Pink.
    override func cancelOperation(_ sender: Any?) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: windowNumber,
                                 context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
        if let e { _ = MainActor.assumeIsolated { Painel.shared.tecla(e) } }
    }
}

/// Barra de comando flutuante (⌥⇧P).
@MainActor
final class Painel: NSObject, NSWindowDelegate {
    static let shared = Painel()

    let largura: CGFloat = 700
    private(set) var janela: PainelJanela!
    private var altura: CGFloat = 110
    private var visivelTela: NSRect = .zero
    private var topo: CGFloat = 0
    /// Segura o painel aberto mesmo sem foco (usado em teste e demonstração, via pink://abrir?fixo=1). Esc solta.
    var fixo = false

    func montar() {
        let j = PainelJanela(contentRect: NSRect(x: 0, y: 0, width: largura, height: altura),
                             styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                             backing: .buffered, defer: false)
        j.isFloatingPanel = true
        j.level = .floating
        j.backgroundColor = .clear
        j.isOpaque = false
        j.hasShadow = true
        j.hidesOnDeactivate = false
        j.isMovableByWindowBackground = true
        j.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        j.delegate = self
        let host = NSHostingView(rootView: PainelRaiz(aoAltura: { [weak self] h in self?.ajustar(h) }))
        host.wantsLayer = true
        host.sizingOptions = [] // quem manda no tamanho é o ajustar(), senão AppKit e SwiftUI brigam
        j.contentView = host
        janela = j
    }

    var visivel: Bool { janela?.isVisible == true }

    func alternar() { visivel ? esconder() : mostrar() }

    /// `semFoco` é só pras fotos de teste: aparece sem ativar o app nem pegar o teclado de quem está digitando.
    func mostrar(_ modo: Modo? = nil, semFoco: Bool = false) {
        if janela == nil { montar() }
        if let modo { PainelModelo.shared.escolher(modo) }
        let tela = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let v = tela.visibleFrame
        // cabe na tela: no máximo 700 pt, e o topo sobe se precisar
        PainelModelo.shared.alturaMax = min(700, v.height - 40)
        topo = v.maxY - v.height * 0.18
        visivelTela = v
        altura = min(altura, PainelModelo.shared.alturaMax)
        let cima = topo - altura < v.minY + 20 ? min(v.maxY - 20, v.minY + 20 + altura) : topo
        janela.setFrame(NSRect(x: v.midX - largura / 2, y: cima - altura, width: largura, height: altura), display: true)
        if semFoco {
            fixo = true
            janela.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            janela.makeKeyAndOrderFront(nil)
            PainelModelo.shared.foco += 1
        }
        Estado.shared.atualizarPendencias()
    }

    func esconder() {
        fixo = false
        janela?.orderOut(nil)
        let m = PainelModelo.shared
        m.aoEsconderPainel()
    }

    func windowDidResignKey(_ notification: Notification) {
        // some ao perder o foco
        if !fixo { esconder() }
    }

    private func ajustar(_ h: CGFloat) {
        let nova = min(max(h.rounded(), 110), PainelModelo.shared.alturaMax)
        guard abs(nova - altura) > 0.5, let j = janela else { altura = nova; return }
        altura = nova
        if topo == 0 { topo = j.frame.maxY }
        var f = j.frame
        var cima = topo
        if visivelTela != .zero && cima - nova < visivelTela.minY + 20 { cima = min(visivelTela.maxY - 20, visivelTela.minY + 20 + nova) }
        f.origin.y = cima - nova
        f.size.height = nova
        j.setFrame(f, display: true, animate: false)
    }

    /// true = engoliu a tecla.
    func tecla(_ e: NSEvent) -> Bool {
        let m = PainelModelo.shared
        let cmd = e.modifierFlags.contains(.command)
        let vazio = m.texto.isEmpty
        switch Int(e.keyCode) {
        case 53: // esc: cancela o que roda, senão volta pra lista, e na lista fecha
            if m.rodando { m.cancelar() }
            else if !m.inicio || !m.texto.isEmpty { m.texto = ""; m.voltarInicio() }
            else { esconder() }
            return true
        case 48: // tab
            m.proximoModo(e.modifierFlags.contains(.shift) ? -1 : 1)
            return true
        case 126, 125: // setas
            guard m.inicio && vazio else { return false }
            let total = Modo.allCases.count + min(m.cobrarHoje.count, 5)
            m.selecao = (m.selecao + (e.keyCode == 125 ? 1 : -1) + total) % total
            return true
        case 36, 76: // return
            if cmd { m.enviar(); return true }
            if m.modo == .colar && !m.inicio { return false }
            if m.inicio && vazio { m.enviar(); return true }
            return false
        default:
            if cmd, let c = e.charactersIgnoringModifiers, let n = Int(c), let modo = Modo.allCases.first(where: { $0.numero == n }) {
                m.escolher(modo)
                return true
            }
            if cmd, e.charactersIgnoringModifiers == "," { AppDelegate.shared?.abrirPreferencias(); return true }
            if cmd, e.charactersIgnoringModifiers == "." { m.cancelar(); return true }
            return false
        }
    }
}

// MARK: - Raiz

struct AlturaChave: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct CorpoAlturaChave: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PainelRaiz: View {
    var aoAltura: (CGFloat) -> Void
    @ObservedObject var m = PainelModelo.shared
    @ObservedObject var estado = Estado.shared
    @Environment(\.colorScheme) var esquema
    @FocusState private var focado: Bool
    @State private var corpoAltura: CGFloat = 0

    // cabeçalho 66 + rodapé 36 + duas divisórias
    var maxCorpo: CGFloat { m.alturaMax - 66 - 36 - 2 }

    var body: some View {
        VStack(spacing: 0) {
            cabecalho
            if temCorpo {
                Divider().overlay(Tema.linha(esquema))
                ScrollView(.vertical) {
                    corpo
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(GeometryReader { g in Color.clear.preference(key: CorpoAlturaChave.self, value: g.size.height) })
                }
                .frame(height: min(max(corpoAltura, 1), maxCorpo))
                .onPreferenceChange(CorpoAlturaChave.self) { corpoAltura = $0 }
            }
            Divider().overlay(Tema.linha(esquema))
            rodape
        }
        .frame(width: 700)
        .background(Tema.fundo(esquema))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Tema.linha(esquema), lineWidth: 1))
        .background(GeometryReader { g in Color.clear.preference(key: AlturaChave.self, value: g.size.height) })
        .onPreferenceChange(AlturaChave.self) { aoAltura($0) }
        .onChange(of: m.foco) { _, _ in focado = true }
        .onAppear { focado = true }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    var temCorpo: Bool { true }

    // MARK: cabeçalho

    var cabecalho: some View {
        HStack(spacing: 12) {
            PinkDesenho(fase: estado.fase)
                .frame(width: 40, height: 36)
            Text(m.modo.nome)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Tema.rosa)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Capsule().fill(Tema.rosa.opacity(0.13)))
                .onTapGesture { m.voltarInicio() }
            TextField(m.modo.dica, text: $m.texto)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .foregroundStyle(Tema.tinta(esquema))
                .focused($focado)
                .onSubmit { m.enviar() }
                .onChange(of: m.texto) { _, novo in
                    if novo.isEmpty == false && m.inicio && m.selecao >= Modo.allCases.count { m.selecao = m.modo.rawValue }
                }
            if !(m.rodando || Gravador.shared.gravando) {
                Button { Painel.shared.esconder(); JanelaApp.shared.mostrar() } label: {
                    Image(systemName: "macwindow").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tema.tinta(esquema).opacity(0.7))
                        .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.sutil(esquema)))
                }
                .buttonStyle(Apertar())
                .help("Abrir o Pink (a janela com Hoje, Reuniões, Pessoas...)")
            }
            if m.rodando || Gravador.shared.gravando {
                Button { m.cancelar() } label: {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small).scaleEffect(0.7)
                        Text("esc").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help("Cancelar")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 66)
    }

    // MARK: corpo

    @ViewBuilder
    var corpo: some View {
        if m.inicio && m.texto.isEmpty {
            ListaInicio()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let e = m.erro {
                    Text(e).font(.system(size: 12)).foregroundStyle(Tema.rosa).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                switch m.modo {
                case .perguntar: VistaPerguntar()
                case .anotar: VistaRevisao(modo: .anotar, vazio: "Escreve e aperta ↩. Eu separo fato de pendência e você revisa antes de gravar.")
                case .voz: VistaVoz()
                case .reuniao: VistaReuniao()
                case .colar: VistaColar()
                case .ficha: VistaFicha()
                case .drive: VistaDrive()
                case .pendencias: VistaPendencias()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: rodapé

    var rodape: some View {
        HStack(spacing: 10) {
            Text(estado.fala)
                .font(Tema.fala)
                .foregroundStyle(Tema.tinta(esquema).opacity(0.75))
                .lineLimit(1)
            Spacer()
            Group {
                Text("tab modo")
                Text(m.modo == .colar ? "⌘↩ envia" : "↩ envia")
                Text("⌘1 a ⌘\(Modo.allCases.count)")
                Text(m.inicio && m.texto.isEmpty ? "esc fecha" : "esc volta")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
    }
}

// MARK: - Peças

struct Quadradinho: View {
    var letra: String
    var destaque = false
    @Environment(\.colorScheme) var esquema
    var body: some View {
        Text(letra)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(destaque ? Color.white : Tema.tinta(esquema).opacity(0.8))
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(destaque ? Tema.rosa : Tema.sutil(esquema)))
    }
}

struct Linha: View {
    var letra: String
    var titulo: String
    var sub: String = ""
    var atalho: String = ""
    var selecionada = false
    var atencao = false
    var linhas = 1
    @Environment(\.colorScheme) var esquema
    var body: some View {
        HStack(spacing: 11) {
            Quadradinho(letra: letra, destaque: atencao)
            VStack(alignment: .leading, spacing: 1) {
                Text(titulo).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema)).lineLimit(linhas)
                    .fixedSize(horizontal: false, vertical: true)
                if !sub.isEmpty { Text(sub).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            if !atalho.isEmpty { Text(atalho).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selecionada ? Tema.sutil(esquema) : .clear))
        .contentShape(Rectangle())
    }
}

struct Titulo: View {
    var t: String
    var body: some View {
        Text(t.uppercased()).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.top, 4)
    }
}

struct BotaoPink: View {
    var titulo: String
    var primario = false
    var acao: () -> Void
    @Environment(\.colorScheme) var esquema
    var body: some View {
        Button(action: acao) {
            Text(titulo)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primario ? Color.white : Tema.tinta(esquema))
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(primario ? Tema.rosa : Tema.sutil(esquema)))
        }
        .buttonStyle(Apertar())
    }
}

/// Resposta ao clique: afunda 3% e volta (160 ms). Sem movimento se o Mac pede menos movimento.
struct Apertar: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct ListaInicio: View {
    @ObservedObject var m = PainelModelo.shared
    @ObservedObject var estado = Estado.shared
    @ObservedObject var radar = Radar.shared
    @ObservedObject var reunioes = Reunioes.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !reunioes.esperando.isEmpty || !reunioes.processando.isEmpty {
                Titulo(t: "Esperando você")
                ForEach(reunioes.lista.filter { reunioes.processando.contains($0.base) }) { g in
                    Linha(letra: g.ehReuniao ? "R" : "V", titulo: g.nomeVisivel,
                          sub: (g.situacao == .transcrevendo ? "transcrevendo" : "montando") + (g.andamento.map { ", " + $0.texto } ?? ""))
                        .onTapGesture { Painel.shared.esconder(); JanelaApp.shared.mostrar(.reunioes, gravacao: g.base) }
                }
                ForEach(reunioes.esperando) { g in
                    Linha(letra: g.ehReuniao ? "R" : "V", titulo: g.nomeVisivel, sub: g.ehReuniao ? "ata pronta pra revisar" : "itens prontos pra revisar",
                          atalho: "revisar", atencao: true)
                        .onTapGesture { Painel.shared.esconder(); JanelaApp.shared.mostrar(.reunioes, gravacao: g.base) }
                }
                Spacer().frame(height: 6)
            }
            if !radar.aniversarios.isEmpty || radar.futebol != nil {
                Titulo(t: "Radar")
                ForEach(radar.aniversarios) { a in
                    Linha(letra: "A", titulo: "Aniversário de \(a.nome)", sub: a.quando, atencao: a.faltam <= 1)
                        .onTapGesture { m.escolher(.ficha); m.texto = "aniversário de \(a.nome)"; m.enviar() }
                }
                if let f = radar.futebol {
                    Linha(letra: "T", titulo: f.zoeira, sub: [f.ultimo, f.proximo.isEmpty ? "" : "próximo \(f.proximo)"].filter { !$0.isEmpty }.joined(separator: " · "),
                          atencao: f.resultado == "derrota", linhas: 2)
                }
                Spacer().frame(height: 6)
            }
            Titulo(t: "Ações")
            ForEach(Modo.allCases) { modo in
                Linha(letra: modo.letra, titulo: modo.nome, sub: modo.sub, atalho: "⌘\(modo.rawValue + 1)",
                      selecionada: m.selecao == modo.rawValue)
                    .onTapGesture { m.escolher(modo) }
                    .onHover { if $0 { m.selecao = modo.rawValue } }
            }
            if !estado.cobrarHoje.isEmpty {
                Titulo(t: "Pra hoje").padding(.top, 6)
                ForEach(Array(estado.cobrarHoje.prefix(5).enumerated()), id: \.element.id) { i, p in
                    Linha(letra: String(nomesBonitos(p.com).prefix(1)).uppercased().isEmpty ? "!" : String(nomesBonitos(p.com).prefix(1)).uppercased(),
                          titulo: p.titulo, sub: [(p.cobrarAgora ? "cobrar hoje, bola com " : "") + nomesBonitos(p.com), semAspas(p.proximo)].filter { !$0.isEmpty }.joined(separator: "  ·  "),
                          atalho: dataCurta(p.cobrar), selecionada: m.selecao == Modo.allCases.count + i, atencao: true)
                        .onTapGesture { m.escolher(.pendencias); m.texto = p.titulo }
                        .onHover { if $0 { m.selecao = Modo.allCases.count + i } }
                }
            }
        }
    }
}
