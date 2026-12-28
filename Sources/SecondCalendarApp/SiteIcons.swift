import CalendarCore
import CoreGraphics
import Foundation

/// The icons of the websites that people give their own subscriptions, kept as small pictures next to the subscriptions file.
@MainActor
final class SiteIcons: ObservableObject {
    static let shared = SiteIcons(folder: AppConfig.dataFolder?.appendingPathComponent("icons", isDirectory: true))

    enum State { case unknown, loading, ready, failed }

    @Published private var states: [String: State] = [:]
    private var pictures: [String: CGImage] = [:]
    /// Already looked for on disk.
    private var missing: Set<String> = []
    private let folder: URL?

    init(folder: URL?) { self.folder = folder }

    private func file(_ name: String) -> URL? { folder?.appendingPathComponent(name + ".png") }

    func picture(_ site: Website) -> CGImage? {
        let name = site.fileName
        if let known = pictures[name] { return known }
        guard !missing.contains(name) else { return nil }
        guard let file = file(name), let kept = SiteIcon.image(at: file) else {
            missing.insert(name)
            return nil
        }
        pictures[name] = kept
        return kept
    }

    func state(_ site: Website) -> State {
        picture(site) != nil ? .ready : states[site.fileName] ?? .unknown
    }

    /// Gets the icon if it isn't here or on its way. A site that had none is only asked `again` on request.
    func load(_ site: Website, again: Bool = false) {
        let name = site.fileName
        if let known = picture(site) { return keep(known, name) }
        guard states[name] != .loading, again || states[name] != .failed else { return }
        states[name] = .loading
        Task {
            let picture = await SiteIcon.fetch(site)
            if let picture {
                pictures[name] = picture
                keep(picture, name)
            }
            states[name] = picture == nil ? .failed : .ready
        }
    }

    private func keep(_ picture: CGImage, _ name: String) {
        guard let folder, let file = file(name), !FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? SiteIcon.png(picture)?.write(to: file, options: .atomic)
    }

    /// Deletes the files that none of these sites needs.
    func tidy(keeping sites: [Website]) {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let needed = Set(sites.map(\.fileName))
        for file in files where file.pathExtension == "png" && !needed.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
