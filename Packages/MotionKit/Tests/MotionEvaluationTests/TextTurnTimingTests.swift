import Foundation
import Testing
import MotionModel
@testable import MotionEvaluation

/// Letters whose turns fall exactly on a frame show on that frame, however
/// the times that say so round.
@Suite struct TextTurnTimingTests {
    private let id = UUID()

    private func bar(_ kind: PresetKind, _ order: TextOrder = .forward, start: Double, duration: Double) -> Action {
        var settings = PresetRecipe.defaults(kind)
        settings.unit = .letters
        settings.order = order
        return Action(target: id, start: start, duration: duration, spec: .preset(settings))
    }

    private func shown(_ actions: [Action], _ count: Int, at time: Double) -> [Bool] {
        ActionTracks(actions).textAnimation(of: id, at: time)?.states(count: count, at: time).map { $0.opacity > 0.5 } ?? []
    }

    /// The two bars seen late in an exported video at 30 frames a second.
    @Test func theLettersSeenLateAreOnTime() {
        let rate = FrameRate.fps30
        let at = bar(.typewriterIn, start: 0.8, duration: rate.time(ofFrame: 1))
        #expect(shown([at], 2, at: rate.time(ofFrame: 23)) == [false, false])
        #expect(shown([at], 2, at: rate.time(ofFrame: 24)) == [true, false])
        #expect(shown([at], 2, at: rate.time(ofFrame: 25)) == [true, true])
        let name = bar(.typewriterIn, start: rate.time(ofFrame: 38), duration: rate.time(ofFrame: 6))
        let counts = (37...45).map { frame in shown([name], 7, at: rate.time(ofFrame: frame)).filter { $0 }.count }
        #expect(counts == [0, 1, 2, 3, 4, 5, 6, 7, 7])
    }

    @Test(arguments: [FrameRate.fps24, .fps25, .fps29_97, .fps30, .fps60], [TextOrder.forward, .backward])
    func aTypewritersLettersTurnOnTheirFrames(rate: FrameRate, order: TextOrder) {
        var wrong: [String] = []
        for start in stride(from: 0, through: 300, by: 7) {
            for count in [2, 3, 7, 12] {
                for step in 1...3 {
                    let length = (count - 1) * step
                    for kind in [PresetKind.typewriterIn, .typewriterOut] {
                        let action = bar(kind, order, start: rate.time(ofFrame: start), duration: rate.time(ofFrame: length))
                        for frame in max(start - 1, 0)...(start + length + 1) {
                            let expected = (0..<count).map { i in
                                let turned = frame >= start + (order == .forward ? i : count - 1 - i) * step
                                return turned == (kind == .typewriterIn)
                            }
                            if shown([action], count, at: rate.time(ofFrame: frame)) != expected {
                                wrong.append("\(kind) \(count) letters every \(step) from \(start), frame \(frame)")
                            }
                        }
                    }
                }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count) late, first \(wrong.first ?? "")")
    }

    /// A Colour Roll's letters come on, or go, at once too: the last rolls
    /// for two turns, so a bar of a turn more than its letters has each on
    /// a frame.
    @Test func aColourRollsLettersTurnOnTheirFrames() {
        let rate = FrameRate.fps30, count = 7
        var wrong: [String] = []
        for start in 0...200 {
            let coming = bar(.colorRollIn, start: rate.time(ofFrame: start), duration: rate.time(ofFrame: count + 1))
            let going = bar(.colorRollOut, start: rate.time(ofFrame: start), duration: rate.time(ofFrame: count + 1))
            for frame in start...(start + count + 1) {
                let time = rate.time(ofFrame: frame)
                if shown([coming], count, at: time) != (0..<count).map({ frame >= start + $0 }) { wrong.append("in \(start) \(frame)") }
                if shown([going], count, at: time) != (0..<count).map({ frame < start + $0 + 2 }) { wrong.append("out \(start) \(frame)") }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count) late, first \(wrong.first ?? "")")
    }

    /// An Out placed where the In ends takes over on that frame, though the
    /// sum of the In's start and length rounds past it.
    @Test func anOutTakesOverWhereTheInEnds() {
        let rate = FrameRate.fps30
        let late = (0...300).filter { start in
            let into = bar(.typewriterIn, start: rate.time(ofFrame: start), duration: rate.time(ofFrame: 6))
            let out = bar(.typewriterOut, start: into.end, duration: rate.time(ofFrame: 6))
            return shown([into, out], 7, at: rate.time(ofFrame: start + 6)) != [false] + Array(repeating: true, count: 6)
        }
        #expect(late.isEmpty)
    }
}
