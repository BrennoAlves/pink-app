import AppKit
import SwiftUI

// MARK: - Reuniões e gravações

struct ReunioesVista: View {
    @ObservedObject var r = Reunioes.shared
    @ObservedObject var j = JanelaApp.shared
    @State private var busca = ""
    @State private var filtro = "Todas"
    @State private var lixeira = false
    @Environment(\.colorScheme) var esquema

    static let filtros = ["Todas", "Reuniões", "Notas de voz", "Esperando você"]

    var filtradas: [Gravacao] {
        r.lista.filter { g in
            switch filtro {
            case "Reuniões": if !g.ehReuniao { return false }
            case "Notas de voz": if g.ehReuniao { return false }
            case "Esperando você": if g.situacao != .esperando && g.situacao != .erro { return false }
            default: break
            }
            guard !busca.isEmpty else { return true }
            let q = busca.lowercased()
            return g.nomeVisivel.lowercased().contains(q) || g.anotacoes.lowercased().contains(q)
                || (g.temTranscricao && r.transcricao(g).lowercased().contains(q))
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Cabecalho(titulo: "Reuniões").padding(.leading, 4)
                CampoBusca(dica: "Pessoa, unidade ou assunto", texto: $busca)
                FlowLayout(espaco: 6) {
                    ForEach(Self.filtros, id: \.self) { f in
                        Button { filtro = f } label: {
                            Text(f).font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Capsule().fill(filtro == f ? Tema.rosa : Tema.sutil(esquema)))
                                .foregroundStyle(filtro == f ? Color.white : Tema.tinta(esquema).opacity(0.8))
                        }
                        .buttonStyle(Apertar())
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filtradas) { g in linha(g) }
                        if filtradas.isEmpty {
                            Text(busca.isEmpty ? "Nada aqui ainda. Grave uma reunião pela lateral." : "Nada com \"\(busca)\".")
                                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 8)
                        }
                    }
                    .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.25), value: filtradas.map(\.base))
                }
                DisclosureGroup("Lixeira", isExpanded: $lixeira) {
                    let itens = Lixeira.itens()
                    if itens.isEmpty { Text("Vazia.").font(.system(size: 11)).foregroundStyle(.secondary) }
                    ForEach(itens, id: \.self) { b in
                        HStack { Text(b).font(.system(size: 11)).lineLimit(1); Spacer(); BotaoPink(titulo: "Restaurar") { r.restaurar(b) } }
                    }
                    Text("Some de vez em 30 dias.").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .font(.system(size: 12))
            }
            .padding(.horizontal, 14).padding(.top, 44).padding(.bottom, 14)
            .frame(width: 320)

            Rectangle().fill(Tema.linha(esquema)).frame(width: 1)

            Group {
                if let b = j.gravacao, let g = r.gravacao(b) {
                    PosReuniaoVista(g: g).id(g.base)
                } else {
                    VStack(spacing: 12) {
                        Vazio(frase: r.lista.isEmpty ? "Ainda não ouvi nada." : "Escolhe um dossiê aí do lado.",
                              sub: "Tudo que você grava fica aqui, com a ata, o áudio e a transcrição.")
                            .frame(maxHeight: 220)
                        BotaoPink(titulo: "Gravar uma reunião agora", primario: true) { GravadorJanela.shared.comecar(tipo: .reuniao) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { r.recarregar() }
    }

    func linha(_ g: Gravacao) -> some View {
        let sel = j.gravacao == g.base
        let processando = r.processando.contains(g.base)
        return Button { j.gravacao = g.base } label: {
            HStack(alignment: .top, spacing: 10) {
                Quadradinho(letra: g.ehReuniao ? "R" : "V", destaque: g.situacao == .esperando || g.situacao == .erro)
                VStack(alignment: .leading, spacing: 4) {
                    Text(g.nomeVisivel).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema))
                        .lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        Text(Hoje.formatar(g.criada, "dd/MM HH:mm")).monospacedDigit()
                        if g.duracao > 0 { Text(tempoTexto(g.duracao)).monospacedDigit() }
                    }
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    Chip(texto: processando ? (g.situacao == .transcrevendo ? "transcrevendo" : "montando a ata") : g.situacao.nome,
                         cor: processando ? .orange : g.situacao.cor)
                        .contentTransition(.opacity)
                        .animation(.easeOut(duration: 0.2), value: g.situacao)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(sel ? Tema.sutil(esquema) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// A tela de depois da reunião: ata pra revisar, momentos marcados, perguntas, rascunho pros participantes e a transcrição.
struct PosReuniaoVista: View {
    var g: Gravacao
    @ObservedObject var r = Reunioes.shared
    @ObservedObject var tocador = Tocador.shared
    @State private var titulo = ""
    @State private var pergunta = ""
    @State private var resposta = ""
    @State private var ajuste = ""
    @State private var resumo = ""
    @State private var ocupado = ""
    @State private var confirmar = ""
    @State private var mostrarTranscricao = false
    @Environment(\.colorScheme) var esquema

    var processando: Bool { r.processando.contains(g.base) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                cabecalho
                acoes
                if g.temAudio { tocadorVista }
                if g.situacao == .salva, let a = g.ata, let t = try? String(contentsOfFile: a, encoding: .utf8) {
                    ForEach(secoesDaNota(t).filter { ["Resumo", "Decisões", "Minhas anotações"].contains($0.titulo) && !$0.texto.isEmpty }, id: \.titulo) { s in
                        Cartao(titulo: s.titulo) { textoNota(s.texto).font(.system(size: 13.5)).lineSpacing(3).textSelection(.enabled) }
                    }
                }
                if let rev = r.revisao(g) {
                    revisao(rev).transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }
                if g.temTranscricao && g.situacao != .transcrevendo { perguntas }
                if g.temTranscricao { transcricao }
            }
            .padding(.horizontal, 28).padding(.top, 44).padding(.bottom, 26)
            .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.25), value: g.situacao)
        }
        .onAppear { titulo = g.titulo; if g.temAudio { tocador.carregar(g.audio) } }
    }

    // MARK: partes

    var cabecalho: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(g.ehReuniao ? "Dê um nome pra essa reunião" : "Dê um nome pra essa nota", text: $titulo)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .onSubmit { r.renomear(g, titulo) }
            HStack(spacing: 14) {
                Label(Hoje.formatar(g.criada, "EEEE, d 'de' MMMM, HH:mm"), systemImage: "calendar")
                if g.duracao > 0 { Label(tempoTexto(g.duracao), systemImage: "clock").monospacedDigit() }
                if !g.marcas.isEmpty { Label("\(g.marcas.count) momentos marcados", systemImage: "pin") }
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Chip(texto: processando ? "processando" : g.situacao.nome, cor: processando ? .orange : g.situacao.cor)
                    .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: g.situacao)
                if g.ehReuniao && g.situacao != .salva {
                    Picker("Tipo de reunião", selection: Binding(get: { g.modelo }, set: { r.mudarModelo(g, $0) })) {
                        ForEach(ModeloReuniao.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .frame(width: 280).controlSize(.small)
                    .help("Muda o que a ata procura. Vale na próxima vez que montar.")
                }
                Spacer()
                maisAcoes
            }
            if let e = g.erro, g.situacao == .erro {
                Label(e, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.red)
            }
            if let a = g.ata {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: a)) } label: { Label("Abrir a ata no Obsidian", systemImage: "arrow.up.forward.square") }
                    .buttonStyle(LinkPink())
            }
        }
    }

    /// O que é raro e destrutivo fica guardado num menu, com confirmação.
    var maisAcoes: some View {
        Menu {
            if g.temAudio && g.temTranscricao && !processando {
                Button("Transcrever de novo") { r.processar(g.base, retranscrever: true) }
            }
            if (g.situacao == .esperando || g.situacao == .salva) && !processando {
                Button("Refazer a ata") { confirmar = "refazer" }
            }
            Divider()
            Button("Mandar pra lixeira", role: .destructive) { confirmar = "lixo" }
        } label: { Image(systemName: "ellipsis.circle") }
        .menuStyle(.borderlessButton).fixedSize()
        .confirmationDialog(confirmar == "lixo" ? "Mandar essa gravação pra lixeira?" : "Refazer a ata?",
                            isPresented: Binding(get: { !confirmar.isEmpty }, set: { if !$0 { confirmar = "" } })) {
            if confirmar == "lixo" {
                Button("Mandar pra lixeira", role: .destructive) { r.descartar(g); JanelaApp.shared.gravacao = nil }
            } else {
                Button("Refazer") { r.processar(g.base) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(confirmar == "lixo" ? "O áudio e a transcrição ficam na lixeira por 30 dias." : "A ata nova substitui a atual e as suas edições se perdem.")
        }
    }

    @ViewBuilder var acoes: some View {
        if processando {
            processandoVista
        } else {
            switch g.situacao {
            case .gravada:
                HStack(spacing: 8) {
                    BotaoPink(titulo: g.ehReuniao ? "Montar a ata" : "Separar os itens", primario: true) { r.processar(g.base) }
                    if !g.ehReuniao { BotaoPink(titulo: "Tratar como reunião") { var n = g; n.tipo = "reuniao"; n.salvar(); r.recarregar(); r.processar(g.base) } }
                }
            case .erro:
                BotaoPink(titulo: "Tentar de novo", primario: true) { r.processar(g.base) }
            case .pausada:
                HStack(spacing: 10) {
                    BotaoPink(titulo: "Continuar a transcrição", primario: true) { r.processar(g.base) }
                    if let a = g.andamento { Text(a.texto).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary) }
                }
            default:
                EmptyView()
            }
        }
    }

    /// Transcrevendo ou montando: o Pink trabalhando, a barra de verdade e quanto falta.
    var processandoVista: some View {
        HStack(spacing: 14) {
            PinkDesenho(fase: g.situacao == .transcrevendo ? .transcrevendo : .ata).frame(width: 64, height: 58)
            VStack(alignment: .leading, spacing: 6) {
                Text(g.situacao == .transcrevendo ? "Transcrevendo \(g.duracao > 0 ? tempoTexto(g.duracao) + " de áudio" : "o áudio")" : "Montando a ata")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    let a = g.situacao == .transcrevendo ? g.andamento : nil
                    VStack(alignment: .leading, spacing: 4) {
                        if let a {
                            ProgressView(value: a.fracao).tint(Tema.rosa).animation(.linear(duration: 1.8), value: a.fracao)
                            Text(a.texto).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        } else {
                            ProgressView().progressViewStyle(.linear).tint(Tema.rosa)
                            Text(g.situacao == .transcrevendo ? "Preparando o áudio..." : "Lendo a transcrição e o cérebro...")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack(spacing: 10) {
                    Text("Pode fechar o Pink. Se fechar, eu continuo de onde parei quando ele abrir.").font(.system(size: 11)).foregroundStyle(.secondary)
                    if g.situacao == .transcrevendo { Button("Pausar") { r.pausar(g) }.controlSize(.small) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tema.rosa.opacity(0.08)))
    }

    var tocadorVista: some View {
        Cartao(titulo: "Áudio") {
            HStack(spacing: 10) {
                Button { tocador.alternar() } label: {
                    Image(systemName: tocador.tocando ? "pause.fill" : "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(Circle().fill(Tema.rosa))
                }
                .buttonStyle(Apertar())
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: tocador.duracao > 0 ? min(tocador.tempo / tocador.duracao, 1) : 0).tint(Tema.rosa)
                        Text("\(tempoTexto(tocador.tempo)) de \(tempoTexto(tocador.duracao))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            if !g.marcas.isEmpty {
                Text("Momentos que você marcou").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                FlowLayout(espaco: 6) {
                    ForEach(g.marcas) { m in
                        Button { tocador.ir(max(0, m.t - 5)) } label: {
                            Chip(texto: "\(tempoTexto(m.t))\(m.texto.isEmpty ? "" : " " + m.texto)", cor: Tema.rosa)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    func revisao(_ rev: Revisao) -> some View {
        Cartao(titulo: rev.ata != nil ? "Ata e itens, nada gravado ainda" : "Itens, nada gravado ainda") {
            CartaoRevisao(r: rev, modo: g.ehReuniao ? .reuniao : .voz,
                          aoGravar: { Task { _ = await r.gravar(g); Companheiro.shared.alimentar() } },
                          aoDescartar: { r.descartarRevisao(g) })
            if rev.ata != nil {
                CampoPedido(dica: "Pede um ajuste: mais curta, tira a decisão 3...", texto: $ajuste, botao: "Ajustar", ocupado: ocupado == "ajuste", acao: ajustar)
            }
        }
    }

    var perguntas: some View {
        Cartao(titulo: "Pergunta pra essa gravação") {
            CampoPedido(dica: "Quanto ficou o ITBI? Quem ficou de mandar o quê?", texto: $pergunta, botao: "Perguntar", ocupado: ocupado == "pergunta", acao: perguntar)
            if !resposta.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    PinkDesenho(fase: .parado, animado: false).frame(width: 30, height: 27)
                    textoMD(resposta).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
                }
            }
            HStack(spacing: 8) {
                BotaoPink(titulo: "Rascunho de resumo pros participantes") { rascunho() }.disabled(!ocupado.isEmpty)
                if ocupado == "resumo" { ProgressView().controlSize(.small) }
                Spacer()
                if !resumo.isEmpty {
                    BotaoPink(titulo: "Copiar", primario: true) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(resumo, forType: .string) }
                }
            }
            if !resumo.isEmpty {
                TextEditor(text: $resumo).font(.system(size: 13)).frame(minHeight: 90)
                    .scrollContentBackground(.hidden).padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Tema.fundo(esquema)))
                Text("Só um rascunho. Eu nunca mando nada, quem manda é você.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    var transcricao: some View {
        Cartao(titulo: "Transcrição") {
            Button(mostrarTranscricao ? "Esconder a transcrição" : "Mostrar tudo que eu ouvi") { mostrarTranscricao.toggle() }
                .buttonStyle(LinkPink()).font(.system(size: 12.5, weight: .medium))
            if mostrarTranscricao {
                let trechos = g.lerTrechos()
                if trechos.isEmpty {
                    Text(r.transcricao(g)).font(.system(size: 13)).textSelection(.enabled)
                } else {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(trechos) { t in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Button(tempoTexto(t.inicio)) { tocador.ir(t.inicio) }
                                    .buttonStyle(.plain).font(.system(size: 11, design: .monospaced)).foregroundStyle(Tema.rosa)
                                Text(t.texto).font(.system(size: 13)).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: ações

    func perguntar() {
        let q = pergunta
        ocupado = "pergunta"
        Task {
            defer { ocupado = "" }
            resposta = (try? await r.perguntar(g, q)) ?? "Não consegui responder agora."
        }
    }

    func rascunho() {
        ocupado = "resumo"
        Task {
            defer { ocupado = "" }
            resumo = (try? await r.rascunhoResumo(g)) ?? ""
        }
    }

    func ajustar() {
        let p = ajuste
        ocupado = "ajuste"
        Task {
            defer { ocupado = "" }
            try? await r.ajustarAta(g, pedido: p)
            ajuste = ""
        }
    }
}

/// Linhas que quebram sozinhas (chips).
struct FlowLayout: Layout {
    var espaco: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, linha: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x + t.width > w { x = 0; y += linha + espaco; linha = 0 }
            x += t.width + espaco; linha = max(linha, t.height)
        }
        return CGSize(width: w, height: y + linha)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, linha: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x + t.width > b.maxX { x = b.minX; y += linha + espaco; linha = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(t))
            x += t.width + espaco; linha = max(linha, t.height)
        }
    }
}
