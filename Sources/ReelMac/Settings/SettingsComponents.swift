import GuoDuoKit
import SwiftUI

// MARK: - 设置页小型控件

struct RMSegmented: View {
    let labels: [String]
    @Binding var index: Int
    var disabled: Bool = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                Button {
                    index = i
                } label: {
                    Text(L10n.t(label))
                        .font(.system(size: 12, weight: i == index ? .semibold : .regular))
                        .foregroundStyle(i == index ? Color.rmText : Color.rmSecondary)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(i == index ? Color.rmSurface : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: i == index ? Color.black.opacity(0.10) : .clear, radius: 2, y: 1)
                }
                .buttonStyle(.plain)
                .disabled(disabled)
            }
        }
        .padding(2)
        .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(disabled ? 0.55 : 1)
    }
}

struct RMIndexSlider: View {
    let labels: [String]
    @Binding var index: Int

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: Binding(
                get: { Double(max(0, min(index, max(0, labels.count - 1)))) },
                set: { index = Int(round($0)) }
            ), in: 0...Double(max(1, labels.count - 1)), step: 1)
            .frame(width: 150)
            .tint(Color.rmAccent)
            Text(L10n.t(labels[max(0, min(index, labels.count - 1))]))
                .font(.system(size: 12))
                .foregroundStyle(Color.rmSecondary)
                .frame(width: 46, alignment: .trailing)
        }
    }
}
