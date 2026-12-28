import Foundation

/// 새의 종류. 색만이 아니라 체형, 볏, 부리, 꼬리가 서로 다르다.
struct Species {
    enum Beak { case short, hooked, long, big, flat }
    enum Crest { case none, tuft, mohawk, ears, curl }
    enum Tail { case short, long, fan }

    var name: String
    var bodyRx, bodyRy, headR, headX, headLift: Double
    var beak: Beak
    var crest: Crest
    var tail: Tail
    var body, belly, wing, beakColor, accent: UInt32

    static let all: [Species] = [
        .init(name: "참새", bodyRx: 6, bodyRy: 4.6, headR: 3.9, headX: 14.5, headLift: 1.5, beak: .short, crest: .none, tail: .short,
              body: 0xB5794A, belly: 0xF3E3C8, wing: 0x7A4B2A, beakColor: 0x4A3B30, accent: 0x7A4B2A),
        .init(name: "앵무새", bodyRx: 5, bodyRy: 5.8, headR: 4.2, headX: 13.5, headLift: 2, beak: .hooked, crest: .mohawk, tail: .long,
              body: 0x43B86B, belly: 0xA8E27A, wing: 0x2A7FD1, beakColor: 0xF2B63C, accent: 0xE8483F),
        .init(name: "부엉이", bodyRx: 6.4, bodyRy: 6.2, headR: 5.4, headX: 12, headLift: 0, beak: .short, crest: .ears, tail: .short,
              body: 0x8C7BB5, belly: 0xE4DBF2, wing: 0x64548F, beakColor: 0xF2B63C, accent: 0x64548F),
        .init(name: "병아리", bodyRx: 5.6, bodyRy: 4.6, headR: 4.7, headX: 13, headLift: 1, beak: .short, crest: .curl, tail: .short,
              body: 0xFFD84D, belly: 0xFFF0A8, wing: 0xF0B429, beakColor: 0xF2802E, accent: 0xF0B429),
        .init(name: "펭귄", bodyRx: 5.4, bodyRy: 7, headR: 4.4, headX: 12.5, headLift: 0.5, beak: .short, crest: .none, tail: .short,
              body: 0x3A4A66, belly: 0xFFFFFF, wing: 0x26334A, beakColor: 0xF2A03C, accent: 0xF2C94C),
        .init(name: "홍관조", bodyRx: 5.6, bodyRy: 4.8, headR: 3.9, headX: 14, headLift: 2, beak: .short, crest: .tuft, tail: .long,
              body: 0xE0413A, belly: 0xF58C7A, wing: 0xA82A2A, beakColor: 0xF7A83B, accent: 0xE0413A),
        .init(name: "큰부리새", bodyRx: 5.2, bodyRy: 5.6, headR: 4, headX: 12.5, headLift: 2, beak: .big, crest: .none, tail: .short,
              body: 0x34343F, belly: 0xFFF3D6, wing: 0x1F1F28, beakColor: 0xF58A1F, accent: 0xD93A2B),
        .init(name: "벌새", bodyRx: 4.8, bodyRy: 3.9, headR: 3.4, headX: 13, headLift: 2, beak: .long, crest: .none, tail: .fan,
              body: 0x22B8A6, belly: 0xE9FBF5, wing: 0x8FE3DA, beakColor: 0x3B3B46, accent: 0xD94C8E),
        .init(name: "오리", bodyRx: 7, bodyRy: 4.4, headR: 3.8, headX: 15, headLift: 3, beak: .flat, crest: .none, tail: .short,
              body: 0xF7F7F2, belly: 0xE3E6E8, wing: 0xCBD2D8, beakColor: 0xF5A623, accent: 0xCBD2D8),
        .init(name: "공작", bodyRx: 5, bodyRy: 5, headR: 3.4, headX: 14.5, headLift: 3.5, beak: .short, crest: .mohawk, tail: .fan,
              body: 0x2C64C9, belly: 0x5D93EA, wing: 0x1D8F7A, beakColor: 0xE8D9B0, accent: 0x36C28E),
    ]

    /// 세션 ID로 종류를 고르되, 이미 화면에 있는 종류는 피한다.
    static func pick(for sessionId: String, avoiding used: Set<Int>) -> Int {
        let hash = sessionId.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        let start = Int(hash % UInt64(all.count))
        return (0..<all.count).map { (start + $0) % all.count }.first { !used.contains($0) } ?? start
    }
}

struct PixelGrid {
    static let width = 26, height = 24
    private(set) var cells = [UInt32?](repeating: nil, count: width * height)

    subscript(x: Int, y: Int) -> UInt32? {
        get { (0..<Self.width).contains(x) && (0..<Self.height).contains(y) ? cells[y * Self.width + x] : nil }
        set {
            guard (0..<Self.width).contains(x), (0..<Self.height).contains(y) else { return }
            cells[y * Self.width + x] = newValue
        }
    }

    mutating func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ color: UInt32, onlyInside: Bool = false) {
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                let dx = (Double(x) - cx) / rx, dy = (Double(y) - cy) / ry
                if dx * dx + dy * dy <= 1, !onlyInside || self[x, y] != nil { self[x, y] = color }
            }
        }
    }

    mutating func mirror() {
        let source = self
        for y in 0..<Self.height { for x in 0..<Self.width { self[x, y] = source[Self.width - 1 - x, y] } }
    }

    mutating func outline(_ color: UInt32) {
        let source = self
        for y in 0..<Self.height {
            for x in 0..<Self.width where source[x, y] == nil {
                if source[x - 1, y] != nil || source[x + 1, y] != nil || source[x, y - 1] != nil || source[x, y + 1] != nil {
                    self[x, y] = color
                }
            }
        }
    }
}

enum BirdArt {
    static let ink: UInt32 = 0x2B2430
    /// 몸과 발의 가운데. 부리와 z 표시 때문에 오른쪽이 비어 있어 칸 전체의 가운데와 다르다.
    /// 종류마다 다른 머리 꼭대기의 줄 번호
    static let headTops: [Int] = Species.all.map { species in
        let grid = draw(species, mood: .idle, frame: 1)
        return (0..<PixelGrid.height).first { y in (0..<PixelGrid.width).contains { grid[$0, y] != nil } } ?? 0
    }
    static func centerX(flipped: Bool) -> Int { flipped ? PixelGrid.width - 11 : 11 }

    /// `frame`은 약 0.15초마다, 달릴 때(`.working`)는 그 절반마다 1씩 늘어난다. 원래는 오른쪽을 보고, `flipped`면 왼쪽을 본다.
    static func draw(_ s: Species, mood: Mood, frame: Int, flipped: Bool = false) -> PixelGrid {
        var g = PixelGrid()
        let beat = (frame / 2) % 2 == 0, step = frame % 4
        var hop = 0.0, nod = 0.0, wingUp = false
        switch mood {
        case .working: hop = step % 2 == 0 ? 1 : 0; wingUp = step < 2 // 제자리 달리기
        case .done: hop = beat ? 2 : 0; wingUp = beat
        case .waiting: nod = (frame / 5) % 2 == 0 ? 0 : -1
        case .bye: wingUp = beat
        case .sleeping: nod = (frame / 8) % 2 == 0 ? 2 : 1
        case .idle: nod = (frame / 10) % 2 == 0 ? 0 : 1
        }

        let ground = 21.0
        let bx = 10.0, by = ground - s.bodyRy - hop
        let hx = s.headX + (mood == .working ? 1 : 0), hy = by - s.bodyRy - s.headLift + 1.5 + nod
        let left = Int(bx - s.bodyRx)

        switch s.tail {
        case .short:
            for i in 0..<3 { g[left - i, Int(by) - i] = s.wing; g[left - i, Int(by) - i + 1] = s.wing }
        case .long:
            for i in 0..<5 { g[left - i + 1, Int(by) + i] = s.wing; g[left - i + 1, Int(by) + i + 1] = s.accent }
        case .fan:
            g.ellipse(bx - s.bodyRx, by - 2, 4, 5.5, s.wing)
            for (dx, dy) in [(-2, -5), (-3, -2), (-2, 1)] { g[left + dx, Int(by) + dy] = s.accent }
        }

        g.ellipse(bx, by, s.bodyRx, s.bodyRy, s.body)
        g.ellipse(hx, hy, s.headR, s.headR, s.body)
        g.ellipse(bx + 2, by + 1.5, s.bodyRx * 0.65, s.bodyRy * 0.7, s.belly, onlyInside: true)

        let top = Int((hy - s.headR).rounded(.up)), cx = Int(hx)
        switch s.crest {
        case .none: break
        case .tuft:
            for i in 0..<4 { for x in 0..<(4 - i) { g[cx - 2 - i / 2 + x, top - i] = s.accent } }
        case .mohawk:
            for (dx, h) in [(-3, 1), (-1, 3), (1, 2)] { for i in 0..<h { g[cx + dx, top - i] = s.accent } }
        case .ears:
            for dx in [-4, 4] { for i in 0..<3 { g[cx + dx, top + 1 - i] = s.accent }; g[cx + dx - dx.signum(), top] = s.accent }
        case .curl:
            g[cx, top - 1] = s.accent; g[cx, top - 2] = s.accent; g[cx + 1, top - 3] = s.accent
        }

        let beakX = Int((hx + s.headR).rounded(.down)) + 1, beakY = Int(hy.rounded()) + 1
        func beak(_ points: [(Int, Int)], _ color: UInt32) { for (x, y) in points { g[beakX + x, beakY + y] = color } }
        switch s.beak {
        case .short: beak([(-1, 0), (0, 0), (1, 0), (-1, 1), (0, 1)], s.beakColor)
        case .hooked: beak([(-1, -1), (0, -1), (-1, 0), (0, 0), (1, 0), (1, 1), (0, 1)], s.beakColor)
        case .long: beak((-1...4).map { ($0, 0) }, s.beakColor)
        case .big:
            beak((-1...4).flatMap { [($0, -1), ($0, 0)] } + [(-1, 1), (0, 1), (1, 1)], s.beakColor)
            beak([(4, 0), (5, 0), (5, 1), (4, 1)], s.accent)
        case .flat: beak([(-1, 0), (0, 0), (1, 0), (2, 0), (-1, 1), (0, 1), (1, 1), (2, 1)], s.beakColor)
        }

        g.outline(ink)

        let wy = wingUp ? by - 2.5 : by + 0.5
        g.ellipse(bx - 2, wy, s.bodyRx * 0.5, s.bodyRy * (wingUp ? 0.6 : 0.42), s.wing)

        let legTop = Int((by + s.bodyRy).rounded()) + (mood == .sleeping ? 2 : 1)
        if mood == .working {
            // 다리를 벌려 뛰어오르고(0, 2) 모아서 딛기(1, 3)를 되풀이한다.
            let legs: [(Int, Int)] = switch step {
            case 0: [(8, 0), (7, 1), (6, 1), (12, 0), (13, 1), (14, 1)]
            case 1: [(10, 0), (10, 1), (11, 1), (8, 0), (7, 0)]
            case 2: [(8, 0), (7, 0), (6, 1), (12, 0), (13, 0), (14, 1)]
            default: [(11, 0), (11, 1), (12, 1), (9, 0), (8, 0)]
            }
            for (x, y) in legs { g[x, legTop + y] = s.beakColor }
        } else if mood != .sleeping {
            for x in [8, 12] { g[x, legTop] = s.beakColor; g[x, legTop + 1] = s.beakColor; g[x + 1, legTop + 1] = s.beakColor }
        }

        let ex = Int((hx + s.headR * 0.35).rounded()), ey = Int(hy.rounded()) - 1
        let closed = mood == .done || mood == .bye || mood == .sleeping
        // 감은 눈은 선으로만 그리고, 어두운 몸에서는 밝은 선을 쓴다.
        let brightness = (s.body >> 16 & 255) + (s.body >> 8 & 255) + (s.body & 255)
        let line: UInt32 = brightness < 330 ? 0xFFFFFF : ink
        if !closed { for x in -1...1 { for y in -1...1 { if g[ex + x, ey + y] != nil { g[ex + x, ey + y] = 0xFFFFFF } } } }
        switch mood {
        case .working: // 집중한 눈
            for x in -1...1 { g[ex + x, ey - 1] = ink }
            g[ex, ey] = ink; g[ex + 1, ey] = ink
        case .done, .bye: // 웃는 눈
            g[ex - 1, ey] = line; g[ex, ey - 1] = line; g[ex + 1, ey] = line
        case .sleeping:
            for x in -1...1 { g[ex + x, ey] = line }
            // 머리 위로 떠오르는 z. 뒤집은 새에서도 글자는 바로 보이도록 미리 뒤집어 둔다.
            // 어떤 배경에서도 대각선이 보이도록 둘레를 모두 어둡게 두른 뒤 흰 글자를 얹는다.
            let zx = 20, zy = 3 - (frame / 8) % 3
            let z = (0...4).flatMap { [($0, 0), (4 - $0, $0), ($0, 4)] }
            func put(_ x: Int, _ y: Int, _ color: UInt32) { g[flipped ? zx + 4 - x : zx + x, zy + y] = color }
            for (x, y) in z { for dx in -1...1 { for dy in -1...1 { put(x + dx, y + dy, ink) } } }
            for (x, y) in z { put(x, y, 0xFFFFFF) }
        case .waiting: // 동그랗게 뜬 눈
            for x in 0...1 { for y in -1...1 { g[ex + x, ey + y] = ink } }
            g[ex, ey - 1] = 0xFFFFFF
        case .idle:
            if frame % 24 == 0 { for x in -1...1 { g[ex + x, ey] = ink } } else { g[ex, ey] = ink; g[ex, ey + 1] = ink }
        }
        if flipped { g.mirror() }
        return g
    }
}
