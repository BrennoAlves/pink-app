import SwiftUI

/// O Pink portado do pink.svg (viewBox 220 x 200). Cada parte é um Shape no espaço do SVG,
/// escalado pro tamanho da view, pra poder animar cabeça, olho, rabo e patinhas.
struct SVGShape: Shape {
    let desenho: @Sendable (inout Path) -> Void
    func path(in rect: CGRect) -> Path {
        var p = Path()
        desenho(&p)
        let s = min(rect.width / 220, rect.height / 200)
        let dx = rect.minX + (rect.width - 220 * s) / 2
        let dy = rect.minY + (rect.height - 200 * s) / 2
        return p.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: dx, ty: dy))
    }
}

extension Path {
    mutating func elipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) {
        addEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
    }
}

enum PinkPartes {
    static let rabo = SVGShape { p in
        p.move(to: .init(x: 62, y: 152))
        p.addCurve(to: .init(x: 34, y: 108), control1: .init(x: 18, y: 166), control2: .init(x: 6, y: 120))
        p.addCurve(to: .init(x: 46, y: 124), control1: .init(x: 52, y: 101), control2: .init(x: 60, y: 118))
    }
    static let corpo = SVGShape { $0.elipse(96, 140, 54, 40) }
    static let barriga = SVGShape { $0.elipse(86, 156, 40, 20) }
    static let pes = SVGShape { $0.elipse(70, 179, 13, 6); $0.elipse(122, 179, 13, 6) }
    static let orelhas = SVGShape { $0.elipse(112, 62, 14, 18); $0.elipse(137, 56, 14, 18) }
    static let orelhasDentro = SVGShape { $0.elipse(112, 64, 7, 11); $0.elipse(137, 58, 7, 11) }
    static let cabeca = SVGShape { $0.elipse(135, 92, 35, 29) }
    static let focinho = SVGShape { p in
        p.move(to: .init(x: 148, y: 77))
        p.addQuadCurve(to: .init(x: 195, y: 101), control: .init(x: 196, y: 91))
        p.addQuadCurve(to: .init(x: 148, y: 115), control: .init(x: 191, y: 113))
        p.closeSubpath()
    }
    static let nariz = SVGShape { $0.elipse(194, 100, 6.5, 6.5) }
    static let bochecha = SVGShape { $0.elipse(139, 101, 6, 6) }
    static let olho = SVGShape { $0.elipse(150, 86, 6.5, 6.5) }
    static let brilho = SVGShape { $0.elipse(152, 84, 2, 2) }
    static let olhoX = SVGShape { p in
        p.move(to: .init(x: 145, y: 81)); p.addLine(to: .init(x: 155, y: 91))
        p.move(to: .init(x: 155, y: 81)); p.addLine(to: .init(x: 145, y: 91))
    }
    static let sobrancelha = SVGShape { p in
        p.move(to: .init(x: 139, y: 73)); p.addLine(to: .init(x: 161, y: 81))
    }
    static let boca = SVGShape { p in
        p.move(to: .init(x: 154, y: 105))
        p.addQuadCurve(to: .init(x: 185, y: 107), control: .init(x: 169, y: 114))
    }
    static let dentes = SVGShape { p in
        p.move(to: .init(x: 162, y: 109)); p.addLine(to: .init(x: 164, y: 114)); p.addLine(to: .init(x: 167, y: 110))
        p.move(to: .init(x: 171, y: 110)); p.addLine(to: .init(x: 173, y: 115)); p.addLine(to: .init(x: 176, y: 110))
    }
    static let bigodes = SVGShape { p in
        p.move(to: .init(x: 184, y: 96)); p.addLine(to: .init(x: 206, y: 90))
        p.move(to: .init(x: 185, y: 101)); p.addLine(to: .init(x: 208, y: 102))
        p.move(to: .init(x: 184, y: 106)); p.addLine(to: .init(x: 204, y: 113))
    }
    static let patas = SVGShape { $0.elipse(150, 130, 8, 6); $0.elipse(162, 127, 8, 6) }
    static let pataEsq = SVGShape { $0.elipse(150, 130, 8, 6) }
    static let pataDir = SVGShape { $0.elipse(162, 127, 8, 6) }
}

/// Pose calculada a partir da fase e do tempo.
struct Pose {
    var cabecaGiro: Double = 0      // graus, em volta do pescoço
    var cabecaY: CGFloat = 0
    var rabo: Double = 0            // graus, em volta da base
    var pataEsqX: CGFloat = 0
    var pataDirX: CGFloat = 0
    var pulo: CGFloat = 0
    var respiro: CGFloat = 1
    var piscar: CGFloat = 1         // escala Y do olho
    var olhoX = false
    var tremor: CGFloat = 0

    static func para(_ fase: Fase, t: Double) -> Pose {
        var p = Pose()
        p.respiro = 1 + 0.015 * CGFloat(sin(t * 2.2))
        p.rabo = 6 * sin(t * 1.6)
        // pisca a cada ~3,7 s
        let ciclo = t.truncatingRemainder(dividingBy: 3.7)
        if ciclo < 0.12 { p.piscar = 0.1 }
        switch fase {
        case .parado:
            p.cabecaGiro = 2 * sin(t * 0.9)
        case .buscando, .pensando, .ata, .transcrevendo:
            // esfregando as patinhas, cabeça meio torta tramando
            let r = CGFloat(sin(t * 14))
            p.pataEsqX = 3 * r
            p.pataDirX = -3 * r
            p.cabecaGiro = -4 + 2 * sin(t * 1.3)
            p.rabo = 12 * sin(t * 3)
        case .gravando:
            // ouvindo, cabeça balançando
            p.cabecaGiro = 7 * sin(t * 4)
            p.cabecaY = 1.5 * CGFloat(sin(t * 8))
            p.rabo = 10 * sin(t * 2)
        case .sucesso:
            let s = abs(sin(t * 7))
            p.pulo = -14 * CGFloat(s)
            p.cabecaGiro = 5 * sin(t * 7)
            p.rabo = 20 * sin(t * 9)
        case .erro:
            p.olhoX = true
            p.piscar = 1
            p.tremor = 2.5 * CGFloat(sin(t * 50))
            p.cabecaGiro = -6
        }
        return p
    }
}

struct Escala {
    var tamanho: CGSize
    func ponto(_ x: CGFloat, _ y: CGFloat) -> UnitPoint {
        let s = min(tamanho.width / 220, tamanho.height / 200)
        let ox = (tamanho.width - 220 * s) / 2, oy = (tamanho.height - 200 * s) / 2
        return UnitPoint(x: (ox + x * s) / max(tamanho.width, 1), y: (oy + y * s) / max(tamanho.height, 1))
    }
}

struct PinkDesenho: View {
    var fase: Fase = .parado
    var animado = true
    /// Silhueta preta (pro ícone da barra de menu).
    var silhueta = false
    /// Olho fechado e respiração funda (cochilando).
    var dormindo = false
    /// Sobrancelha mais baixa e cabeça virada (emburrado).
    var bravo = false

    /// Só anima trabalhando (gravando, transcrevendo, montando) e quando quem usa diz que está visível.
    /// Parado é um desenho parado: não gasta nada.
    var body: some View {
        if animado && fase.ativo {
            // 30 quadros bastam pra respirar e piscar; o dobro só gasta bateria
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                corpo(ajustar(Pose.para(fase, t: ctx.date.timeIntervalSinceReferenceDate), t: ctx.date.timeIntervalSinceReferenceDate))
            }
        } else {
            corpo(ajustar(Pose.para(fase, t: 0.5), t: 0.5))
        }
    }

    private func ajustar(_ p0: Pose, t: Double) -> Pose {
        var p = p0
        if dormindo {
            p.piscar = 0.12
            p.respiro = 1 + 0.035 * CGFloat(sin(t * 1.1))
            p.cabecaGiro = 9
            p.cabecaY = 5
            p.rabo = 2 * sin(t * 0.8)
        }
        if bravo {
            p.cabecaGiro = -9
            p.rabo = 14 * sin(t * 6)
        }
        return p
    }

    private func cor(_ hex: UInt32, _ o: Double = 1) -> Color { silhueta ? .black : Color(hex: hex, opacity: o) }

    @ViewBuilder
    private func corpo(_ p: Pose) -> some View {
        GeometryReader { g in
            let s = min(g.size.width / 220, g.size.height / 200)
            let e = Escala(tamanho: g.size)
            ZStack {
                PinkPartes.rabo
                    .stroke(cor(0xf3a3b8), style: StrokeStyle(lineWidth: 8 * s, lineCap: .round))
                    .rotationEffect(.degrees(p.rabo), anchor: e.ponto(62, 152))
                PinkPartes.corpo.fill(cor(0xf7f3ef))
                    .scaleEffect(x: 1, y: p.respiro, anchor: e.ponto(96, 180))
                if !silhueta {
                    PinkPartes.barriga.fill(cor(0xe4dad3, 0.7))
                }
                PinkPartes.pes.fill(cor(0xf3a3b8))
                cabeca(p, s)
                    .rotationEffect(.degrees(p.cabecaGiro), anchor: e.ponto(128, 118))
                    .offset(y: p.cabecaY * s)
                PinkPartes.pataEsq.fill(cor(0xf3a3b8)).offset(x: p.pataEsqX * s)
                PinkPartes.pataDir.fill(cor(0xf3a3b8)).offset(x: p.pataDirX * s)
            }
            .offset(x: p.tremor * s, y: p.pulo * s)
        }
        .compositingGroup()
    }

    @ViewBuilder
    private func cabeca(_ p: Pose, _ s: CGFloat) -> some View {
        ZStack {
            PinkPartes.orelhas.fill(cor(0xfbf8f5))
            if !silhueta { PinkPartes.orelhasDentro.fill(cor(0xf7bccb)) }
            PinkPartes.cabeca.fill(cor(0xfbf8f5))
            PinkPartes.focinho.fill(cor(0xfbf8f5))
            PinkPartes.nariz.fill(cor(0xef6f93))
            if silhueta {
                // olho e sobrancelha vazados, pra silhueta ter cara
                PinkPartes.olho.fill(.black).blendMode(.destinationOut)
                PinkPartes.sobrancelha.stroke(.black, style: StrokeStyle(lineWidth: 4.5 * s, lineCap: .round)).blendMode(.destinationOut)
                PinkPartes.boca.stroke(.black, style: StrokeStyle(lineWidth: 3 * s, lineCap: .round)).blendMode(.destinationOut)
            } else {
                PinkPartes.bochecha.fill(Color(hex: 0xf7bccb, opacity: 0.7))
                if p.olhoX {
                    PinkPartes.olhoX.stroke(Color(hex: 0x3a2a30), style: StrokeStyle(lineWidth: 3 * s, lineCap: .round))
                } else {
                    ZStack {
                        PinkPartes.olho.fill(Color(hex: 0xe0233f))
                        PinkPartes.brilho.fill(.white)
                    }
                    .scaleEffect(x: 1, y: p.piscar, anchor: UnitPoint(x: 150.0 / 220, y: 86.0 / 200))
                }
                PinkPartes.sobrancelha.stroke(Color(hex: 0x3a2a30), style: StrokeStyle(lineWidth: 4.5 * s, lineCap: .round))
                PinkPartes.boca.stroke(Color(hex: 0x3a2a30), style: StrokeStyle(lineWidth: 3 * s, lineCap: .round))
                PinkPartes.dentes.fill(.white)
                PinkPartes.dentes.stroke(Color(hex: 0x3a2a30), style: StrokeStyle(lineWidth: 1.6 * s, lineJoin: .round))
                PinkPartes.bigodes.stroke(Color(hex: 0xcbbfb8), style: StrokeStyle(lineWidth: 1.4 * s, lineCap: .round))
            }
        }
        .compositingGroup()
    }
}

/// Renderiza o Pink numa imagem (ícone da barra e ícone do app).
@MainActor
enum PinkImagem {
    static func barra(altura: CGFloat = 18) -> NSImage {
        let largura = altura * 1.1
        let r = ImageRenderer(content: PinkDesenho(animado: false, silhueta: true).frame(width: largura, height: altura))
        r.scale = 2
        let img = r.nsImage ?? NSImage()
        img.isTemplate = true
        img.size = NSSize(width: largura, height: altura)
        return img
    }

    static func icone(_ lado: CGFloat = 1024) -> NSImage? {
        let v = ZStack {
            RoundedRectangle(cornerRadius: lado * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x2a282d), Color(hex: 0x161518)], startPoint: .top, endPoint: .bottom))
                .frame(width: lado * 0.82, height: lado * 0.82)
                .shadow(color: .black.opacity(0.35), radius: lado * 0.02, y: lado * 0.01)
            PinkDesenho(animado: false)
                .frame(width: lado * 0.66, height: lado * 0.6)
                .offset(x: -lado * 0.01, y: -lado * 0.01)
        }
        .frame(width: lado, height: lado)
        let r = ImageRenderer(content: v)
        r.scale = 1
        return r.nsImage
    }
}
