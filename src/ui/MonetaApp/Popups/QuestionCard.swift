import SwiftUI

struct QuestionCard: View {
    let question: PopupQuestion
    let low: Bool
    @State private var drag: CGFloat = 0

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            DesignSwitch(only: Popups.design)
            card
        }
        .offset(y: max(0, drag))
        .hotReload()
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(question.title)
                .font(.text(18, weight: 600))
                .foregroundStyle(Color.cardInk)
                .accessibilityAddTraits(.isHeader)
            if let message = question.message {
                Text(message).font(.row).foregroundStyle(Color.muted).padding(.top, 6)
            }
            buttons.padding(.top, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, question.choices.count > 1 ? 10 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: shape)
        .contentShape(shape)
        .shadow(color: .black.opacity(0.18), radius: 22, y: 14)
        .gesture(pull)
        .accessibilityElement(children: .contain)
    }

    private var shape: UnevenRoundedRectangle {
        let bottom: CGFloat = low && popups.keyboard == 0 ? 46 : 30
        return UnevenRoundedRectangle(topLeadingRadius: 30, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: 30, style: .continuous)
    }

    @ViewBuilder private var buttons: some View {
        if question.choices.count == 1 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    cancel(fill: Color.chipFill)
                    choices
                }
                stack
            }
        } else {
            stack
        }
    }

    private var stack: some View {
        VStack(spacing: 8) {
            choices
            cancel(fill: .clear)
        }
    }

    private var choices: some View {
        ForEach(question.choices) { choice in
            button(choice.title, ink: choice.destructive ? .nowLine : .cardInk, fill: choice.destructive ? Color.nowLine.opacity(0.1) : .chipFill) {
                popups.close(then: choice.run)
            }
        }
    }

    private func cancel(fill: Color) -> some View {
        button(question.cancel, ink: .chipInk, fill: fill) { popups.dismiss() }
    }

    private func button(_ title: String, ink: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.text(15, weight: 600))
                .foregroundStyle(ink)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(fill, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(PressStyle())
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { drag = $0.translation.height }
            .onEnded { value in
                if value.translation.height > 60 || value.predictedEndTranslation.height > 200 { return popups.dismiss() }
                withAnimation(.spring(duration: 0.35)) { drag = 0 }
            }
    }
}
