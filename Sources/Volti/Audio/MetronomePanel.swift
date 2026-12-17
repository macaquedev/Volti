import SwiftUI

enum UtilityPanelMetrics {
    static let size = CGSize(width: 320, height: 510)
    static let cornerRadius: CGFloat = 14
    static let margin: CGFloat = 14
}

struct MetronomePanel: View {
    @Environment(AudioToolsModel.self) private var audio

    var body: some View {
        @Bindable var audio = audio
        ZStack(alignment: .top) {
            switch audio.utility {
            case .metronome: MetronomeTab()
            case .pitch: PitchTab()
            case .tuner: TunerTab()
            }
            UtilityTabs(selection: $audio.utility)
                .padding(.top, 13)
        }
        .frame(width: UtilityPanelMetrics.size.width, height: UtilityPanelMetrics.size.height)
        .background(Theme.utility.background)
        .clipShape(RoundedRectangle(cornerRadius: UtilityPanelMetrics.cornerRadius, style: .continuous))
        .shadow(color: Theme.shadow.opacity(0.3), radius: 18, y: 6)
        .foregroundStyle(Theme.utility.text)
        .panelSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu.metronome.panel")
    }
}

private struct UtilityTabs: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var selection: AudioUtility

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AudioUtility.allCases) { utility in
                Button { selection = utility } label: {
                    Text(utility.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selection == utility ? Theme.utility.toggleOnText : Theme.utility.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(width: utility == .metronome ? 87 : utility == .pitch ? 48 : 52, height: 32)
                        .background(selection == utility ? Theme.utility.accent : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == utility ? .isSelected : [])
                .accessibilityIdentifier("menu.metronome.tab.\(utility.rawValue)")
            }
        }
        .padding(3)
        .background(Theme.utility.text.opacity(scheme == .dark ? 0.14 : 0.02), in: Capsule())
        .background(Theme.utility.background, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.utility.text.opacity(scheme == .dark ? 0.14 : 0.08), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu.metronome.tabs")
    }
}

// MARK: - Shared pieces

struct PanelSegmented<Value: Hashable & Identifiable>: View {
    let items: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    let identifier: (Value) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                Button { selection = item } label: {
                    Text(title(item))
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 27)
                        .background(selection == item ? Theme.utility.segmentSelection : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == item ? .isSelected : [])
                .accessibilityIdentifier(identifier(item))
            }
        }
        .padding(2)
        .background(Theme.utility.control, in: Capsule())
    }
}

struct PanelStepper: View {
    let canDecrement: Bool
    let canIncrement: Bool
    let identifier: String
    let change: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { change(-1) } label: {
                Image(systemName: "minus").frame(width: 46, height: 32).contentShape(Rectangle())
            }
            .disabled(!canDecrement)
            .accessibilityLabel("Decrease")
            .accessibilityIdentifier("\(identifier).decrement")
            Rectangle().fill(Theme.utility.divider).frame(width: 1, height: 18)
            Button { change(1) } label: {
                Image(systemName: "plus").frame(width: 46, height: 32).contentShape(Rectangle())
            }
            .disabled(!canIncrement)
            .accessibilityLabel("Increase")
            .accessibilityIdentifier("\(identifier).increment")
        }
        .font(.system(size: 16, weight: .medium))
        .buttonStyle(.plain)
        .foregroundStyle(Theme.utility.text)
        .background(Theme.utility.control, in: Capsule())
    }
}

struct PolarPoint {
    static func point(centre: CGPoint, radius: CGFloat, degrees: Double) -> CGPoint {
        let radians = degrees * .pi / 180
        return CGPoint(x: centre.x + radius * sin(radians), y: centre.y - radius * cos(radians))
    }

    static func degrees(from centre: CGPoint, to point: CGPoint) -> Double {
        atan2(point.x - centre.x, centre.y - point.y) * 180 / .pi
    }
}
