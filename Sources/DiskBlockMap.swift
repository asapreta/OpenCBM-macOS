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
                let pitchX = size.width / CGFloat(columns)
                let pitchY = size.height / CGFloat(columns)
                let gap = min(1.5, min(pitchX, pitchY) * 0.18)
                let height = pitchY - gap
                let width = min(pitchX - gap, height * 0.86)

                for block in 0..<D64.dataBlocks {
                    let rect = CGRect(
                        x: CGFloat(block % columns) * pitchX + (pitchX - width) / 2,
                        y: CGFloat(block / columns) * pitchY + gap / 2,
                        width: width, height: height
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
