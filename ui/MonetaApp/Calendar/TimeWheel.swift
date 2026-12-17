import SwiftUI

struct TimeWheel: View {
    private static let row: CGFloat = 34
    private static let height: CGFloat = 170

    @Binding var time: Date
    let surface: Color
    @State private var hour: Int?
    @State private var minute: Int?
    @State private var half: Int?

    var body: some View {
        GeometryReader { proxy in
            let third = proxy.size.width / 3
            HStack(spacing: 0) {
                column(12, selection: $hour) { "\($0 + 1)" }.frame(width: third * 1.1)
                column(12, selection: $minute) { String(format: "%02d", $0 * 5) }.frame(width: third)
                column(2, selection: $half, size: 18) { $0 == 0 ? "am" : "pm" }.frame(width: third * 0.9)
            }
        }
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.violetWash)
                .frame(height: Self.row)
                .padding(.horizontal, 8)
        }
        .background(surface, in: .rect(cornerRadius: 20, style: .continuous))
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .onAppear(perform: sync)
        .onChange(of: time) { sync() }
        .onChange(of: [hour, minute, half]) { apply() }
        .sensoryFeedback(.selection, trigger: [hour, minute, half])
        .hotReload()
    }

    private var shown: (hour: Int, minute: Int, half: Int) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return ((parts.hour! + 11) % 12, Int((Double(parts.minute!) / 5).rounded()) % 12, parts.hour! < 12 ? 0 : 1)
    }

    private func sync() {
        let now = shown
        if hour != now.hour { hour = now.hour }
        if minute != now.minute { minute = now.minute }
        if half != now.half { half = now.half }
    }

    private func apply() {
        guard let hour, let minute, let half else { return }
        let now = shown
        guard (hour, minute, half) != (now.hour, now.minute, now.half) else { return }
        time = Calendar.current.date(bySettingHour: (hour + 1) % 12 + half * 12, minute: minute * 5, second: 0, of: time)!
    }

    private func column(_ count: Int, selection: Binding<Int?>, size: CGFloat = 21, label: @escaping (Int) -> String) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    Text(label(index))
                        .font(.allo(size, weight: 600, digits: true))
                        .foregroundStyle(Color.cardInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.row)
                        .contentShape(.rect)
                        .onTapGesture { withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)) { selection.wrappedValue = index } }
                        .id(index)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.vertical, (Self.height - Self.row) / 2, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: selection, anchor: .center)
        .scrollIndicators(.hidden)
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.35),
                                   .init(color: .black, location: 0.65), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
        }
    }
}
