import AppKit
import Combine
import ServiceManagement
import SwiftUI

// MARK: - Barra de menu

/// O ícone do Pink na barra de menu, com o número do que está com o Brenno.
@MainActor
final class MenuBarra: NSObject, NSMenuDelegate {
    static let shared = MenuBarra()
    private var item: NSStatusItem!
    private var sacola = Set<AnyCancellable>()

    func montar() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = PinkImagem.barra()
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "Pink"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        // o número ao lado do Pink é só o que está com o Brenno, nunca o total
        Pendencias.shared.$total
            .sink { [weak self] n in self?.redesenhar(n) }
            .store(in: &sacola)
        // a gracinha do dia aparece passando o mouse no ícone
        Ilha.shared.$frase
            .sink { [weak self] f in self?.item.button?.toolTip = "Pink: " + f }
            .store(in: &sacola)
    }

    private func redesenhar(_ n: Int?) {
        guard let b = item?.button else { return }
        if let n {
            b.attributedTitle = NSAttributedString(string: " \(n)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
        } else {
            b.title = ""
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let p = Pendencias.shared
        Permissoes.shared.atualizar()
        Ilha.shared.gracinha()
        let fala = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        fala.image = PinkImagem.barra()
        fala.attributedTitle = NSAttributedString(string: Ilha.shared.frase,
                                                  attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)])
        fala.isEnabled = false
        menu.addItem(fala)
        menu.addItem(.separator())
        if Permissoes.shared.microfone != .liberado {
            menu.addItem(acao("Liberar o microfone...", #selector(liberarMicrofone)))
            if Permissoes.shared.microfone == .negado { menu.addItem(acao("Já liberei, reabrir o Pink", #selector(reabrir))) }
            menu.addItem(.separator())
        }
        let g = Gravador.shared.gravando
        let r = acao(g ? "Gravando... (abrir o gravador)" : "Gravar reunião  " + Prefs.shared.atalhoGravar.texto, #selector(gravar))
        menu.addItem(r)
        if !g { menu.addItem(acao("Nota de voz  " + Prefs.shared.atalhoVoz.texto, #selector(gravarVoz))) }
        menu.addItem(.separator())
        let total = p.total.map { $0 == 1 ? "1 pendência com você" : "\($0) pendências com você" } ?? "Pendências"
        menu.addItem(acao(total, #selector(abrirPendencias), tecla: "p"))
        let hoje = p.praHoje
        if !hoje.isEmpty {
            let cab = NSMenuItem(title: "Pra hoje", action: nil, keyEquivalent: "")
            cab.isEnabled = false
            menu.addItem(cab)
            for x in hoje.prefix(6) {
                let it = acao("   " + (x.titulo.count > 46 ? String(x.titulo.prefix(45)) + "…" : x.titulo), #selector(abrirPendencias))
                it.toolTip = [x.cobrarAgora ? "cobrar hoje, bola com " + nomesBonitos(x.com) : nomesBonitos(x.com), x.proximo].filter { !$0.isEmpty }.joined(separator: " · ")
                menu.addItem(it)
            }
        }
        let esp = Reunioes.shared.esperando.count
        menu.addItem(acao(esp > 0 ? "Gravações (\(esp) esperando revisão)" : "Gravações", #selector(abrirGravacoes), tecla: "g"))
        menu.addItem(.separator())
        menu.addItem(acao("Preferências...", #selector(preferencias), tecla: ","))
        menu.addItem(acao("Sair do Pink", #selector(sair), tecla: "q"))
    }

    private func acao(_ t: String, _ s: Selector, tecla: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: t, action: s, keyEquivalent: tecla)
        i.target = self
        return i
    }

    @objc func abrirPendencias() { JanelaApp.shared.mostrar(.pendencias) }
    @objc func abrirGravacoes() { JanelaApp.shared.mostrar(.gravacoes) }
    @objc func gravar() { Gravador.shared.gravando ? GravadorJanela.shared.mostrar() : GravadorJanela.shared.comecar(tipo: .reuniao) }
    @objc func gravarVoz() { GravadorJanela.shared.comecar(tipo: .voz) }
    @objc func liberarMicrofone() { Permissoes.shared.pedirMicrofone() }
    @objc func reabrir() { Permissoes.shared.reabrir() }
    @objc func preferencias() { AppDelegate.shared?.abrirPreferencias() }
    @objc func sair() { NSApp.terminate(nil) }
}

// MARK: - Preferências

struct PreferenciasVista: View {
    @ObservedObject var p = Prefs.shared
    @ObservedObject var perm = Permissoes.shared
    @State private var aoIniciar = SMAppService.mainApp.status == .enabled
    @State private var erroLogin: String?

    var body: some View {
        Form {
            Section("Permissões") {
                LabeledContent("Microfone") {
                    HStack {
                        Text(perm.texto).foregroundStyle(perm.microfone == .liberado ? Color.secondary : Tema.rosa)
                        if perm.microfone == .naoPedido { Button("Pedir acesso") { perm.pedirMicrofone() } }
                        if perm.microfone == .negado {
                            Button("Abrir Ajustes") { perm.abrirAjustesMicrofone() }
                            Button("Já liberei, reabrir") { perm.reabrir() }
                        }
                    }
                }
                Text("O Pink só usa o microfone pra gravar. Depois de liberar nos Ajustes, ele precisa reabrir pra enxergar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Atalhos") {
                LabeledContent("Abrir o Pink") { GravadorAtalho(atalho: $p.atalhoJanela) }
                LabeledContent("Gravar reunião") { GravadorAtalho(atalho: $p.atalhoGravar) }
                LabeledContent("Nota de voz") { GravadorAtalho(atalho: $p.atalhoVoz) }
                Text("Gravar reunião, gravando, abre o gravador. Nota de voz, gravando, para e manda pra revisão.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Chamadas") {
                Toggle("Quando uma chamada ligar o microfone, perguntar se eu gravo", isOn: $p.perguntarChamada)
                Text("Vale pra Meet, Teams, Zoom, WhatsApp e qualquer app que use o microfone por mais de alguns segundos. A pergunta aparece na ilha e numa notificação, que fica por cima até de tela cheia.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Caminhos") {
                caminho("Cofre", $p.cofre, pasta: true)
                caminho("claude", $p.claude, pasta: false, sugestoes: Prefs.candidatosClaude)
                caminho("python3", $p.python, pasta: false, sugestoes: Prefs.candidatosPython)
            }
            Section("Geral") {
                Toggle("Abrir ao iniciar o Mac", isOn: $aoIniciar)
                    .onChange(of: aoIniciar) { _, v in
                        do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; erroLogin = nil }
                        catch { erroLogin = error.localizedDescription }
                    }
                if let erroLogin { Text(erroLogin).font(.caption).foregroundStyle(Tema.rosa) }
                Toggle("Pink na Dock (desligado, fica só na barra de menu)", isOn: $p.dock)
                    .onChange(of: p.dock) { _, v in NSApp.setActivationPolicy(v ? .regular : .accessory); if !v { NSApp.activate(ignoringOtherApps: true) } }
                Toggle("Ilha no topo enquanto grava", isOn: $p.mostrarIlha)
                Picker("Cor do rádio", selection: $p.corRadio) {
                    Text("Rosa").tag("rosa"); Text("Preto").tag("preto"); Text("Creme").tag("creme")
                }
            }
            Section("Transcrição e ata") {
                LabeledContent("Transcrição") { Text("Transcritor da DataClix").foregroundStyle(.secondary) }
                Text("O áudio vai pra GPU da empresa pela internet. A chave é a do servidor transcritor do Claude Code.")
                    .font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nomes que eu erro (separados por vírgula)")
                    TextEditor(text: $p.dicionario).font(.system(size: 12)).frame(height: 60)
                    Text("Vai pro transcritor, que acerta mais a grafia, e pra quem monta a ata. Até 500 letras. Corrigiu um nome na ata? Põe aqui.").font(.caption).foregroundStyle(.secondary)
                }
                Picker("Modelo da ata", selection: $p.modeloIA) {
                    Text("Haiku (mais barato)").tag("haiku")
                    Text("Sonnet (recomendado)").tag("sonnet")
                    Text("Opus (mais caro)").tag("opus")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { perm.atualizar() }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    func caminho(_ t: String, _ b: Binding<String>, pasta: Bool, sugestoes: [String] = []) -> some View {
        LabeledContent(t) {
            HStack {
                TextField("", text: b).textFieldStyle(.roundedBorder).frame(minWidth: 240)
                    .foregroundStyle(FileManager.default.fileExists(atPath: Shell.resolver(b.wrappedValue)) ? Color.primary : Tema.rosa)
                if !sugestoes.isEmpty {
                    Menu("") {
                        ForEach(sugestoes, id: \.self) { s in
                            Button(s + (FileManager.default.isExecutableFile(atPath: s) ? "" : " (não existe)")) { b.wrappedValue = s }
                        }
                    }
                    .menuStyle(.borderlessButton).frame(width: 22)
                }
                Button("Escolher...") {
                    let o = NSOpenPanel()
                    o.canChooseDirectories = pasta
                    o.canChooseFiles = !pasta
                    o.directoryURL = URL(fileURLWithPath: (b.wrappedValue as NSString).deletingLastPathComponent)
                    if o.runModal() == .OK, let u = o.url { b.wrappedValue = u.path }
                }
            }
        }
    }
}
