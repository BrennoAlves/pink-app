import AppKit
import SwiftUI

// MARK: 1 Perguntar

struct VistaPerguntar: View {
    @ObservedObject var m = PainelModelo.shared
    @Environment(\.colorScheme) var esquema
    var body: some View {
        if m.resposta.texto.isEmpty && !m.rodando {
            Text("Pergunta qualquer coisa. Eu procuro no cérebro e respondo curto, com as notas.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(textoBonito(m.resposta.texto.isEmpty ? "..." : m.resposta.texto))
                    .font(.system(size: 14))
                    .foregroundStyle(Tema.tinta(esquema))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !m.resposta.notas.isEmpty { BotoesNotas(notas: m.resposta.notas) }
            }
            .padding(.horizontal, 6)
        }
    }
}

/// [[Nome|apelido]] vira só o nome, em rosa. Recebe texto já lido pela Resposta.
func textoBonito(_ s: String) -> AttributedString {
    var saida = AttributedString()
    var resto = Substring(s)
    while let a = resto.range(of: "[["), let b = resto[a.upperBound...].range(of: "]]") {
        saida += markdownLeve(String(resto[..<a.lowerBound]))
        let dentro = String(resto[a.upperBound..<b.lowerBound])
        let partes = dentro.components(separatedBy: "|")
        var link = AttributedString(partes.count > 1 ? partes[1] : partes[0])
        link.foregroundColor = Tema.rosa
        saida += link
        resto = resto[b.upperBound...]
    }
    saida += markdownLeve(String(resto))
    return saida
}

private func markdownLeve(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

struct BotoesNotas: View {
    var notas: [String]
    var body: some View {
        FluxoHorizontal(espaco: 6) {
            ForEach(notas, id: \.self) { n in
                Button { PainelModelo.shared.abrirNota(n) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.text").font(.system(size: 10))
                        Text(n).font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(Tema.rosa)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Tema.rosa.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("Abrir no Obsidian")
            }
        }
    }
}

/// Layout que quebra linha.
struct FluxoHorizontal: Layout {
    var espaco: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, linha: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x + t.width > w, x > 0 { x = 0; y += linha + espaco; linha = 0 }
            x += t.width + espaco; linha = max(linha, t.height)
        }
        return CGSize(width: w, height: y + linha)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, linha: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x + t.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += linha + espaco; linha = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += t.width + espaco; linha = max(linha, t.height)
        }
    }
}

// MARK: Revisão (2, 3, 4, 5)

/// A revisão de um modo. Cada modo de captura mostra só a sua.
struct VistaRevisao: View {
    var modo: Modo
    var vazio: String
    @ObservedObject var m = PainelModelo.shared
    @ObservedObject var biblioteca = Reunioes.shared
    var body: some View {
        if let r = m.revisao(modo) {
            CartaoRevisao(r: r, modo: modo)
        } else if (modo == .voz || modo == .reuniao) && biblioteca.processandoAlgum(tipo: modo == .voz ? "voz" : "reuniao") {
            Text(modo == .voz ? "Transcrevendo e separando os itens..." : "Transcrevendo e montando a ata. Pode fechar, eu aviso.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        } else if m.rodando && m.modo == modo {
            Text("Separando fato de pendência...").font(.system(size: 13)).foregroundStyle(.secondary)
        } else if !vazio.isEmpty {
            Text(vazio).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }
}

struct CartaoRevisao: View {
    @ObservedObject var r: Revisao
    var modo: Modo
    /// Quem gravou e quem descarta, quando não é a barra (ex. o pós-reunião).
    var aoGravar: (() -> Void)? = nil
    var aoDescartar: (() -> Void)? = nil
    @ObservedObject var m = PainelModelo.shared
    var body: some View {
        if r.vazia {
            Text("Não achei nada pra guardar.").font(.system(size: 13)).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if r.ata != nil { CamposAta(r: r) }
                if !r.itens.isEmpty { Titulo(t: "Revisão · nada gravado ainda") }
                ForEach($r.itens) { $item in CartaoItem(item: $item, r: r) }
                HStack(spacing: 8) {
                    BotaoPink(titulo: "Gravar selecionados (\(r.paraGravar))", primario: true) { if let g = aoGravar { g() } else { m.gravarSelecionados(r) } }
                        .disabled(r.paraGravar == 0 || r.gravando)
                        .opacity(r.paraGravar == 0 ? 0.5 : 1)
                    BotaoPink(titulo: "Descartar") { if let d = aoDescartar { d() } else { m.descartar(modo) } }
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
    @ObservedObject var m = PainelModelo.shared
    @Environment(\.colorScheme) var esquema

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
                    BotaoPink(titulo: "É pessoa nova, criar") { m.gravarUm(r, item.id, criar: "pessoa") }
                    Text("ou corrija o nome da nota e grave de novo").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        case .feito(.parecida(let t)):
            VStack(alignment: .leading, spacing: 6) {
                Text(t).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(6)
                BotaoPink(titulo: "Gravar como nova") { m.gravarUm(r, item.id, nova: true) }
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

// MARK: 3 Voz

struct AvisoMicrofone: View {
    @ObservedObject var perm = Permissoes.shared
    var body: some View {
        if perm.microfone != .liberado {
            HStack(spacing: 10) {
                Image(systemName: "mic.slash").foregroundStyle(Tema.rosa)
                Text(perm.microfone == .negado ? "O microfone está bloqueado pro Pink." : "O Pink ainda não pediu o microfone.")
                    .font(.system(size: 12.5))
                Spacer()
                BotaoPink(titulo: perm.microfone == .negado ? "Abrir Ajustes" : "Liberar microfone", primario: true) { perm.pedirMicrofone() }
                if perm.microfone == .negado { BotaoPink(titulo: "Já liberei, reabrir") { perm.reabrir() } }
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Tema.rosa.opacity(0.1)))
            .onAppear { perm.atualizar() }
        }
    }
}

struct VistaVoz: View {
    @ObservedObject var m = PainelModelo.shared
    @ObservedObject var g = Gravador.shared
    @ObservedObject var estado = Estado.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AvisoMicrofone()
            HStack(spacing: 12) {
                BotaoGravar(gravando: g.gravando) { m.alternarVoz() }
                if g.gravando {
                    Cronometro(inicio: g.inicio)
                    Medidor(nivel: g.nivel).frame(width: 140, height: 18)
                    Text("Fala. Aperta de novo pra parar.").font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    Text("Grava, transcreve e manda pro Anotar. Segurar \(Prefs.shared.atalhoVoz.texto) também grava.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            if estado.fase == .transcrevendo && m.modo == .voz { Text("Transcrevendo...").font(.system(size: 12)).foregroundStyle(.secondary) }
            if m.revisao(.voz) != nil || (m.rodando && !(m.transcricoes[.voz] ?? "").isEmpty) { VistaRevisao(modo: .voz, vazio: "") }
            if let t = m.transcricoes[.voz], !t.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Titulo(t: "Transcrição")
                    Text(t).font(.system(size: 12.5)).foregroundStyle(.secondary).textSelection(.enabled)
                        .padding(.horizontal, 8)
                }
            }
        }
    }
}

struct BotaoGravar: View {
    var gravando: Bool
    var acao: () -> Void
    var body: some View {
        Button(action: acao) {
            HStack(spacing: 7) {
                Circle().fill(gravando ? Color.white : Color.red).frame(width: 10, height: 10)
                Text(gravando ? "Parar" : "Gravar").font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(gravando ? .white : .primary)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Capsule().fill(gravando ? Color.red : Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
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

// MARK: 4 Reunião

struct VistaReuniao: View {
    @ObservedObject var m = PainelModelo.shared
    @ObservedObject var g = Gravador.shared
    @Environment(\.colorScheme) var esquema
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AvisoMicrofone()
            HStack(spacing: 12) {
                BotaoGravar(gravando: g.gravando) { m.alternarReuniao() }
                    .disabled(m.rodando && !g.gravando)
                if g.gravando {
                    Circle().fill(.red).frame(width: 8, height: 8).modifier(Pulsar())
                    Cronometro(inicio: g.inicio)
                    Medidor(nivel: g.nivel).frame(width: 160, height: 18)
                } else if m.revisao(.reuniao) == nil {
                    Text("Grava em pedaços de 5 min. No fim eu transcrevo e monto a ata.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            if m.revisao(.reuniao) == nil {
                VStack(alignment: .leading, spacing: 4) {
                    Titulo(t: "Minhas anotações")
                    TextEditor(text: $m.anotacoesReuniao)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 110, maxHeight: 220)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.sutil(esquema)))
                }
            }
            if m.rodando && m.modo == .reuniao && !g.gravando && m.revisao(.reuniao) == nil {
                Text(Estado.shared.status).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            VistaRevisao(modo: .reuniao, vazio: "")
        }
    }
}

struct Pulsar: ViewModifier {
    @State private var on = false
    func body(content: Content) -> some View {
        content.opacity(on ? 0.25 : 1).scaleEffect(on ? 0.8 : 1.1)
            .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

// MARK: 5 Colar

struct VistaColar: View {
    @ObservedObject var m = PainelModelo.shared
    @Environment(\.colorScheme) var esquema
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if m.revisao(.colar) == nil {
                TextEditor(text: $m.colado)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(minHeight: 150, maxHeight: 300)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.sutil(esquema)))
                    .overlay(alignment: .topLeading) {
                        if m.colado.isEmpty {
                            Text("Cola aqui o trecho do WhatsApp ou e-mail. \"eu\" é você. ⌘↩ envia.")
                                .font(.system(size: 12.5)).foregroundStyle(.secondary).padding(11).allowsHitTesting(false)
                        }
                    }
                HStack {
                    BotaoPink(titulo: m.rodando ? "Lendo..." : "Separar itens ⌘↩", primario: true) { m.enviar() }.disabled(m.rodando)
                    Spacer()
                }
            }
            VistaRevisao(modo: .colar, vazio: "")
        }
    }
}

// MARK: 6 Ficha

struct VistaFicha: View {
    @ObservedObject var m = PainelModelo.shared
    @Environment(\.colorScheme) var esquema
    var body: some View {
        if let f = m.ficha {
            VStack(alignment: .leading, spacing: 10) {
                if !f.nome.isEmpty {
                    HStack(spacing: 10) {
                        Text(f.nome).font(.system(size: 16, weight: .semibold))
                        Button { m.abrirNota(f.nome) } label: {
                            Label("abrir nota", systemImage: "doc.text").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Tema.rosa)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                }
                Bloco(titulo: "Quem é", linhas: [f.quem])
                Bloco(titulo: "O que está aberto", linhas: f.aberto)
                Bloco(titulo: "O que mudou na semana", linhas: f.mudou)
                Bloco(titulo: "Pauta", linhas: f.pauta, numerada: true)
                if !f.notas.isEmpty { BotoesNotas(notas: f.notas) }
            }
        } else {
            Text(m.rodando ? "Montando a ficha..." : "Ex. \"reunião com o Gustavo\". Eu trago quem é, o que está aberto, o que mudou e uma pauta.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }
}

struct Bloco: View {
    var titulo: String
    var linhas: [String]
    var numerada = false
    @Environment(\.colorScheme) var esquema
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titulo).font(.system(size: 11, weight: .semibold)).foregroundStyle(Tema.rosa)
            if linhas.filter({ !$0.isEmpty }).isEmpty {
                Text("nada no cérebro").font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            ForEach(Array(linhas.filter { !$0.isEmpty }.enumerated()), id: \.offset) { i, l in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(numerada ? "\(i + 1)." : "•").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    Text(textoBonito(l)).font(.system(size: 13)).textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tema.sutil(esquema).opacity(0.7)))
    }
}

// MARK: 7 Drive

struct VistaDrive: View {
    @ObservedObject var m = PainelModelo.shared
    var body: some View {
        if m.drive.isEmpty {
            Text(m.rodando ? "Procurando no Drive..." : (m.buscouDrive ? "Nada no catálogo do Drive com isso." : "Digita o nome do arquivo e aperta ↩."))
                .font(.system(size: 13)).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Titulo(t: "\(m.drive.count) arquivos")
                ForEach(m.drive) { d in
                    VStack(alignment: .leading, spacing: 2) {
                        Linha(letra: letra(d), titulo: d.nome, sub: VistaDrive.detalhe(d.detalhe), atalho: d.link.isEmpty ? "" : "abrir")
                        if !d.resumo.isEmpty {
                            Text(d.resumo).font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.leading, 45).padding(.trailing, 8).lineLimit(2)
                        }
                    }
                    .onTapGesture { if let u = URL(string: d.link) { NSWorkspace.shared.open(u) } }
                }
            }
        }
    }
    /// "[pdf, 2026-06-08] 07. ADITIVOS/(Torre A) 404" vira "pdf  ·  08/06/26  ·  07. ADITIVOS/(Torre A) 404".
    static func detalhe(_ s: String) -> String {
        guard s.hasPrefix("["), let fim = s.firstIndex(of: "]") else { return s }
        let dentro = s[s.index(after: s.startIndex)..<fim].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let pasta = s[s.index(after: fim)...].trimmingCharacters(in: .whitespaces)
        var p: [String] = []
        if let t = dentro.first { p.append(t) }
        if dentro.count > 1 { p.append(dataCurta(dentro[1])) }
        if !pasta.isEmpty { p.append(pasta) }
        return p.joined(separator: "  ·  ")
    }

    func letra(_ d: DriveItem) -> String {
        let l = d.detalhe.lowercased()
        if l.contains("pdf") { return "P" }
        if l.contains("planilha") || l.contains("xls") { return "X" }
        if l.contains("documento") || l.contains("doc") { return "D" }
        return "A"
    }
}

// MARK: 8 Pendências

struct VistaPendencias: View {
    @ObservedObject var m = PainelModelo.shared
    @Environment(\.colorScheme) var esquema
    var body: some View {
        let lista = m.pendenciasFiltradas
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Titulo(t: m.carregandoPendencias && lista.isEmpty ? "Carregando..." : "\(lista.count) com você")
                Spacer()
                filtro("hoje", ativo: m.texto.trimmingCharacters(in: .whitespaces).lowercased() == "hoje") { m.texto = "hoje"; m.carregarPendencias() }
                filtro("todas", ativo: m.texto.trimmingCharacters(in: .whitespaces).isEmpty) { m.texto = ""; m.carregarPendencias() }
            }
            ForEach(lista) { p in LinhaPendencia(p: p) }
            if lista.isEmpty && !m.carregandoPendencias {
                Text("Nada aqui. Ou tá tudo em dia, ou alguém tá escondendo o jogo.").font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 8)
            }
            if m.texto.trimmingCharacters(in: .whitespaces).isEmpty {
                ComOutrasPessoas().padding(.top, 8)
            }
        }
    }

    func filtro(_ t: String, ativo: Bool, _ acao: @escaping () -> Void) -> some View {
        Button(action: acao) {
            Text(t).font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(Capsule().fill(ativo ? Tema.rosa : Tema.sutil(esquema)))
                .foregroundStyle(ativo ? Color.white : Tema.tinta(esquema).opacity(0.8))
        }
        .buttonStyle(Apertar())
    }
}

struct LinhaPendencia: View {
    var p: Pendencia
    @ObservedObject var m = PainelModelo.shared
    @State private var hover = false
    @Environment(\.colorScheme) var esquema
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 11) {
                Inicial(nome: nomesBonitos(p.com).isEmpty ? p.titulo : nomesBonitos(p.com), destaque: p.atrasada)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.titulo).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema)).lineLimit(2)
                    HStack(spacing: 6) {
                        if p.cobrarAgora {
                            Chip(texto: "cobrar hoje", cor: Tema.rosa)
                            if !p.com.isEmpty { Text("bola com " + nomesBonitos(p.com)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
                        } else {
                            if !p.com.isEmpty { Text(nomesBonitos(p.com)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
                            if !p.cobrar.isEmpty { Chip(texto: (p.atrasada ? "pra " : "até ") + dataCurta(p.cobrar), cor: p.atrasada ? Tema.rosa : .secondary) }
                        }
                        if m.cobradas.contains(p.id) { Chip(texto: "cobrado agora", cor: .green) }
                    }
                    if !p.proximo.isEmpty {
                        Text(semAspas(p.proximo)).font(.system(size: 12)).foregroundStyle(Tema.tinta(esquema).opacity(0.7)).lineLimit(aberta ? 6 : 2)
                    }
                }
                Spacer(minLength: 6)
            }
            .overlay(alignment: .topTrailing) {
                if aberta {
                    HStack(spacing: 5) {
                        BotaoPink(titulo: m.cobradas.contains(p.id) ? "Cobrado" : "Cobrei", primario: !m.cobradas.contains(p.id)) { m.cobrei(p) }
                            .disabled(m.cobradas.contains(p.id))
                        BotaoPink(titulo: "Rascunho") { m.rascunho(p) }.help("Escreve a cobrança pra você copiar")
                        BotaoPink(titulo: m.confirmando == p.id ? "Resolvida mesmo?" : "Resolvida", primario: m.confirmando == p.id) { m.resolvida(p) }
                        Button { m.abrirNota(p.id) } label: {
                            Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .bold)).foregroundStyle(Tema.tinta(esquema).opacity(0.75))
                                .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.sutil(esquema)))
                        }
                        .buttonStyle(Apertar()).help("Abrir a nota")
                    }
                    .padding(.leading, 28)
                    .background(LinearGradient(stops: [.init(color: fundoHover.opacity(0), location: 0), .init(color: fundoHover, location: 0.12)],
                                               startPoint: .leading, endPoint: .trailing))
                    .transition(.opacity)
                }
            }
            if let r = m.rascunhos[p.id] {
                HStack(alignment: .top) {
                    Text(r.isEmpty ? "Escrevendo..." : r).font(.system(size: 12.5)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    BotaoPink(titulo: "Copiar", primario: !r.isEmpty) { m.copiar(r) }.disabled(r.isEmpty)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Tema.rosa.opacity(0.08)))
                .padding(.leading, 37)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(aberta ? fundoHover : .clear))
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }

    /// Botões aparecem com o mouse em cima, ou enquanto tem confirmação ou rascunho aberto.
    var aberta: Bool { hover || m.confirmando == p.id || m.rascunhos[p.id] != nil || LinhaPendencia.abertaDeTeste == p.id }
    /// Só pros testes de foto: força uma linha aberta sem precisar do mouse.
    static var abertaDeTeste: String?
    /// Cor cheia (sem transparência) pra faixa de botões cobrir o título por baixo.
    var fundoHover: Color { esquema == .dark ? Color(red: 0.172, green: 0.168, blue: 0.179) : Color(red: 0.935, green: 0.931, blue: 0.928) }
}


/// "Com outras pessoas": o que está com alguém e ainda não venceu. Recolhida por padrão,
/// agrupada por quem está com a bola, sem número em lugar nenhum. Só leitura.
struct ComOutrasPessoas: View {
    @ObservedObject var estado = Estado.shared
    @ObservedObject var m = PainelModelo.shared
    @State private var aberta = ComOutrasPessoas.abertaDeTeste
    @Environment(\.colorScheme) var esquema
    /// Só pros testes de foto: começa aberta.
    static var abertaDeTeste = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { aberta.toggle() }
                if aberta && estado.comOutras == nil { estado.carregarComOutras() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(aberta ? 90 : 0))
                    Text("COM OUTRAS PESSOAS").font(.system(size: 10.5, weight: .semibold))
                    Text("a bola não tá com você").font(.system(size: 11)).foregroundStyle(.tertiary)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("O que está esperando alguém. Volta pra sua lista quando a data de cobrar chegar.")

            if aberta {
                if let grupos = estado.comOutras {
                    if grupos.isEmpty {
                        Text("Ninguém te devendo nada. Por enquanto.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.horizontal, 8)
                    }
                    ForEach(grupos) { g in grupo(g) }
                } else {
                    Text("Vendo quem tá te enrolando...").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.horizontal, 8)
                }
            }
        }
    }

    func grupo(_ g: GrupoEsperando) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) {
                Inicial(nome: g.pessoa, destaque: false)
                Text(g.pessoa == "sem nome" ? "Sem nome" : g.pessoa).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tema.tinta(esquema))
            }
            .padding(.horizontal, 8).padding(.top, 6)
            ForEach(g.itens) { p in item(p) }
        }
    }

    func item(_ p: Pendencia) -> some View {
        Button { m.abrirNota(p.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.titulo).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema).opacity(0.9)).lineLimit(1)
                    if !p.proximo.isEmpty {
                        Text(semAspas(p.proximo)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Chip(texto: p.cobrar.isEmpty ? "sem data" : (p.atrasada ? "cobrar hoje" : "cobrar " + dataCurta(p.cobrar)),
                     cor: p.atrasada ? Tema.rosa : .secondary)
            }
            .padding(.leading, 45).padding(.trailing, 8).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Abrir a nota")
    }
}
