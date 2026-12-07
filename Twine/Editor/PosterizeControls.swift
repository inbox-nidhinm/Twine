import SwiftUI
import MotionModel
import Theme

/// Posterize Time's row in the Effects section: the rate, from the ones that
/// step evenly on the composition's frames, or typed under Custom, as the
/// composition's own frame rate is.
struct PosterizeRows<Eye: View>: View {
    let posterize: PosterizeTime
    /// The composition's frame rate, which the even rates divide.
    let frameRate: FrameRate
    let set: (Double) -> Void
    @ViewBuilder var eye: () -> Eye

    @State private var custom = false

    private var even: [Double] { PosterizeTime.evenRates(for: frameRate) }
    private var isEven: Bool { even.contains { abs($0 - posterize.rate) < 1e-6 } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            MenuField(value: custom ? "Custom" : "\(PosterizeTime.label(posterize.rate)) fps", entries: entries,
                      height: Theme.control)
                .help("How many times a second the layer moves. Each of these holds every pose for the same number of the project's frames.")
                .rowButton(eye)
            if custom || !isEven {
                UnitField(unit: "Custom", value: posterize.rate, decimals: 3, suffix: "fps",
                          accepts: { PosterizeTime.rates.contains($0) }) { v in
                    set(v)
                }
                .help("Frames a second, from 1 to 120. A rate that does not divide the project's holds some poses a frame longer than others.")
            }
        }
    }

    private func entries() -> [MenuEntry] {
        var entries = even.map { rate in
            MenuEntry.item("\(PosterizeTime.label(rate)) fps", checked: !custom && abs(rate - posterize.rate) < 1e-6) {
                custom = false
                set(rate)
            }
        }
        entries.append(.separator)
        entries.append(.item("Custom", checked: custom || !isEven) { custom = true })
        return entries
    }
}
