import Foundation
import Testing
import MotionModel
@testable import MotionEditing

/// Opening a project is one road, for Twine and for Thread's Twine clips.
@Suite struct ProjectOpeningTests {
    @Test func aSoundWithoutItsPlayBarGetsOne() throws {
        let sound = MediaAsset(kind: .audio, fileName: "s.wav", originalName: "s.wav", contentHash: "h", duration: 2.5, hasAudio: true)
        let layer = Layer(name: "Sound", content: .audio(AudioContent(mediaID: sound.id)), size: Size2(0, 0), position: .zero)
        let project = Project(layers: [layer], media: [sound])
        let opened = try ProjectOpening.project(from: ProjectFormat.encode(project))
        #expect(opened.actions.count == 1)
    }

    @Test func aFileOutsideThePackageIsNotRead() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "opening-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([1]).write(to: folder.appending(path: "in.png"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link.png"), withDestinationURL: URL(filePath: "/etc/hosts"))
        #expect(FileSafety.packageFile("in.png", in: folder) != nil)
        #expect(FileSafety.packageFile("link.png", in: folder) == nil)
        #expect(FileSafety.packageFile("../in.png", in: folder) == nil)
        #expect(FileSafety.packageFile("gone.png", in: folder) == nil)
    }
}
