import SwiftUI

struct DiskBlockMap: View {
    enum Mode {
        case read, write, format

        var label: String {
            switch self {
            case .read: return "DISK READ"
            case .write: return "DISK WRITE"
            case .format: return "DISK FORMAT"
            }
        }

        var completed: Color {
            switch self {
            case .read: return Color(red: 0.42, green: 0.82, blue: 0.80)
            case .write: return Color(red: 0.94, green: 0.91, blue: 0.45)
            case .format: return Color(red: 0.92, green: 0.94, blue: 1)
            }
        }
    }

    let mode: Mode
    let processed: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(mode.label).fontWeight(.semibold)
                Spacer()
                Text("\(processed) / \(D64.dataBlocks)").monospacedDigit()
            }
            Canvas { context, size in
                let columns = 26
                let side = min(size.width / CGFloat(columns), size.height / (CGFloat(columns) * 1.22))
                let cellHeight = side * 1.22
                let gap = min(1.5, side * 0.21)
                let originX = (size.width - CGFloat(columns) * side) / 2
                let originY = (size.height - CGFloat(columns) * cellHeight) / 2
                for block in 0..<D64.dataBlocks {
                    let rect = CGRect(
                        x: originX + CGFloat(block % columns) * side + gap / 2,
                        y: originY + CGFloat(block / columns) * cellHeight + gap / 2,
                        width: side - gap, height: cellHeight - gap
                    )
                    let color: Color = block < processed ? mode.completed
                        : (block == processed && processed > 0 ? .white : Color(red: 0.34, green: 0.35, blue: 0.76))
                    context.fill(Path(rect), with: .color(color))
                }
            }
            .accessibilityHidden(true)
        }
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(Color(red: 0.78, green: 0.92, blue: 1))
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.17, green: 0.16, blue: 0.49))
        .accessibilityElement(children: .combine)
    }
}
