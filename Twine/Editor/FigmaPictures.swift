import Foundation
import MotionImport

/// The pictures of a copy from Figma itself, downloaded from the links
/// Figma put in the copy. Figma's copy names its pictures but does not
/// carry them; each link is Figma's own, works without signing in, and
/// lasts some days after the copy (about twelve when this was written).
nonisolated enum FigmaPictures {
    /// The largest picture taken: past any real one, short of a download
    /// that would fill memory.
    static let maxBytes = 200 * 1024 * 1024

    /// Each link's picture, by Figma's hash; one that fails is left out.
    /// `progress` is told how many are done, out of how many, on the main
    /// actor.
    static func download(_ links: [String: URL], progress: @escaping @MainActor (Int, Int) -> Void) async -> [String: Data] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var out: [String: Data] = [:]
        let total = links.count
        await progress(0, total)
        await withTaskGroup(of: (String, Data?).self) { group in
            for (hash, url) in links where FigmaClipboard.isFigmaLink(url) {
                group.addTask {
                    guard let (data, response) = try? await session.data(from: url),
                          (response as? HTTPURLResponse)?.statusCode == 200, data.count <= maxBytes else { return (hash, nil) }
                    return (hash, data)
                }
            }
            var done = 0
            for await (hash, data) in group {
                done += 1
                if let data { out[hash] = data }
                await progress(done, total)
            }
        }
        return out
    }
}
