import AppKit
import SwiftUI

// Peças de tela usadas em mais de um lugar (botões, linhas, revisão de itens).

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

struct CartaoRevisao: View {
    @ObservedObject var r: Revisao
    var modo: Modo
    /// Quem gravou e quem descarta, quando não é a barra (ex. o pós-reunião).
    var aoGravar: () -> Void
    var aoDescartar: () -> Void
    var body: some View {
        if r.vazia {
            Text("Não achei nada pra guardar.").font(.system(size: 13)).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if r.ata != nil { CamposAta(r: r) }
                if !r.itens.isEmpty { Titulo(t: "Revisão · nada gravado ainda") }
                ForEach($r.itens) { $item in CartaoItem(item: $item, r: r) }
                HStack(spacing: 8) {
                    BotaoPink(titulo: "Gravar selecionados (\(r.paraGravar))", primario: true) { aoGravar() }
                        .disabled(r.paraGravar == 0 || r.gravando)
                        .opacity(r.paraGravar == 0 ? 0.5 : 1)
                    BotaoPink(titulo: "Descartar") { aoDescartar() }
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
    }
}

struct CamposAta: View {
    @ObservedObject var r: Revisao
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Titulo(t: r.ata?.gravada == nil ? "Ata · nada gravado ainda" : "Ata gravada")
            Campo(rotulo: "título", texto: campo(\.titulo))
            Campo(rotulo: "pessoas", texto: campo(\.participantes))
            Campo(rotulo: "resumo", texto: campo(\.resumo), linhas: true)
            Campo(rotulo: "decisões", texto: campo(\.decisoes), linhas: true)
            if let u = r.ata?.gravada {
                Button("Abrir a ata") { NSWorkspace.shared.open(u) }.buttonStyle(LinkPink()).font(.system(size: 12, weight: .medium))
            }
        }
    }
    func campo(_ k: WritableKeyPath<AtaRascunho, String>) -> Binding<String> {
        Binding(get: { r.ata?[keyPath: k] ?? "" }, set: { r.ata?[keyPath: k] = $0 })
    }
}

struct CartaoItem: View {
    @Binding var item: ItemRev
    var r: Revisao
    @Environment(\.colorScheme) var esquema

    /// GRAVA um item só, pelos botões "é pessoa nova, criar" e "gravar como nova".
    func gravarUm(criar: String? = nil, nova: Bool = false) {
        let id = item.id
        Task {
            if await r.gravarItem(id, criar: criar, nova: nova, em: .real) == true {
                Estado.shared.entrar(.sucesso, resultado: "Gravado.")
                NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
            }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button { item.selecionado.toggle() } label: {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(item.selecionado || item.gravado ? Color.white : Color.clear)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(item.gravado ? Color.green : (item.selecionado ? Tema.rosa : Tema.sutil(esquema))))
            }
            .buttonStyle(Apertar())
            .disabled(item.gravado)
            .help(item.gravado ? "Já gravado" : (item.selecionado ? "Vai ser gravado" : "Fica de fora"))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(item.tipo == .fato ? "fato" : "pendência")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(item.tipo == .pendencia ? .white : Tema.tinta(esquema).opacity(0.7))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(item.tipo == .pendencia ? Tema.rosa : Tema.sutil(esquema)))
                    Button(item.tipo == .fato ? "virar pendência" : "virar fato") { item.trocarTipo() }
                        .buttonStyle(LinkPink()).font(.system(size: 11, weight: .medium))
                        .disabled(item.gravado)
                    Spacer()
                    situacao
                }
                if item.tipo == .fato {
                    Campo(rotulo: "nota", texto: $item.nota)
                    Campo(rotulo: "fato", texto: $item.texto, linhas: true)
                } else {
                    Campo(rotulo: "título", texto: $item.titulo)
                    HStack(spacing: 8) {
                        Campo(rotulo: "com", texto: $item.com)
                        Campo(rotulo: "cobrar", texto: $item.cobrar).frame(width: 170)
                    }
                    Campo(rotulo: "próximo", texto: $item.proximo, linhas: true)
                }
                acoesSituacao
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tema.sutil(esquema).opacity(0.7)))
        .opacity(item.selecionado || item.gravado ? 1 : 0.55)
    }

    @ViewBuilder var situacao: some View {
        switch item.situacao {
        case .rascunho: EmptyView()
        case .gravando: ProgressView().controlSize(.mini)
        case .feito(.gravado): Label("gravado", systemImage: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.green)
        case .feito(.erro): Text("erro").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tema.rosa)
        case .feito(.notaNaoExiste): Text("nota não existe").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tema.rosa)
        case .feito(.parecida): Text("já existe parecida").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tema.rosa)
        }
    }

    @ViewBuilder var acoesSituacao: some View {
        switch item.situacao {
        case .feito(.erro(let e)):
            Text(e).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
        case .feito(.notaNaoExiste(let candidatos)):
            VStack(alignment: .leading, spacing: 6) {
                Text(candidatos).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(6)
                HStack {
                    BotaoPink(titulo: "É pessoa nova, criar") { gravarUm(criar: "pessoa") }
                    Text("ou corrija o nome da nota e grave de novo").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        case .feito(.parecida(let t)):
            VStack(alignment: .leading, spacing: 6) {
                Text(t).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(6)
                BotaoPink(titulo: "Gravar como nova") { gravarUm(nova: true) }
            }
        default: EmptyView()
        }
    }
}

struct Campo: View {
    var rotulo: String
    @Binding var texto: String
    var linhas = false
    @Environment(\.colorScheme) var esquema
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(rotulo).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
            TextField("", text: $texto, axis: linhas ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(linhas ? 1...4 : 1...1)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Tema.fundo(esquema)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Tema.linha(esquema)))
        }
    }
}


struct Cronometro: View {
    var inicio: Date?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            Text(tempoTexto(ctx.date.timeIntervalSince(inicio ?? ctx.date)))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
        }
    }
}

struct Medidor: View {
    var nivel: Float
    var cor: Color = Tema.rosa
    var body: some View {
        GeometryReader { g in
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<14, id: \.self) { i in
                    let limiar = Float(i) / 14
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(nivel > limiar ? cor : cor.opacity(0.3))
                        .frame(height: g.size.height * (0.35 + 0.65 * CGFloat(sin(Double(i) / 13 * .pi))))
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.08), value: nivel)
        }
    }
}

/// Pisca devagar. Calculado pelo relógio (e não por animação implícita) pra não sair do lugar
/// quando a janela muda de tamanho no mesmo instante em que ele aparece.
struct Pulsar: ViewModifier {
    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15)) { ctx in
            let k = (sin(ctx.date.timeIntervalSinceReferenceDate * .pi / 0.7) + 1) / 2
            content.opacity(1 - 0.75 * k).scaleEffect(1.1 - 0.3 * k)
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

struct AlturaChave: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
