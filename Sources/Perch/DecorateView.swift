import AppKit
import SwiftUI

/// 캐릭터 한 마리의 그림
struct Portrait: View {
    let species: Species
    var pixel: CGFloat = 2
    var flipped = false

    var body: some View {
        Canvas { context, _ in
            let grid = BirdArt.draw(species, mood: .idle, frame: 1, flipped: flipped), shift = PixelGrid.width / 2 - BirdArt.centerX(flipped: flipped)
            for y in 0..<PixelGrid.height {
                for x in 0..<PixelGrid.width {
                    guard let c = grid[x, y] else { continue }
                    context.fill(Path(CGRect(x: CGFloat(x + shift) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel)),
                                 with: .color(red: Double(c >> 16 & 255) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255))
                }
            }
        }
        .frame(width: CGFloat(PixelGrid.width) * pixel, height: CGFloat(PixelGrid.height) * pixel)
    }
}

/// 새 한 마리의 모습, 크기, 이름을 바꾼다. 고르는 즉시 적용된다.
struct DecorateView: View {
    @ObservedObject var bird: Bird
    /// 다른 새들이 쓰고 있는 모습
    let used: Set<Int>

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 8), count: 5), spacing: 8) {
                ForEach(Species.all.indices, id: \.self) { choice($0) }
            }
            Form {
                TextField("이름", text: Binding(get: { bird.record.name ?? "" }, set: { text in bird.edit { $0.name = text.isEmpty ? nil : text } }),
                          prompt: Text(bird.record.folderName))
                Picker("크기", selection: Binding(get: { bird.record.look.pixel }, set: { pixel in bird.edit { $0.pixel = pixel } })) {
                    Text("작게").tag(2.0)
                    Text("보통").tag(3.0)
                    Text("크게").tag(4.0)
                    Text("아주 크게").tag(5.0)
                }
                .pickerStyle(.segmented)
                Picker("방향", selection: Binding(get: { bird.record.look.flipped }, set: { flipped in bird.edit { $0.flipped = flipped } })) {
                    Text("← 왼쪽").tag(true)
                    Text("오른쪽 →").tag(false)
                }
                .pickerStyle(.segmented)
                Picker("이름표", selection: Binding(get: { bird.record.look.label }, set: { label in bird.edit { $0.label = label } })) {
                    Text("마우스를 올릴 때").tag(Display.hover)
                    Text("아래에 항상").tag(Display.always)
                    Text("숨기기").tag(Display.never)
                }
                .pickerStyle(.segmented)
                Picker("작업 상태", selection: Binding(get: { bird.record.look.status }, set: { status in bird.edit { $0.status = status } })) {
                    Text("마우스를 올릴 때").tag(Display.hover)
                    Text("작업 중엔 항상").tag(Display.always)
                    Text("숨기기").tag(Display.never)
                }
                .pickerStyle(.segmented)
                .help("완료와 대답이 필요하다는 말풍선은 이 설정과 상관없이 떠요.")
            }
        }
        .padding(18)
        .frame(width: 448)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func choice(_ index: Int) -> some View {
        let picked = bird.record.species == index
        return Button { bird.edit { $0.species = index } } label: {
            VStack(spacing: 3) {
                Portrait(species: Species.all[index], flipped: bird.record.look.flipped)
                Text(Species.all[index].name).font(.caption)
                Text(used.contains(index) ? "사용 중" : " ").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 76).padding(.vertical, 6)
            .background(picked ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay { if picked { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .help(used.contains(index) ? "다른 새가 쓰고 있는 모습이에요. 골라도 괜찮아요." : Species.all[index].name)
    }
}

final class DecorateWindow: NSWindow {
    let bird: Bird

    init(bird: Bird, used: Set<Int>) {
        self.bird = bird
        super.init(contentRect: NSRect(x: 0, y: 0, width: 448, height: 380), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        title = "꾸미기"
        isReleasedWhenClosed = false
        let view = NSHostingView(rootView: DecorateView(bird: bird, used: used))
        contentView = view
        setContentSize(view.fittingSize)
        center()
    }

    override func cancelOperation(_ sender: Any?) { close() }
}
