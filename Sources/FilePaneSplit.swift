import AppKit
import SwiftUI

struct FilePaneSplit<Leading: View, Trailing: View>: View {
    @State private var fraction: CGFloat = 0.5
    @GestureState private var translation: CGFloat = 0
    @State private var hovering = false

    private let dividerWidth: CGFloat = 19
    private let minimumPane: CGFloat = 300
    private let leading: Leading
    private let trailing: Trailing

    init(@ViewBuilder content: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        leading = content()
        self.trailing = trailing()
    }

    var body: some View {
        GeometryReader { geometry in
            let available = max(0, geometry.size.width - dividerWidth)
            let baseWidth = clamped(available * fraction, in: available)
            let width = clamped(baseWidth + translation, in: available)
            HStack(spacing: 0) {
                leading.frame(width: width, height: geometry.size.height, alignment: .topLeading)
                divider
                    .frame(width: dividerWidth, height: geometry.size.height)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .updating($translation) { value, offset, _ in offset = value.translation.width }
                            .onEnded { value in
                                resize(to: baseWidth + value.translation.width, in: available)
                            }
                    )
                    .accessibilityLabel("Resize file panes")
                    .accessibilityHint("Drag sideways to resize the Mac and Commodore panes.")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: resize(to: baseWidth + 24, in: available)
                        case .decrement: resize(to: baseWidth - 24, in: available)
                        @unknown default: break
                        }
                    }
                trailing.frame(width: available - width, height: geometry.size.height, alignment: .topLeading)
            }
        }
    }

    private var divider: some View {
        ZStack {
            Capsule()
                .fill(Color.secondary.opacity(0.30))
                .frame(width: 1)
                .padding(.vertical, 6)
            Capsule()
                .fill(hovering || translation != 0
                      ? Color.accentColor.opacity(0.34) : Color.secondary.opacity(0.20))
                .frame(width: 11, height: 32)
            Image(systemName: "ellipsis")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(90))
                .foregroundStyle(.primary.opacity(0.72))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
        }
    }

    private func clamped(_ width: CGFloat, in available: CGFloat) -> CGFloat {
        let minimum = min(minimumPane, available / 2)
        return min(max(minimum, width), available - minimum)
    }

    private func resize(to width: CGFloat, in available: CGFloat) {
        guard available > 0 else { return }
        fraction = clamped(width, in: available) / available
    }
}
