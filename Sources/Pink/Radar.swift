import Foundation

/// O que o Pink sabe sem ninguém perguntar: aniversários chegando e o Corinthians.
@MainActor
final class Radar: ObservableObject {
    static let shared = Radar()

    struct Aniversario: Equatable, Identifiable {
        var nome: String
        var dia: Int
        var mes: Int
        var faltam: Int
        var id: String { nome }
        var quando: String {
            switch faltam {
            case 0: return "hoje"
            case 1: return "amanhã"
            default: return String(format: "%02d/%02d, em %d dias", dia, mes, faltam)
            }
        }
    }

    struct Futebol: Codable, Equatable {
        var ultimo: String
        var resultado: String
        var proximo: String
        var zoeira: String
        var lidoEm: Date?
    }

    @Published private(set) var aniversarios: [Aniversario] = []
    @Published private(set) var futebol: Futebol?

    private let chaveFutebol = "radar.futebol"

    init() {
        if let d = UserDefaults.standard.data(forKey: chaveFutebol), let f = try? JSONDecoder().decode(Futebol.self, from: d) { futebol = f }
    }

    func atualizar() {
        let cofre = Prefs.shared.cofre
        Task.detached {
            let lista = Radar.aniversarios(noCofre: cofre, dias: 7, hoje: Date())
            await MainActor.run { self.aniversarios = lista }
        }
        if futebol?.lidoEm.map({ Date().timeIntervalSince($0) > 6 * 3600 }) ?? true { buscarFutebol() }
    }

    // MARK: aniversários

    /// "aniversário em 28/11", "aniversário 28/11", "faz aniversário dia 28/11".
    nonisolated static func lerAniversario(_ texto: String) -> (dia: Int, mes: Int)? {
        guard let r = texto.range(of: #"anivers[aá]rio[^\n/]{0,20}?(\d{1,2})/(\d{1,2})"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let nums = texto[r].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard nums.count >= 2, (1...31).contains(nums[nums.count - 2]), (1...12).contains(nums[nums.count - 1]) else { return nil }
        return (nums[nums.count - 2], nums[nums.count - 1])
    }

    nonisolated static func diasAte(dia: Int, mes: Int, hoje: Date, calendario: Calendar = .current) -> Int {
        let inicio = calendario.startOfDay(for: hoje)
        let ano = calendario.component(.year, from: inicio)
        for a in [ano, ano + 1] {
            if let d = calendario.date(from: DateComponents(year: a, month: mes, day: dia)), d >= inicio {
                return calendario.dateComponents([.day], from: inicio, to: d).day ?? 999
            }
        }
        return 999
    }

    /// Notas de pessoa com aniversário nos próximos `dias` dias.
    nonisolated static func aniversarios(noCofre cofre: String, dias: Int, hoje: Date) -> [Aniversario] {
        let pasta = URL(fileURLWithPath: cofre).appendingPathComponent("Pessoas")
        guard let en = FileManager.default.enumerator(at: pasta, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        var saida: [Aniversario] = []
        for case let u as URL in en where u.pathExtension == "md" {
            guard let t = try? String(contentsOf: u, encoding: .utf8), let a = lerAniversario(t) else { continue }
            let faltam = diasAte(dia: a.dia, mes: a.mes, hoje: hoje)
            if faltam <= dias {
                saida.append(Aniversario(nome: u.deletingPathExtension().lastPathComponent, dia: a.dia, mes: a.mes, faltam: faltam))
            }
        }
        return saida.sorted { ($0.faltam, $0.nome) < ($1.faltam, $1.nome) }
    }

    // MARK: Corinthians

    private func buscarFutebol() {
        let claude = Shell.resolver(Prefs.shared.claude)
        let prompt = """
        Hoje é \(Hoje.iso). Procure na web o último jogo do Corinthians já disputado até hoje e o próximo.
        O Brenno é corinthiano doente. Escreva uma zoeira curta do Pink pra ele, um ratinho vilão debochado: se perdeu, zoa;
        se ganhou, comemora com ele tirando onda; se empatou, provoca. Português do Brasil, sem emoji, sem travessão.
        Responda só JSON {"ultimo":"Corinthians 2 x 1 Palmeiras, 23/11, Brasileirão","resultado":"vitoria|empate|derrota","proximo":"adversário, data e campeonato","zoeira":"..."}
        """
        Task {
            let s = await Shell.rodar(claude, ["-p", prompt, "--model", "sonnet", "--output-format", "text", "--tools", "WebSearch", "--allowedTools", "WebSearch",
                                               "--mcp-config", #"{"mcpServers":{}}"#, "--strict-mcp-config", "--no-session-persistence"],
                                      cwd: NSHomeDirectory())
            guard s.ok, let j = primeiroObjetoJSON(s.out), var f = try? JSONDecoder().decode(Futebol.self, from: Data(j.utf8)) else { return }
            f.lidoEm = Date()
            futebol = f
            UserDefaults.standard.set(try? JSONEncoder().encode(f), forKey: chaveFutebol)
            if Estado.shared.fase == .parado { Estado.shared.falar(f.zoeira) }
        }
    }
}
