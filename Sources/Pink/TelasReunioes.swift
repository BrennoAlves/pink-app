import AppKit
import SwiftUI

// MARK: - Reuniões e gravações

struct ReunioesVista: View {
    @ObservedObject var r = Reunioes.shared
    @ObservedObject var j = JanelaApp.shared
    @State private var busca = ""
    @State private var filtro = "Todas"
    @State private var lixeira = false

    var filtradas: [Gravacao] {
        r.lista.filter { g in
            switch filtro {
            case "Reuniões": if !g.ehReuniao { return false }
            case "Notas de voz": if g.ehReuniao { return false }
            case "Esperando": if g.situacao != .esperando && g.situacao != .erro { return false }
            default: break
            }
            guard !busca.isEmpty else { return true }
            let q = busca.lowercased()
            return g.nomeVisivel.lowercased().contains(q) || g.anotacoes.lowercased().contains(q)
                || (g.temTranscricao && r.transcricao(g).lowercased().contains(q))
        }
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Procurar (pessoa, unidade, assunto)", text: $busca).textFieldStyle(.roundedBorder)
                Picker("", selection: $filtro) {
                    ForEach(["Todas", "Reuniões", "Notas de voz", "Esperando"], id: \.self) { Text($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                List(selection: $j.gravacao) {
                    ForEach(filtradas) { g in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Image(systemName: g.ehReuniao ? "person.3" : "mic").foregroundStyle(.secondary)
                                Text(g.nomeVisivel).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            }
                            HStack(spacing: 6) {
                                Text(Hoje.formatar(g.criada, "dd/MM HH:mm")).font(.system(size: 11)).foregroundStyle(.secondary)
                                if g.duracao > 0 { Text(tempoTexto(g.duracao)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary) }
                                Chip(texto: r.processando.contains(g.base) ? "processando" : g.situacao.nome, cor: g.situacao.cor)
                            }
                        }
                        .padding(.vertical, 2)
                        .tag(g.base)
                    }
                }
                .listStyle(.inset)
                DisclosureGroup("Lixeira (some em 30 dias)", isExpanded: $lixeira) {
                    ForEach(Lixeira.itens(), id: \.self) { b in
                        HStack { Text(b).font(.system(size: 11)).lineLimit(1); Spacer(); Button("Restaurar") { r.restaurar(b) }.controlSize(.small) }
                    }
                }
                .font(.system(size: 12))
            }
            .padding(12)
            .frame(minWidth: 260, idealWidth: 300, maxWidth: 380)

            Group {
                if let b = j.gravacao, let g = r.gravacao(b) {
                    PosReuniaoVista(g: g).id(g.base)
                } else {
                    VStack(spacing: 8) {
                        Text("Escolha uma gravação").font(.system(size: 15, weight: .medium))
                        Text("Ou grave uma agora pelo botão na lateral.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { r.recarregar() }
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
                if let rev = r.revisao(g) { revisao(rev) }
                if g.temTranscricao && g.situacao != .transcrevendo { perguntas }
                if g.temTranscricao { transcricao }
            }
            .padding(22)
        }
        .onAppear { titulo = g.titulo; if g.temAudio { tocador.carregar(g.audio) } }
    }

    // MARK: partes

    var cabecalho: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(g.ehReuniao ? "Título da reunião" : "Título da nota", text: $titulo)
                .textFieldStyle(.plain)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .onSubmit { r.renomear(g, titulo) }
            HStack(spacing: 8) {
                Text(Hoje.formatar(g.criada, "EEEE, dd/MM/yyyy 'às' HH:mm")).font(.system(size: 12)).foregroundStyle(.secondary)
                if g.duracao > 0 { Text("· \(tempoTexto(g.duracao))").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary) }
                Chip(texto: processando ? "processando" : g.situacao.nome, cor: g.situacao.cor)
                if g.ehReuniao {
                    Picker("", selection: Binding(get: { g.modelo }, set: { r.mudarModelo(g, $0) })) {
                        ForEach(ModeloReuniao.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .labelsHidden().frame(width: 210).controlSize(.small)
                }
            }
            if let e = g.erro, g.situacao == .erro {
                Text(e).font(.system(size: 12)).foregroundStyle(.red)
            }
            if let a = g.ata {
                Button("Abrir a ata no Obsidian") { NSWorkspace.shared.open(URL(fileURLWithPath: a)) }.buttonStyle(.link)
            }
        }
    }

    var acoes: some View {
        HStack(spacing: 8) {
            if processando {
                ProgressView().controlSize(.small)
                Text(g.situacao == .transcrevendo ? "Transcrevendo..." : "Montando...").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                switch g.situacao {
                case .gravada:
                    BotaoPink(titulo: g.ehReuniao ? "Montar a ata" : "Separar os itens", primario: true) { r.processar(g.base) }
                    if !g.ehReuniao { BotaoPink(titulo: "É uma reunião") { var n = g; n.tipo = "reuniao"; n.salvar(); r.recarregar(); r.processar(g.base) } }
                case .erro:
                    BotaoPink(titulo: "Tentar de novo", primario: true) { r.processar(g.base) }
                case .esperando, .salva:
                    BotaoPink(titulo: confirmar == "refazer" ? "Refazer apaga as suas edições. Confirmar?" : "Refazer a ata") {
                        if confirmar == "refazer" { confirmar = ""; r.processar(g.base) } else { confirmar = "refazer" }
                    }
                default: EmptyView()
                }
                if g.temAudio && g.temTranscricao {
                    BotaoPink(titulo: "Transcrever de novo") { r.processar(g.base, retranscrever: true) }
                }
            }
            Spacer()
            BotaoPink(titulo: confirmar == "lixo" ? "Clique de novo pra mandar pra lixeira" : "Lixeira") {
                if confirmar == "lixo" { confirmar = ""; r.descartar(g); JanelaApp.shared.gravacao = nil } else { confirmar = "lixo" }
            }
        }
    }

    var tocadorVista: some View {
        Cartao(titulo: "Áudio", icone: "play.circle") {
            HStack(spacing: 10) {
                Button { tocador.alternar() } label: { Image(systemName: tocador.tocando ? "pause.fill" : "play.fill") }
                    .buttonStyle(.bordered)
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text("\(tempoTexto(tocador.tempo)) / \(tempoTexto(tocador.duracao))").font(.system(size: 12)).monospacedDigit()
                }
                Spacer()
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
        Cartao(titulo: rev.ata != nil ? "Ata e itens · nada gravado ainda" : "Itens · nada gravado ainda", icone: "checklist") {
            CartaoRevisao(r: rev, modo: g.ehReuniao ? .reuniao : .voz,
                          aoGravar: { Task { _ = await r.gravar(g); Companheiro.shared.alimentar() } },
                          aoDescartar: { r.descartarRevisao(g) })
            if rev.ata != nil {
                HStack(spacing: 6) {
                    TextField("Ajustar a ata pedindo (ex. mais curta, tira a decisão 3)", text: $ajuste)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(ajustar)
                    Button("Ajustar", action: ajustar).disabled(ajuste.isEmpty || !ocupado.isEmpty)
                }
                .font(.system(size: 12))
            }
        }
    }

    var perguntas: some View {
        Cartao(titulo: "Pergunta pra essa gravação", icone: "questionmark.bubble") {
            HStack(spacing: 6) {
                TextField("Quanto ficou o ITBI? Quem ficou de mandar o quê?", text: $pergunta)
                    .textFieldStyle(.roundedBorder).onSubmit(perguntar)
                Button("Perguntar", action: perguntar).disabled(pergunta.isEmpty || !ocupado.isEmpty)
            }
            if ocupado == "pergunta" { ProgressView().controlSize(.small) }
            if !resposta.isEmpty { textoMD(resposta).font(.system(size: 13)).textSelection(.enabled) }
            Divider()
            HStack {
                Button("Rascunho de resumo pros participantes") { rascunho() }.disabled(!ocupado.isEmpty)
                if ocupado == "resumo" { ProgressView().controlSize(.small) }
                Spacer()
                if !resumo.isEmpty {
                    Button("Copiar") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(resumo, forType: .string) }
                }
            }
            if !resumo.isEmpty {
                TextEditor(text: $resumo).font(.system(size: 13)).frame(minHeight: 90)
                    .scrollContentBackground(.hidden).padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Tema.fundo(esquema)))
                Text("Só um rascunho. Quem manda é você.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    var transcricao: some View {
        Cartao(titulo: "Transcrição", icone: "text.alignleft") {
            DisclosureGroup(mostrarTranscricao ? "Esconder" : "Mostrar a transcrição", isExpanded: $mostrarTranscricao) {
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
