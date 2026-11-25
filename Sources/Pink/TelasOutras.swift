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

    var arquivosSugestao: [URL] {
        let d = URL(fileURLWithPath: Prefs.shared.cofre).appendingPathComponent("_sistema/dados")
        return ["whatsapp_pendencias_sugeridas.md", "fontes_pendencias_sugeridas.md", "drive_pendencias_sugeridas.md"].map { d.appendingPathComponent($0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Cabecalho(titulo: "Caixa de revisão", sub: "Nada daqui foi pro cérebro ainda. Aprovar grava, descartar some.")
                if !aviso.isEmpty { Text(aviso).font(.system(size: 12)).foregroundStyle(Tema.rosa) }

                Cartao(titulo: "Revisões esperando (\(reunioes.esperando.count + revisoes.count))", icone: "checklist") {
                    if reunioes.esperando.isEmpty && revisoes.isEmpty { Text("Nenhuma.").foregroundStyle(.secondary) }
                    ForEach(reunioes.esperando) { g in
                        HStack {
                            Image(systemName: g.ehReuniao ? "person.3" : "mic")
                            Text(g.nomeVisivel).lineLimit(1)
                            Spacer()
                            Text(Hoje.formatar(g.criada, "dd/MM")).font(.system(size: 11)).foregroundStyle(.secondary)
                            Button("Revisar") { JanelaApp.shared.mostrar(.reunioes, gravacao: g.base) }
                        }
                    }
                    ForEach(revisoes) { s in
                        HStack {
                            Image(systemName: "square.and.pencil")
                            Text(s.titulo).lineLimit(1)
                            Spacer()
                            Text(Hoje.formatar(s.criada, "dd/MM")).font(.system(size: 11)).foregroundStyle(.secondary)
                            Button("Revisar") { Painel.shared.mostrar(Modo(rawValue: s.modo) ?? .anotar) }
                        }
                    }
                }

                Cartao(titulo: "Pendências sugeridas pelas varreduras (\(sugestoes.count))", icone: "lightbulb") {
                    if sugestoes.isEmpty { Text("Nenhuma sugestão aberta.").foregroundStyle(.secondary) }
                    ForEach(sugestoes) { s in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.titulo).font(.system(size: 13, weight: .medium))
                                Text([s.com.isEmpty ? "" : "com \(s.com)", s.proximo, s.cobrar.isEmpty ? "" : "cobrar \(s.cobrar)", s.origem]
                                        .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Virar pendência") { aprovar(s) }
                            Button("Descartar") { descartar(s) }
                        }
                        Divider()
                    }
                }

                Cartao(titulo: "Pessoas em quarentena (\(quarentena.count))", icone: "person.badge.clock") {
                    Text("Criadas por importador. Promover põe no gráfico; descartar tira do cofre e bloqueia o nome.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    ForEach(quarentena, id: \.self) { n in
                        HStack {
                            Button(n) { JanelaApp.shared.mostrar(.pessoas, pessoa: n) }.buttonStyle(.link)
                            Spacer()
                            Button("Promover") { comando(["promover", n], "\(n) promovida.") }
                            Button(confirmar == n ? "Confirmar?" : "Descartar") {
                                if confirmar == n { confirmar = ""; comando(["descartar", n, "descartada na caixa de revisão do Pink"], "\(n) descartada.") }
                                else { confirmar = n }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .onAppear(perform: carregar)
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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Cabecalho(titulo: "Conversa", sub: "Pergunta, pede, desabafa. Eu respondo pelo cérebro.")
                Spacer()
                Toggle("Responder em voz", isOn: $prefs.falarRespostas).toggleStyle(.switch).controlSize(.small)
                Button("Limpar") { c.limpar() }
            }
            .padding([.horizontal, .top], 22).padding(.bottom, 10)

            ScrollViewReader { leitor in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if c.mensagens.isEmpty {
                            Text("Tenta \"o que eu tenho pra cobrar do Paulo?\" ou \"como tá o clima com a Lúcia?\".")
                                .font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        ForEach(c.mensagens) { m in bolha(m).id(m.id) }
                        if c.pensando {
                            bolha(Mensagem(deMim: false, texto: c.parcial.isEmpty ? "Tramando..." : c.parcial)).id("parcial")
                        }
                    }
                    .padding(.horizontal, 22)
                }
                .onChange(of: c.mensagens.count) { _, _ in withAnimation { leitor.scrollTo(c.mensagens.last?.id, anchor: .bottom) } }
                .onChange(of: c.parcial) { _, _ in leitor.scrollTo("parcial", anchor: .bottom) }
            }

            if let e = c.erro { Text(e).font(.system(size: 12)).foregroundStyle(.red).padding(.horizontal, 22) }

            HStack(spacing: 8) {
                BotaoFalar()
                TextField("Fala comigo...", text: $c.texto, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(1...5)
                    .onSubmit { c.enviar() }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Tema.sutil(esquema)))
                if c.pensando { Button("Parar") { c.cancelar() } }
                else { Button("Enviar") { c.enviar() }.keyboardShortcut(.return, modifiers: .command).disabled(c.texto.isEmpty) }
            }
            .padding(16)
        }
    }

    func bolha(_ m: Mensagem) -> some View {
        HStack {
            if m.deMim { Spacer(minLength: 80) }
            VStack(alignment: .leading, spacing: 6) {
                textoMD(m.texto).font(.system(size: 14)).textSelection(.enabled)
                if !m.deMim && !m.notas.isEmpty {
                    FlowLayout(espaco: 6) {
                        ForEach(m.notas, id: \.self) { n in
                            Button(n) { PainelModelo.shared.abrirNota(n) }.buttonStyle(.link).font(.system(size: 11))
                        }
                    }
                }
                if !m.deMim && c.mensagens.contains(m) {
                    HStack(spacing: 10) {
                        Button("Guardar no cérebro") { c.guardar(m) }.buttonStyle(.link)
                        Button("Ouvir") { c.falar(m.texto) }.buttonStyle(.link)
                    }
                    .font(.system(size: 11))
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(m.deMim ? Tema.rosa.opacity(0.16) : Tema.sutil(esquema)))
            if !m.deMim { Spacer(minLength: 80) }
        }
    }
}

/// Segura pra falar, solta pra mandar.
struct BotaoFalar: View {
    @ObservedObject var c = Conversa.shared
    @State private var apertado = false
    var body: some View {
        Image(systemName: c.ouvindo ? "waveform.circle.fill" : "mic.circle")
            .font(.system(size: 26))
            .foregroundStyle(c.ouvindo ? .red : Tema.rosa)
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

    var filtradas: [String] {
        busca.isEmpty ? todas : todas.filter { $0.lowercased().contains(busca.lowercased()) }
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Procurar pessoa", text: $busca).textFieldStyle(.roundedBorder)
                if busca.isEmpty && !sumidas.isEmpty {
                    Text("FAZ TEMPO QUE VOCÊ NÃO FALA COM").font(.system(size: 10, weight: .semibold)).tracking(0.5).foregroundStyle(.secondary)
                    ForEach(sumidas.prefix(6), id: \.nome) { s in
                        Button { j.pessoa = s.nome } label: {
                            HStack { Text(s.nome).lineLimit(1); Spacer(); Text("\(s.dias) dias").font(.system(size: 11)).foregroundStyle(.secondary) }
                        }.buttonStyle(.plain)
                    }
                    Divider()
                }
                List(filtradas, id: \.self, selection: $j.pessoa) { n in Text(n).tag(n) }
                    .listStyle(.inset)
            }
            .padding(12)
            .frame(minWidth: 230, idealWidth: 260, maxWidth: 340)

            Group {
                if let p = j.pessoa { PessoaVista(nome: p).id(p) }
                else { Text("Escolha uma pessoa").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear(perform: carregar)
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Cabecalho(titulo: nome, sub: aniversario.map { "Aniversário \($0)" } ?? "")
                HStack(spacing: 8) {
                    BotaoPink(titulo: "Ficha antes de falar com \(primeiro)", primario: true) {
                        Painel.shared.mostrar(.ficha); PainelModelo.shared.texto = nome; PainelModelo.shared.montarFicha(nome)
                    }
                    BotaoPink(titulo: "Conversar sobre \(primeiro)") {
                        JanelaApp.shared.mostrar(.conversa); Conversa.shared.enviar("Me fala da \(nome): como está a relação agora e o que eu preciso lembrar.")
                    }
                    if let c = caminho { BotaoPink(titulo: "Abrir a nota") { NSWorkspace.shared.open(URL(fileURLWithPath: c)) } }
                }
                if !pendencias.isEmpty {
                    Cartao(titulo: "Aberto com \(primeiro)", icone: "exclamationmark.bubble") {
                        ForEach(pendencias) { p in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.titulo).font(.system(size: 13, weight: .medium))
                                if !p.proximo.isEmpty { Text(p.proximo).font(.system(size: 11)).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                if secoes.isEmpty && !resumo.isEmpty {
                    Cartao(titulo: "Resumo", icone: "person") { textoMD(resumo).font(.system(size: 13)) }
                }
                if secoes.isEmpty && resumo.isEmpty {
                    Text("Ainda não tem a seção Comigo. A leitura diária escreve quando tiver conversa suficiente.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(secoes, id: \.titulo) { s in
                    if s.titulo.lowercased().contains("só entre nós") {
                        Cartao(titulo: s.titulo, icone: "lock") {
                            if verSegredo { textoMD(s.texto).font(.system(size: 13)).textSelection(.enabled) }
                            else { Button("Mostrar (só pra você)") { verSegredo = true }.buttonStyle(.link) }
                        }
                    } else {
                        Cartao(titulo: s.titulo, icone: icone(s.titulo)) {
                            textoMD(s.texto).font(.system(size: 13)).textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(22)
        }
        .task { await carregar() }
    }

    var primeiro: String { nome.split(separator: " ").first.map(String.init) ?? nome }

    func icone(_ t: String) -> String {
        let l = t.lowercased()
        if l.contains("linha do tempo") { return "clock" }
        if l.contains("agora") { return "thermometer.medium" }
        if l.contains("falo") { return "text.bubble" }
        if l.contains("gosta") { return "heart" }
        if l.contains("data") { return "calendar" }
        if l.contains("outros") { return "person.3" }
        if l.contains("piada") { return "face.smiling" }
        if l.contains("cuidado") { return "exclamationmark.triangle" }
        return "person"
    }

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Cabecalho(titulo: "Histórico", sub: "Tudo que o Pink gravou no cérebro, com desfazer.")
                if !aviso.isEmpty { Text(aviso).font(.system(size: 12)).foregroundStyle(Tema.rosa) }
                Cartao(titulo: "Gravado pelo Pink", icone: "square.and.arrow.down") {
                    if registros.isEmpty { Text("Nada ainda.").foregroundStyle(.secondary) }
                    ForEach(registros) { r in
                        HStack(alignment: .top, spacing: 10) {
                            Text(Hoje.formatar(r.quando, "dd/MM HH:mm")).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                            Chip(texto: r.tipo, cor: r.tipo == "pendencia" ? Tema.rosa : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.nota).font(.system(size: 12, weight: .semibold)).strikethrough(r.desfeito)
                                Text(r.texto).font(.system(size: 12)).lineLimit(3).strikethrough(r.desfeito)
                                Text(r.origem).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !r.desfeito && ["fato", "pendencia", "ata", "status"].contains(r.tipo) {
                                Button(confirmar == r.id ? "Confirmar?" : "Desfazer") {
                                    if confirmar == r.id { confirmar = ""; desfazer(r) } else { confirmar = r.id }
                                }.controlSize(.small)
                            }
                        }
                        Divider()
                    }
                }
                Cartao(titulo: "Leituras automáticas (pessoas)", icone: "gearshape.2") {
                    if leituras.isEmpty { Text("Nenhuma ainda.").foregroundStyle(.secondary) }
                    ForEach(leituras, id: \.self) { l in Text(l).font(.system(size: 11, design: .monospaced)).lineLimit(1) }
                }
            }
            .padding(24)
        }
        .onAppear(perform: carregar)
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
