import Foundation
import Testing
@testable import MotionModel

@Suite struct TextFeaturesTests {
    private func project(_ text: TextContent) -> Project {
        Project(layers: [Layer(name: "Label", content: .text(text), size: Size2(100, 40), position: Vec2(0, 0))])
    }

    private func text(of project: Project) -> TextContent? {
        if case .text(let t) = project.layers.first?.content { return t }
        return nil
    }

    @Test func featuresSurviveSavingAndOpening() throws {
        var t = TextContent(text: "fi 0")
        t.setFeature("ss01", 1)
        t.setFeature("liga", 0)
        let back = try ProjectFormat.decode(try ProjectFormat.encode(project(t)))
        #expect(text(of: back)?.features == ["ss01": 1, "liga": 0])
        #expect(text(of: back)?.feature("liga") == 0)
        #expect(text(of: back)?.feature("calt") == 1)
        #expect(text(of: back)?.feature("ss02") == 0)
    }

    @Test func noFeaturesAreLeftOutOfTheFile() throws {
        var t = TextContent(text: "Hi")
        t.setFeature("ss01", 1)
        t.setFeature("ss01", 0)
        #expect(t.features == nil)
        let json = String(decoding: try ProjectFormat.encode(project(t)), as: UTF8.self)
        #expect(!json.contains("features"))
        #expect(text(of: try ProjectFormat.decode(Data(json.utf8)))?.features == nil)
    }

    @Test func aFeatureTurnsOffTheOnesItExcludes() {
        var t = TextContent(text: "2026")
        t.setFeature("onum", 1)
        t.setFeature("lnum", 1)
        #expect(t.features == ["lnum": 1])
        t.setFeature("sups", 1)
        t.setFeature("subs", 1)
        #expect(t.features == ["lnum": 1, "subs": 1])
        // Turning one off leaves the others alone.
        t.setFeature("subs", 0)
        #expect(t.features == ["lnum": 1])
    }

    /// A font kerns on its own, so only turning it off is kept.
    @Test func kerningIsOnUntilItIsTurnedOff() {
        var t = TextContent(text: "AV")
        #expect(t.feature("kern") == 1)
        t.setFeature("kern", 0)
        #expect(t.features == ["kern": 0])
        t.setFeature("kern", 1)
        #expect(t.features == nil)
    }

    @Test func aDamagedFileKeepsOnlyRealFeatures() throws {
        var t = TextContent(text: "Hi")
        t.features = ["ss01": 1, "not a tag": 1, "": 1, "cv02": 5_000, "liga": -3]
        let back = try ProjectFormat.decode(try ProjectFormat.encode(project(t)))
        #expect(text(of: back)?.features == ["ss01": 1, "cv02": TextFeatures.values.upperBound, "liga": 0])
        #expect(TextFeatures.isTag("ss01"))
        #expect(TextFeatures.isTag("cv 1") == true)
        #expect(!TextFeatures.isTag("ss1"))
        #expect(!TextFeatures.isTag("ssé1"))
    }
}
