import AppKit
import SwiftUI

// MARK: - Caixa de revisão

/// Tudo que espera o Brenno num lugar só: revisões, pendências sugeridas pelas varreduras e pessoas em quarentena.
struct CaixaVista: View {
    @ObservedObject var reunioes = Reunioes.shared
    @State private var revisoes: [RevisaoSalva] = []
    @State private var sugestoes: [Sugestao] = []
    @State private var quarentena: [String] = []
    @State private var confirmar = ""
    @State private var aviso = ""
    @State private var sobre: String?
    @Environment(\.colorScheme) var esquema

    var arquivosSugestao: [URL] {
        let d = URL(fileURLWithPath: Prefs.shared.cofre).appendingPathComponent("_sistema/dados")
        return ["whatsapp_pendencias_sugeridas.md", "fontes_pendencias_sugeridas.md", "drive_pendencias_sugeridas.md"].map { d.appendingPathComponent($0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Cabecalho(titulo: "Caixa de revisão", sub: "Nada daqui entrou no cérebro ainda. Você aprova, eu guardo.")
                if !aviso.isEmpty {
                    Text(aviso).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tema.rosa)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Tema.rosa.opacity(0.12)))
                }
                if reunioes.esperando.isEmpty && revisoes.isEmpty && sugestoes.isEmpty && quarentena.isEmpty {
                    Vazio(frase: "Mesa limpa. Nem um papelzinho.", sub: "Quando eu separar alguma coisa pra você aprovar, aparece aqui.").frame(height: 300)
                }

                if !(reunioes.esperando.isEmpty && revisoes.isEmpty) {
                    VStack(alignment: .leading, spacing: 4) {
                        Rotulo(t: "Pra revisar", n: reunioes.esperando.count + revisoes.count).padding(.leading, 8)
                        ForEach(reunioes.esperando) { g in
                            Button { JanelaApp.shared.mostrar(.reunioes, gravacao: g.base) } label: {
                                Linha(letra: g.ehReuniao ? "R" : "V", titulo: g.nomeVisivel,
                                      sub: (g.ehReuniao ? "ata de reunião" : "nota de voz") + ", " + Hoje.formatar(g.criada, "dd/MM HH:mm"), atalho: "revisar", atencao: true)
                            }.buttonStyle(.plain)
                        }
                        ForEach(revisoes) { s in
                            Button { Painel.shared.mostrar(Modo(rawValue: s.modo) ?? .anotar) } label: {
                                Linha(letra: "A", titulo: s.titulo, sub: Hoje.formatar(s.criada, "dd/MM HH:mm"), atalho: "revisar", atencao: true)
                            }.buttonStyle(.plain)
                        }
                    }
                }

                if !sugestoes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Rotulo(t: "Pendências que eu farejei por aí", n: sugestoes.count).padding(.leading, 8)
                        ForEach(sugestoes) { s in linhaSugestao(s) }
                    }
                }

                if !quarentena.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Rotulo(t: "Gente nova, de quarentena", n: quarentena.count).padding(.leading, 8)
                        Text("Apareceram nas varreduras. Promover põe no cérebro; descartar tira e bloqueia o nome.")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.leading, 8).padding(.bottom, 2)
                        ForEach(quarentena, id: \.self) { n in linhaQuarentena(n) }
                    }
                }
            }
            .padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 30)
        }
        .onAppear(perform: carregar)
    }

    func linhaSugestao(_ s: Sugestao) -> some View {
        HStack(spacing: 11) {
            Inicial(nome: s.com.isEmpty ? s.titulo : s.com)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.titulo).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema)).lineLimit(1)
                Text([s.com, s.proximo, s.cobrar.isEmpty ? "" : "cobrar \(s.cobrar)"].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if sobre == s.id {
                BotaoPink(titulo: "Descartar") { descartar(s) }
                BotaoPink(titulo: "Virar pendência", primario: true) { aprovar(s) }
            } else if !s.origem.isEmpty {
                Text(s.origem).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(sobre == s.id ? Tema.sutil(esquema) : .clear))
        .contentShape(Rectangle())
        .onHover { h in sobre = h ? s.id : (sobre == s.id ? nil : sobre) }
        .help([s.titulo, s.proximo].joined(separator: "\n"))
    }

    func linhaQuarentena(_ n: String) -> some View {
        HStack(spacing: 11) {
            Inicial(nome: n)
            Button(n) { JanelaApp.shared.mostrar(.pessoas, pessoa: n) }
                .buttonStyle(.plain).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema))
            Spacer(minLength: 8)
            if sobre == "q:" + n || confirmar == n {
                BotaoPink(titulo: confirmar == n ? "Descartar mesmo?" : "Descartar") {
                    if confirmar == n { confirmar = ""; comando(["descartar", n, "descartada na caixa de revisão do Pink"], "\(n) descartada.") }
                    else { confirmar = n }
                }
                BotaoPink(titulo: "Promover", primario: true) { comando(["promover", n], "\(n) promovida.") }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(sobre == "q:" + n ? Tema.sutil(esquema) : .clear))
        .contentShape(Rectangle())
        .onHover { h in sobre = h ? "q:" + n : (sobre == "q:" + n ? nil : sobre) }
    }

    func carregar() {
        revisoes = Revisoes.todas().filter { $0.gravacao == nil }
        sugestoes = arquivosSugestao.flatMap { u in
            Sugestao.ler((try? String(contentsOf: u, encoding: .utf8)) ?? "", arquivo: u.path)
        }
        let q = URL(fileURLWithPath: Prefs.shared.cofre).appendingPathComponent("Pessoas/Provisórias")
        quarentena = ((try? FileManager.default.contentsOfDirectory(atPath: q.path)) ?? [])
            .filter { $0.hasSuffix(".md") }.map { String($0.dropLast(3)) }.sorted()
    }

    func aprovar(_ s: Sugestao) {
        var item = ItemRev(ItemIA(tipo: "pendencia", titulo: s.titulo, proximo: s.proximo, cobrar: s.cobrar))
        item.com = s.com
        Task {
            let r = await Cerebro.real.gravar(item, origem: "sugestão (\(s.origem))")
            if r.ok { marcar(s, aprovada: true); aviso = "Virou pendência: \(s.titulo)"; Companheiro.shared.alimentar() }
            else if case .parecida(let t) = r { aviso = "Já existe uma parecida: \(t.prefix(140))" }
            else { aviso = "Não gravou: \(r)" }
            NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
        }
    }

    func descartar(_ s: Sugestao) { marcar(s, aprovada: false); Companheiro.shared.alimentar() }

    func marcar(_ s: Sugestao, aprovada: Bool) {
        let u = URL(fileURLWithPath: s.arquivo)
        guard let t = try? String(contentsOf: u, encoding: .utf8) else { return }
        try? Sugestao.marcar(s, aprovada: aprovada, em: t).write(to: u, atomically: true, encoding: .utf8)
        carregar()
    }

    func comando(_ args: [String], _ ok: String) {
        Task {
            let s = await Cerebro.real.comando(args)
            aviso = s.ok ? ok : "Deu ruim: \(s.tudo.suffix(160))"
            if s.ok { Companheiro.shared.alimentar() }
            carregar()
        }
    }
}

// MARK: - Conversa

struct ConversaVista: View {
    @ObservedObject var c = Conversa.shared
    @ObservedObject var prefs = Prefs.shared
    @Environment(\.colorScheme) var esquema
    @FocusState private var focoCampo: Bool

    static let ideias = ["O que eu tenho pra fazer hoje?", "Como tá o clima com a Lúcia?", "O que ficou combinado com a Joana do Torre A 310?",
                         "Quem faz aniversário esse mês?"]

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 8) {
                Cabecalho(titulo: "Conversa")
                Spacer()
                Toggle("Responder em voz", isOn: $prefs.falarRespostas).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11.5))
                    .padding(.trailing, 6)
                if !c.mensagens.isEmpty {
                    BotaoPink(titulo: c.selecionando ? "Cancelar seleção" : "Selecionar") {
                        c.selecionando ? c.sairSelecao() : c.comecarSelecao()
                    }
                    .help("Escolher várias mensagens pra copiar, responder ou guardar")
                    BotaoPink(titulo: "Nova conversa") { c.novaConversa() }
                        .help("Guarda esta conversa e começa outra do zero")
                }
            }
            .padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 12)

            if c.mensagens.isEmpty && !c.pensando {
                VStack(alignment: .leading, spacing: 10) {
                    Spacer()
                    Text("Pergunta, pede ou desabafa. Eu lembro da conversa inteira e respondo pelo que tá no cérebro.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    FlowLayout(espaco: 8) {
                        ForEach(Self.ideias, id: \.self) { i in
                            Button { c.enviar(i) } label: {
                                Text(i).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tema.tinta(esquema).opacity(0.85))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Capsule().fill(Tema.sutil(esquema)))
                            }
                            .buttonStyle(Apertar())
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                }
                .padding(.horizontal, 30).padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            } else {
                ScrollViewReader { leitor in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(c.mensagens) { m in
                                BolhaConversa(m: m, ultima: m.id == c.mensagens.last?.id, irPara: { irPara($0, leitor) }).id(m.id)
                            }
                            if c.pensando {
                                BolhaConversa(m: Mensagem(deMim: false, texto: c.parcial.isEmpty ? "Tramando..." : c.parcial), pensando: true).id("parcial")
                            }
                        }
                        .padding(.horizontal, 30).padding(.vertical, 8)
                    }
                    .onChange(of: c.mensagens.count) { _, _ in withAnimation { leitor.scrollTo(c.mensagens.last?.id, anchor: .bottom) } }
                    .onChange(of: c.parcial) { _, _ in leitor.scrollTo("parcial", anchor: .bottom) }
                    .onAppear { leitor.scrollTo(c.mensagens.last?.id, anchor: .bottom) }
                }
            }

            if let e = c.erro { Text(e).font(.system(size: 12)).foregroundStyle(Tema.rosa).padding(.horizontal, 30) }

            Group {
                if c.selecionando { barraSelecao } else { campo }
            }
            .padding(.horizontal, 30).padding(.top, 8).padding(.bottom, 22)
        }
        .onExitCommand { if c.selecionando { c.sairSelecao() } else if !c.citando.isEmpty { c.citando = [] } }
        .onChange(of: c.citando.count) { a, n in if n > a && !c.amostra { focoCampo = true } }
    }

    func irPara(_ id: String, _ leitor: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.25)) { leitor.scrollTo(id, anchor: .center) }
        c.destaque = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { if c.destaque == id { withAnimation { c.destaque = nil } } }
    }

    var campo: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !c.citando.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(c.citando.count == 1 ? "RESPONDENDO A" : "RESPONDENDO A \(c.citando.count) MENSAGENS")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(c.citando, id: \.id) { q in
                        HStack(spacing: 8) {
                            CitacaoVista(q: q, compacta: true)
                            Button { c.tirarCitacao(q.id) } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20).background(Circle().fill(Tema.sutil(esquema)))
                            }
                            .buttonStyle(.plain).help("Tirar")
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                BotaoFalar()
                TextField(c.citando.isEmpty ? "Fala comigo..." : "Sua resposta pra isso...", text: $c.texto, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(1...6)
                    .focused($focoCampo)
                    .onSubmit { c.enviar() }
                if c.pensando { BotaoPink(titulo: "Parar") { c.cancelar() } }
                else { BotaoPink(titulo: "Enviar", primario: !c.texto.isEmpty) { c.enviar() }.disabled(c.texto.isEmpty).opacity(c.texto.isEmpty ? 0.5 : 1) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tema.sutil(esquema)))
    }

    var barraSelecao: some View {
        let n = c.selecionadas.count
        return HStack(spacing: 8) {
            Text(n == 0 ? "Clica nas mensagens. Com shift pega um trecho inteiro." : (n == 1 ? "1 selecionada" : "\(n) selecionadas"))
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(n == 0 ? .secondary : Tema.tinta(esquema))
            Spacer()
            BotaoPink(titulo: "Todas") { c.selecionarTudo() }
            Group {
                BotaoPink(titulo: "Guardar no cérebro") { c.guardarSelecionadas() }
                BotaoPink(titulo: "Responder a elas") { c.citarSelecionadas() }
                BotaoPink(titulo: "Copiar", primario: n > 0) { c.copiarSelecionadas() }
                    .keyboardShortcut("c", modifiers: .command)
            }
            .disabled(n == 0).opacity(n == 0 ? 0.45 : 1)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tema.rosa.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tema.rosa.opacity(0.35), lineWidth: 1))
    }
}

/// Uma mensagem: citação no topo, texto, notas, botões do Pink e, com o mouse em cima, responder, copiar e selecionar.
struct BolhaConversa: View {
    var m: Mensagem
    var pensando = false
    var ultima = false
    var irPara: (String) -> Void = { _ in }
    @ObservedObject var c = Conversa.shared
    @State private var hover = false
    @State private var copiado = false
    @Environment(\.colorScheme) var esquema

    var selecionada: Bool { c.selecionadas.contains(m.id) }
    var acesa: Bool { selecionada || c.destaque == m.id }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if c.selecionando && !pensando {
                Image(systemName: selecionada ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(selecionada ? Tema.rosa : Color.secondary.opacity(0.5))
                    .padding(.top, 10)
            }
            if m.deMim { Spacer(minLength: 90) }
            else { PinkDesenho(fase: pensando ? .pensando : .parado, animado: pensando).frame(width: 34, height: 31).padding(.top, 4) }
            VStack(alignment: m.deMim ? .trailing : .leading, spacing: 3) {
                bolha
                if !pensando && !c.selecionando {
                    ferramentas.opacity(hover ? 1 : 0).animation(.easeOut(duration: 0.12), value: hover)
                }
            }
            if !m.deMim { Spacer(minLength: 90) }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .overlay {
            if c.selecionando && !pensando {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { c.tocar(m, shift: NSEvent.modifierFlags.contains(.shift)) }
            }
        }
        .contextMenu {
            if !pensando {
                Button("Responder") { c.citar(m) }
                Button("Copiar") { c.copiar(m) }
                Button("Selecionar várias") { c.comecarSelecao(m) }
                if !m.deMim {
                    Divider()
                    Button("Ouvir") { c.falar(m.texto) }
                    Button("Guardar no cérebro") { c.guardar(m) }
                }
            }
        }
    }

    var bolha: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(m.cita, id: \.id) { q in
                Button { irPara(q.id) } label: { CitacaoVista(q: q) }.buttonStyle(.plain).help("Ir pra essa mensagem")
            }
            textoMD(m.texto).font(.system(size: 14)).lineSpacing(2.5).textSelection(.enabled)
                .foregroundStyle(Tema.tinta(esquema).opacity(pensando ? 0.7 : 1))
            if !m.deMim && !m.notas.isEmpty {
                FlowLayout(espaco: 6) {
                    ForEach(m.notas, id: \.self) { n in
                        Button { if ehPessoa(n) { JanelaApp.shared.mostrar(.pessoas, pessoa: n) } else { PainelModelo.shared.abrirNota(n) } } label: {
                            Chip(texto: n, cor: Tema.rosa)
                        }.buttonStyle(.plain)
                    }
                }
            }
            if !m.deMim && !pensando && !m.acoes.isEmpty { AcoesConversa(m: m, ultima: ultima) }
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(m.deMim ? Tema.rosa.opacity(0.2) : Tema.sutil(esquema)))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Tema.rosa.opacity(acesa ? 0.9 : 0), lineWidth: 2))
        .animation(.easeOut(duration: 0.15), value: acesa)
    }

    var ferramentas: some View {
        HStack(spacing: 12) {
            Button("Responder") { c.citar(m) }
            Button(copiado ? "Copiado" : "Copiar") {
                c.copiar(m); copiado = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiado = false }
            }
            Button("Selecionar") { c.comecarSelecao(m) }
            if !m.deMim {
                Button("Ouvir") { c.falar(m.texto) }
                Button("Guardar no cérebro") { c.guardar(m) }
            }
        }
        .buttonStyle(LinkPink()).font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 6)
    }
}

/// A mensagem marcada, com a barrinha rosa do lado.
struct CitacaoVista: View {
    var q: Citacao
    var compacta = false
    @Environment(\.colorScheme) var esquema
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5).fill(Tema.rosa).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(q.deMim ? "Você" : "Pink").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tema.rosa)
                Text(semLinks(q.texto).replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 12)).foregroundStyle(Tema.tinta(esquema).opacity(0.65)).lineLimit(compacta ? 1 : 2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).padding(.leading, 6).padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Os botões que o Pink pôs na resposta.
struct AcoesConversa: View {
    var m: Mensagem
    var ultima: Bool
    @ObservedObject var c = Conversa.shared
    @Environment(\.colorScheme) var esquema

    var body: some View {
        let copias = m.acoes.filter { $0.tipo == .copiar }
        let outras = m.acoes.filter { $0.tipo == .pendencia || $0.tipo == .fato || $0.tipo == .abrir }
        let respostas = m.acoes.filter { $0.tipo == .responder }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(copias) { a in CaixaCopiar(a: a) }
            if !outras.isEmpty {
                FlowLayout(espaco: 6) { ForEach(outras) { a in botao(a) } }
            }
            ForEach(outras.filter { c.abertaAcao == $0.id && !$0.gravada }) { a in CartaoGravar(a: a, m: m) }
            if ultima && !respostas.isEmpty && !c.pensando {
                FlowLayout(espaco: 6) {
                    ForEach(respostas) { a in
                        Button { c.executar(a, em: m) } label: {
                            Text(a.rotulo).font(.system(size: 12, weight: .semibold)).foregroundStyle(Tema.rosa)
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .background(Capsule().stroke(Tema.rosa.opacity(0.6), lineWidth: 1.2))
                        }
                        .buttonStyle(Apertar()).help("Manda isso como resposta")
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    func botao(_ a: AcaoConversa) -> some View {
        let icone = a.gravada ? "checkmark" : (a.tipo == .pendencia ? "plus" : (a.tipo == .fato ? "text.badge.plus" : "arrow.up.forward"))
        let prefixo = a.tipo == .pendencia ? "Pendência" : (a.tipo == .fato ? "Fato" : "Abrir")
        let aberto = c.abertaAcao == a.id
        return Button { c.executar(a, em: m) } label: {
            HStack(spacing: 5) {
                Image(systemName: icone).font(.system(size: 10, weight: .bold))
                Text(prefixo).font(.system(size: 11.5, weight: .semibold)).opacity(0.65)
                Text(a.rotulo).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(a.gravada ? Color.green : Tema.tinta(esquema).opacity(0.9))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(aberto ? Tema.rosa.opacity(0.18) : Color.primary.opacity(0.07)))
        }
        .buttonStyle(Apertar())
        .disabled(a.gravada)
        .help(a.gravada ? "Já está no cérebro" : (a.tipo == .abrir ? "Abrir a nota" : "Confere antes de gravar"))
    }
}

/// Rascunho pronto pra colar em outro lugar.
struct CaixaCopiar: View {
    var a: AcaoConversa
    @State private var copiado = false
    @State private var tudo = false
    @Environment(\.colorScheme) var esquema
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(a.rotulo.uppercased()).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                BotaoPink(titulo: copiado ? "Copiado" : "Copiar", primario: !copiado) {
                    Conversa.copiarTexto(a.texto); copiado = true
                }
            }
            Text(a.texto).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
                .foregroundStyle(Tema.tinta(esquema)).lineLimit(tudo ? nil : 10)
                .fixedSize(horizontal: false, vertical: true)
            if a.texto.count > 700 {
                Button(tudo ? "Mostrar menos" : "Mostrar tudo") { tudo.toggle() }.buttonStyle(LinkPink()).font(.system(size: 11.5, weight: .medium))
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tema.fundo(esquema).opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Tema.rosa.opacity(0.35), lineWidth: 1))
    }
}

/// Confere a pendência ou o fato antes de gravar. Gravar é o segundo clique.
struct CartaoGravar: View {
    let a: AcaoConversa
    let m: Mensagem
    @State private var r: AcaoConversa
    @ObservedObject var c = Conversa.shared
    @Environment(\.colorScheme) var esquema

    init(a: AcaoConversa, m: Mensagem) { self.a = a; self.m = m; _r = State(initialValue: a) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(a.tipo == .fato ? "FATO PRA GUARDAR · CONFERE ANTES" : "PENDÊNCIA NOVA · CONFERE ANTES")
                .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            if a.tipo == .fato {
                campo("nota", $r.nota)
                campo("fato", $r.texto, linhas: 4)
            } else {
                campo("título", $r.titulo)
                campo("com", $r.com)
                campo("cobrar", $r.cobrar)
                campo("próximo", $r.proximo, linhas: 4)
            }
            if let f = a.feito, !a.gravada {
                Text(f.hasPrefix("parecida: ") ? String(f.dropFirst(10)) : f).font(.system(size: 11.5)).foregroundStyle(Tema.rosa).lineLimit(4)
            }
            HStack(spacing: 6) {
                BotaoPink(titulo: c.gravandoAcao == a.id ? "Gravando..." : "Gravar no cérebro", primario: true) { c.gravar(r, em: m) }
                if a.feito?.hasPrefix("parecida") == true {
                    BotaoPink(titulo: "Gravar mesmo assim") { c.gravar(r, em: m, nova: true) }
                }
                BotaoPink(titulo: "Cancelar") { c.abertaAcao = nil }
            }
            .padding(.top, 2)
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tema.fundo(esquema).opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Tema.linha(esquema), lineWidth: 1))
    }

    func campo(_ rotulo: String, _ b: Binding<String>, linhas: Int = 1) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(rotulo).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
            TextField("", text: b, axis: .vertical).textFieldStyle(.plain).font(.system(size: 12.5)).lineLimit(1...linhas)
                .padding(.horizontal, 7).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.sutil(esquema)))
        }
    }
}

/// Segura pra falar, solta pra mandar.
struct BotaoFalar: View {
    @ObservedObject var c = Conversa.shared
    @State private var apertado = false
    var body: some View {
        Image(systemName: c.ouvindo ? "waveform" : "mic.fill")
            .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            .frame(width: 32, height: 32).background(Circle().fill(c.ouvindo ? Color.red : Tema.rosa))
            .scaleEffect(c.ouvindo ? 1.12 : 1).animation(.easeOut(duration: 0.16), value: c.ouvindo)
            .help("Segura pra falar")
            .onLongPressGesture(minimumDuration: 0.15, maximumDistance: 40, pressing: { p in
                if p && !apertado { apertado = true; c.comecarFala() }
                if !p && apertado { apertado = false; c.pararFala() }
            }, perform: {})
    }
}

// MARK: - Pessoas

struct PessoasVista: View {
    @ObservedObject var j = JanelaApp.shared
    @State private var busca = ""
    @State private var todas: [String] = []
    @State private var sumidas: [(nome: String, dias: Int)] = []
    @State private var conhecidas: [String] = []
    @Environment(\.colorScheme) var esquema

    var filtradas: [String] {
        busca.isEmpty ? todas : todas.filter { $0.lowercased().contains(busca.lowercased()) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Cabecalho(titulo: "Pessoas").padding(.leading, 4)
                CampoBusca(dica: "Quem?", texto: $busca)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if busca.isEmpty && !sumidas.isEmpty {
                            Rotulo(t: "Faz tempo que você não fala com").padding(.leading, 8).padding(.top, 2).padding(.bottom, 2)
                            ForEach(sumidas.prefix(5), id: \.nome) { x in linha(x.nome, extra: "\(x.dias) dias") }
                        }
                        if busca.isEmpty && !conhecidas.isEmpty {
                            Rotulo(t: "Quem eu conheço bem", n: conhecidas.count).padding(.leading, 8).padding(.top, 10).padding(.bottom, 2)
                            ForEach(conhecidas, id: \.self) { n in linha(n) }
                        }
                        if busca.isEmpty {
                            Rotulo(t: "Todo mundo", n: todas.count).padding(.leading, 8).padding(.top, 10).padding(.bottom, 2)
                        }
                        ForEach(filtradas, id: \.self) { n in linha(n) }
                        if filtradas.isEmpty { Text("Ninguém com esse nome no cérebro.").font(.system(size: 12)).foregroundStyle(.secondary).padding(8) }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.top, 44).padding(.bottom, 14)
            .frame(width: 290)

            Rectangle().fill(Tema.linha(esquema)).frame(width: 1)

            Group {
                if let p = j.pessoa { PessoaVista(nome: p).id(p) }
                else { Vazio(frase: "Quem a gente vai estudar hoje?", sub: "Escolhe alguém aí do lado. Eu conto o que sei.") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear(perform: carregar)
    }

    func linha(_ n: String, extra: String = "") -> some View {
        let sel = j.pessoa == n
        return Button { j.pessoa = n } label: {
            HStack(spacing: 10) {
                Inicial(nome: n, destaque: sel)
                Text(n).font(.system(size: 13, weight: sel ? .semibold : .medium)).foregroundStyle(Tema.tinta(esquema).opacity(sel ? 1 : 0.85)).lineLimit(1)
                Spacer(minLength: 4)
                if !extra.isEmpty { Text(extra).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(sel ? Tema.sutil(esquema) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func carregar() {
        let base = URL(fileURLWithPath: Prefs.shared.cofre).appendingPathComponent("Pessoas")
        var nomes: [String] = []
        for sub in ["", "Provisórias"] {
            let d = sub.isEmpty ? base : base.appendingPathComponent(sub)
            nomes += ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter { $0.hasSuffix(".md") }.map { String($0.dropLast(3)) }
        }
        todas = Array(Set(nomes)).sorted { $0.localizedCompare($1) == .orderedAscending }
        sumidas = PessoasVista.faltaFalar()
        let u = URL(fileURLWithPath: Prefs.shared.cofre).deletingLastPathComponent().appendingPathComponent("_indice/pessoas_sugestoes/_estado.json")
        if let d = try? Data(contentsOf: u), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            let existentes = Set(todas)
            conhecidas = j.keys.filter { existentes.contains($0) && $0 != "Brenno" }.sorted { $0.localizedCompare($1) == .orderedAscending }
        }
    }

    /// Quem tinha conversa e sumiu há 21 dias ou mais (pela última mensagem lida nas varreduras).
    static func faltaFalar() -> [(nome: String, dias: Int)] {
        let u = URL(fileURLWithPath: Prefs.shared.cofre).deletingLastPathComponent().appendingPathComponent("_indice/pessoas_sugestoes/_estado.json")
        guard let d = try? Data(contentsOf: u), let j = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Any]] else { return [] }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        var saida: [(String, Int)] = []
        for (nome, v) in j {
            guard let ate = v["ate"] as? String, let data = df.date(from: ate) else { continue }
            let dias = Int(Date().timeIntervalSince(data) / 86400)
            if dias >= 21 && dias <= 180 { saida.append((nome, dias)) }
        }
        return saida.sorted { $0.1 < $1.1 }
    }
}

struct PessoaVista: View {
    var nome: String
    @State private var secoes: [(titulo: String, texto: String)] = []
    @State private var resumo = ""
    @State private var caminho: String?
    @State private var aniversario: String?
    @State private var pendencias: [Pendencia] = []
    @State private var verSegredo = false
    @Environment(\.colorScheme) var esquema

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Inicial(nome: nome, destaque: true, lado: 52)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(nome).font(.system(size: 25, weight: .bold, design: .rounded)).foregroundStyle(Tema.tinta(esquema))
                        HStack(spacing: 6) {
                            if let a = aniversario { Chip(texto: "aniversário \(a)", cor: Tema.rosa) }
                            if !pendencias.isEmpty { Chip(texto: "\(pendencias.count) em aberto", cor: .orange) }
                            if caminho?.contains("/Provisórias/") == true { Chip(texto: "de quarentena") }
                        }
                    }
                }
                HStack(spacing: 8) {
                    BotaoPink(titulo: "Ficha antes de falar com \(primeiro)", primario: true) {
                        Painel.shared.mostrar(.ficha); PainelModelo.shared.texto = nome; PainelModelo.shared.montarFicha(nome)
                    }
                    BotaoPink(titulo: "Conversar sobre \(primeiro)") {
                        JanelaApp.shared.mostrar(.conversa); Conversa.shared.enviar("Me fala de \(nome): como está a relação agora e o que eu preciso lembrar.")
                    }
                    if let c = caminho { BotaoPink(titulo: "Abrir a nota") { NSWorkspace.shared.open(URL(fileURLWithPath: c)) } }
                }

                if let agora = secoes.first(where: { $0.titulo.lowercased().contains("agora") }) {
                    // o clima de agora é o que mais importa: vai em destaque, na fala do Pink
                    HStack(alignment: .top, spacing: 12) {
                        PinkDesenho(fase: .parado, animado: false).frame(width: 44, height: 40)
                        VStack(alignment: .leading, spacing: 4) {
                            Rotulo(t: "Como está agora")
                            textoNota(agora.texto).font(.system(size: 13.5)).lineSpacing(3).textSelection(.enabled)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tema.rosa.opacity(0.1)))
                }

                if !pendencias.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Rotulo(t: "Aberto com \(primeiro)", n: pendencias.count).padding(.leading, 8)
                        ForEach(pendencias) { p in
                            Button { Painel.shared.mostrar(.pendencias); PainelModelo.shared.texto = p.titulo; PainelModelo.shared.carregarPendencias() } label: {
                                Linha(letra: "P", titulo: p.titulo, sub: p.proximo, atencao: true)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if secoes.isEmpty && !resumo.isEmpty {
                    Cartao(titulo: "Resumo") { textoNota(resumo).font(.system(size: 13)).lineSpacing(3) }
                }
                if secoes.isEmpty && resumo.isEmpty {
                    Text("Ainda não li o suficiente dessa pessoa. A leitura diária escreve quando tiver conversa.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                ForEach(secoes.filter { !$0.titulo.lowercased().contains("agora") }, id: \.titulo) { s in
                    if s.titulo.lowercased().contains("só entre nós") {
                        Cartao(titulo: s.titulo) {
                            if verSegredo { textoNota(s.texto).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled) }
                            else {
                                HStack(spacing: 8) {
                                    Image(systemName: "lock.fill").foregroundStyle(Tema.rosa)
                                    Text("Guardado a sete chaves.").font(.system(size: 13)).foregroundStyle(.secondary)
                                    Spacer()
                                    BotaoPink(titulo: "Mostrar") { verSegredo = true }
                                }
                            }
                        }
                    } else {
                        Cartao(titulo: s.titulo) {
                            textoNota(s.texto).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(.horizontal, 28).padding(.top, 44).padding(.bottom, 28)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await carregar() }
    }

    var primeiro: String { nome.split(separator: " ").first.map(String.init) ?? nome }

    func carregar() async {
        caminho = await Cerebro.real.caminho(daNota: nome)
        guard let c = caminho, let t = try? String(contentsOfFile: c, encoding: .utf8) else { return }
        aniversario = Radar.lerAniversario(t).map { String(format: "%02d/%02d", $0.dia, $0.mes) }
        if let m = t.range(of: #"(?s)## Resumo\n(.*?)(?=\n## |\z)"#, options: .regularExpression) {
            resumo = String(t[m]).replacingOccurrences(of: "## Resumo\n", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        secoes = PessoaVista.secoesComigo(t)
        let a = await Cerebro.real.abertas()
        pendencias = a.lista.filter { $0.com.lowercased().contains(primeiro.lowercased()) || $0.titulo.lowercased().contains(primeiro.lowercased()) }
    }

    /// As subseções (### ...) da seção Comigo (ou Quem eu sou).
    static func secoesComigo(_ t: String) -> [(titulo: String, texto: String)] {
        guard let r = t.range(of: #"(?s)## (Comigo|Quem eu sou)\n.*?(?=\n## |\z)"#, options: .regularExpression) else { return [] }
        var saida: [(String, String)] = []
        var titulo = ""
        var buf: [String] = []
        for l in t[r].components(separatedBy: "\n").dropFirst() {
            if l.hasPrefix("### ") {
                if !titulo.isEmpty { saida.append((titulo, buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))) }
                titulo = String(l.dropFirst(4)); buf = []
            } else if !l.hasPrefix("_lido") {
                buf.append(l)
            }
        }
        if !titulo.isEmpty { saida.append((titulo, buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))) }
        return saida
    }
}

// MARK: - Histórico

struct HistoricoVista: View {
    @State private var registros: [Registro] = []
    @State private var leituras: [String] = []
    @State private var confirmar = ""
    @State private var aviso = ""
    @State private var sobre: String?
    @Environment(\.colorScheme) var esquema

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Cabecalho(titulo: "Histórico", sub: "Tudo que eu gravei no cérebro por ordem sua. Dá pra desfazer.")
                if !aviso.isEmpty {
                    Text(aviso).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tema.rosa)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Tema.rosa.opacity(0.12)))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Rotulo(t: "Gravado pelo Pink", n: registros.count).padding(.leading, 8)
                    if registros.isEmpty {
                        Text("Nada ainda. Quando você aprovar alguma coisa, fica registrado aqui.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).padding(.leading, 8).padding(.top, 2)
                    }
                    ForEach(registros) { r in linha(r) }
                }
                if !leituras.isEmpty {
                    Cartao(titulo: "Leituras automáticas das pessoas") {
                        ForEach(leituras.prefix(15), id: \.self) { l in
                            Text(l).font(.system(size: 11.5)).foregroundStyle(Tema.tinta(esquema).opacity(0.75)).lineLimit(1)
                        }
                    }
                }
            }
            .padding(.horizontal, 30).padding(.top, 44).padding(.bottom, 30)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: carregar)
    }

    func linha(_ r: Registro) -> some View {
        let letra = ["fato": "F", "pendencia": "P", "ata": "A", "status": "S"][r.tipo] ?? "•"
        let nome = ["fato": "fato", "pendencia": "pendência", "ata": "ata", "status": "pendência fechada"][r.tipo] ?? r.tipo
        return HStack(spacing: 11) {
            Quadradinho(letra: letra, destaque: r.tipo == "pendencia" && !r.desfeito)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.texto.isEmpty ? r.nota : r.texto).font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Tema.tinta(esquema).opacity(r.desfeito ? 0.45 : 1)).strikethrough(r.desfeito).lineLimit(1)
                Text("\(nome) em \(r.nota)  ·  \(Hoje.formatar(r.quando, "dd/MM HH:mm"))  ·  \(r.origem)")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if r.desfeito { Chip(texto: "desfeito") }
            else if sobre == r.id || confirmar == r.id {
                BotaoPink(titulo: confirmar == r.id ? "Desfazer mesmo?" : "Desfazer") {
                    if confirmar == r.id { confirmar = ""; desfazer(r) } else { confirmar = r.id }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(sobre == r.id ? Tema.sutil(esquema) : .clear))
        .contentShape(Rectangle())
        .onHover { h in sobre = h ? r.id : (sobre == r.id ? nil : sobre) }
        .help(r.texto)
    }

    func carregar() {
        registros = Historico.todos()
        let u = URL(fileURLWithPath: Prefs.shared.cofre).deletingLastPathComponent().appendingPathComponent("_indice/pessoas_sugestoes/_log.txt")
        leituras = ((try? String(contentsOf: u, encoding: .utf8)) ?? "").split(separator: "\n").suffix(40).reversed().map(String.init)
    }

    func desfazer(_ r: Registro) {
        Task {
            let c = Cerebro.real
            var ok = false
            switch r.tipo {
            case "fato":
                if let p = await c.caminho(daNota: r.nota), let t = try? String(contentsOfFile: p, encoding: .utf8),
                   let novo = Historico.tirarFato(r.texto, deNota: t) {
                    ok = (try? novo.write(toFile: p, atomically: true, encoding: .utf8)) != nil
                }
            case "pendencia":
                ok = await c.comando(["status", r.nota, "resolvida", "desfeito no Pink"]).ok
            case "status":
                ok = await c.comando(["status", r.nota, "aberta", "reaberta no Pink"]).ok
            case "ata":
                let p = URL(fileURLWithPath: Prefs.shared.cofre).appendingPathComponent("Reuniões/\(r.nota).md")
                let destino = URL(fileURLWithPath: Prefs.shared.foraDoCofre).appendingPathComponent("descartado/\(r.nota).md")
                try? FileManager.default.createDirectory(at: destino.deletingLastPathComponent(), withIntermediateDirectories: true)
                ok = (try? FileManager.default.moveItem(at: p, to: destino)) != nil
            default: break
            }
            if ok { Historico.marcarDesfeito(r.id); aviso = "Desfeito." } else { aviso = "Não consegui desfazer esse." }
            NotificationCenter.default.post(name: .pendenciasMudaram, object: nil)
            carregar()
        }
    }
}
