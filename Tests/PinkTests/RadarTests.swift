import XCTest
@testable import Pink

final class RadarTests: XCTestCase {
    func data(_ s: String) -> Date {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current
        return f.date(from: s)!
    }

    func testLeAniversarioEmVariosJeitos() {
        XCTAssertTrue(Radar.lerAniversario("- 2026-11-25 · aniversário em 28/11 (WhatsApp)")! == (28, 11))
        XCTAssertTrue(Radar.lerAniversario("Faz Aniversário dia 3/1, adora bolo")! == (3, 1))
        XCTAssertNil(Radar.lerAniversario("aniversário da empresa foi ótimo"))
        XCTAssertNil(Radar.lerAniversario("aniversário em 45/13"))
    }

    func testDiasAteViraOAno() {
        XCTAssertEqual(Radar.diasAte(dia: 25, mes: 11, hoje: data("2026-11-25")), 0)
        XCTAssertEqual(Radar.diasAte(dia: 28, mes: 11, hoje: data("2026-11-25")), 3)
        XCTAssertEqual(Radar.diasAte(dia: 2, mes: 1, hoje: data("2026-12-30")), 3)
    }

    func testAniversariosDoCofre() throws {
        let cofre = cofreTemporario()
        let pessoas = cofre + "/Pessoas/Provisórias"
        try FileManager.default.createDirectory(atPath: pessoas, withIntermediateDirectories: true)
        try "# Marina\n## Histórico\n- 2026-11-25 · aniversário em 27/11 (WhatsApp)\n".write(toFile: cofre + "/Pessoas/Marina Duarte.md", atomically: true, encoding: .utf8)
        try "# Zé\n- aniversário em 20/12\n".write(toFile: pessoas + "/José Carlos.md", atomically: true, encoding: .utf8)
        try "# Otávio\nsem data\n".write(toFile: cofre + "/Pessoas/Otávio.md", atomically: true, encoding: .utf8)
        let a = Radar.aniversarios(noCofre: cofre, dias: 7, hoje: data("2026-11-25"))
        XCTAssertEqual(a.map(\.nome), ["Marina Duarte"])
        XCTAssertEqual(a.first?.faltam, 2)
        XCTAssertEqual(a.first?.quando, "27/11, em 2 dias")
    }
}
