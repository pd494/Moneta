import SwiftUI

struct Card<Header: View, Rows: View, Actions: View, Page: View>: View {
    private static var typing: Animation { .spring(duration: 0.344, bounce: 0) }
    private static var settle: Animation { .spring(duration: 0.35) }
    private static var panelSettle: Duration { .milliseconds(350) }
    private static var side: CGFloat { 8 }
    private static var shortest: CGFloat { 420 }
    private static var tallRise: Animation { .timingCurve(0.32, 0.72, 0, 1, duration: 0.32) }

    var tall = false
    let closing: Bool
    let paged: Bool
    let target: String?
    let pageHeight: CGFloat
    let leave: (_ save: Bool) -> Void
    let left: () -> Void
    @ViewBuilder let header: Header
    @ViewBuilder let rows: Rows
    @ViewBuilder let actions: Actions
    @ViewBuilder let page: (_ footer: CGFloat) -> Page

    @State private var shown = false
    @State private var drag: CGFloat = 0
    @State private var space = CGSize.zero
    @State private var keyboard: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var rowsHeight: CGFloat = 0
    @State private var actionsHeight: CGFloat = 0
    @State private var below = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            Dim(shown: shown, hole: false) { leave(true) }.ignoresSafeArea()
            sheet
                .padding(.horizontal, Self.side)
                .padding(.bottom, lift)
                .offset(y: max(0, drag) + entrance)
                .opacity(shown || !reduceMotion ? 1 : 0)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(!closing)
        .onGeometryChange(for: CGSize.self, of: \.size) { space = $0 }
        .ignoresSafeArea(.all, edges: .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification), perform: followKeyboard)
        .onAppear { withAnimation(motion) { shown = true } }
        .onChange(of: closing) { _, closing in if closing { dismiss() } }
        .hotReload()
    }

    private var motion: Animation { reduceMotion ? .easeOut(duration: 0.25) : tall ? Self.tallRise : EventEditor.rise }
    private var entrance: CGFloat { shown || reduceMotion ? 0 : max(height, Self.shortest) + lift + 20 }
    private var lift: CGFloat { keyboard > 0 ? keyboard + Self.side : 6 }
    private var room: CGFloat { space.height > 0 ? space.height - lift - Self.side : .infinity }
    private var footer: CGFloat { keyboard > 0 ? 10 : 22 }
    private var content: CGFloat { headerHeight + rowsHeight + actionsHeight }
    private var height: CGFloat {
        if tall, space.height > 0 { return room }
        return min(paged && pageHeight > 0 ? SlidingPage<EmptyView, EmptyView>.header + pageHeight + footer : content, room)
    }

    private var sheet: some View {
        ZStack(alignment: .top) {
            main
                .offset(x: !paged || reduceMotion ? 0 : -90)
                .accessibilityHidden(paged)
            if paged {
                page(footer)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(1)
                if tall {
                    grabber
                        .frame(height: 24, alignment: .top)
                        .contentShape(.rect)
                        .gesture(pull)
                        .zIndex(2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: height, alignment: .top)
        .background(Color.card, in: shape)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.18), radius: 22, y: 14)
    }

    private var shape: UnevenRoundedRectangle {
        let bottom: CGFloat = keyboard > 0 ? 30 : 50
        return UnevenRoundedRectangle(topLeadingRadius: 30, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: 30, style: .continuous)
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { rows }
                        .padding(.horizontal, 12)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { tall in
                            withAnimation(rowsHeight > 0 ? .snappy(duration: 0.22) : nil) { rowsHeight = tall }
                        }
                }
                .tracksMoreBelow($below)
                .overlay(alignment: .bottom) { BottomFade(visible: below && content > room + 1) }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .task(id: target) {
                    guard let target else { return }
                    try? await Task.sleep(for: Self.panelSettle)
                    if !Task.isCancelled { withAnimation(.snappy(duration: 0.22)) { proxy.scrollTo(target) } }
                }
                .onChange(of: rowsHeight) { if let target { proxy.scrollTo(target) } }
            }
            actions
                .padding(.horizontal, 12)
                .padding(.bottom, footer)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { actionsHeight = $0 }
        }
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 0) {
            grabber
            header
                .padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
        .background { Color.clear.contentShape(.rect).onTapGesture(perform: dropKeyboard) }
        .contentShape(.rect)
        .gesture(pull)
        .accessibilityElement(children: .contain)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { headerHeight = $0 }
    }

    private var grabber: some View {
        Capsule()
            .fill(Color.grabber)
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .accessibilityHidden(true)
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { drag = $0.translation.height }
            .onEnded { value in
                if value.translation.height > 90 || value.predictedEndTranslation.height > 240 { return leave(false) }
                withAnimation(Self.settle) { drag = 0 }
            }
    }

    private func followKeyboard(_ note: Notification) {
        guard !closing || reduceMotion, let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let height = max(0, UIScreen.main.bounds.height - end.minY)
        withAnimation(duration > 0 ? Self.typing : nil) { keyboard = height > 0 ? max(keyboard, height) : 0 }
    }

    private func dropKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func dismiss() {
        let leaving = keyboard > 0 && !reduceMotion ? Self.typing : motion
        dropKeyboard()
        withAnimation(leaving) { shown = false } completion: { left() }
    }
}
