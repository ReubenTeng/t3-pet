#if DEBUG
import AppKit
import SwiftUI
import T3PetCore

@MainActor
enum PreviewRenderer {
    private enum RenderError: Error {
        case missingPets, noImage(String)
    }

    static func write(snapshot: PetSnapshot, to directory: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let builtIn = Bundle.module.resourceURL?.appending(path: "Pets")
        guard let builtIn else { throw RenderError.missingPets }
        let library = PetLibrary(builtInDir: builtIn, userDir: directory.appending(path: ".unused-preview-pets"))
        let pets = library.reload().pets
        guard !pets.isEmpty else { throw RenderError.missingPets }
        let stateName = PetClipKey.for(snapshot.petState).rawValue
        for pet in pets {
            let size = pet.manifest.size ?? [96, 84]
            let scale = (pet.manifest.scale ?? 1) * 2
            let view = PetView(frame: CGRect(x: 0, y: 0, width: size[0] * scale, height: size[1] * scale))
            view.setPet(pet)
            view.setState(snapshot.petState, needsInputCount: snapshot.needsInputCount, warning: false)
            view.setRunning(true)
            defer { view.setRunning(false) }
            let name = "\(pet.manifest.id)-\(stateName)"
            view.layoutSubtreeIfNeeded()
            guard let layer = view.layer,
                  let bitmap = CGContext(data: nil, width: Int(view.bounds.width), height: Int(view.bounds.height),
                                         bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw RenderError.noImage(name) }
            layer.render(in: bitmap)
            guard let image = bitmap.makeImage() else { throw RenderError.noImage(name) }
            try save(NSBitmapImageRep(cgImage: image), name: name, to: directory)
        }

        let now = Date.now
        let limits: [Provider: LimitStatus] = [
            .claude: .ok([
                LimitWindow(name: "5-hour", usedPercent: 68, resetsAt: now + 7200),
                LimitWindow(name: "Weekly", usedPercent: 94, resetsAt: now + 172800),
                LimitWindow(name: "Weekly (Opus)", usedPercent: 12, resetsAt: now + 172800),
            ], asOf: now),
            .codex: .noData("No limits in session logs"),
        ]
        let usage = [spend(.claude, today: 4.10, week: 19.32), spend(.codex, today: 1.20, week: 6.52),
                     spend(.antigravity, today: 0, week: 60.08)]
        let ranked = zip(snapshot.threads, [3.41, 2.44, 1.20]).map { thread, usd in
            RankedThreadSpend(id: thread.id, title: thread.title, projectName: thread.projectName, usd: usd)
        }
        let costs = Dictionary(uniqueKeysWithValues: ranked.map { ($0.id, $0.usd + 1) })
        let context = Dictionary(uniqueKeysWithValues: snapshot.threads.map { ($0.id, 85) })
        let tray = TrayView(snapshot: snapshot, usage: usage, limits: limits, usageUnavailable: false,
                            threadUsage: TrayThreadUsage(costs: costs, topCost: ranked, contextWarnings: context)) { _ in }
        let renderer = ImageRenderer(content: tray.contents.frame(width: 360)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16)))
        renderer.scale = 2
        let trayName = "tray-\(stateName)"
        guard let image = renderer.cgImage else { throw RenderError.noImage(trayName) }
        try save(NSBitmapImageRep(cgImage: image), name: trayName, to: directory)
    }

    private static func spend(_ provider: Provider, today: Double, week: Double) -> UsageSummary {
        UsageSummary(provider: provider, today: TokenCounts(input: 9800, output: 2100, cacheRead: 4000, cacheWrite: 0),
                     todayUSD: today, todayUnpricedTokens: 0,
                     week: TokenCounts(input: 30000, output: 9100, cacheRead: 8000, cacheWrite: 0),
                     weekUSD: week, unpricedTokens: 0)
    }

    private static func save(_ bitmap: NSBitmapImageRep, name: String, to directory: URL) throws {
        guard let bytes = bitmap.representation(using: .png, properties: [:]) else { throw RenderError.noImage(name) }
        try bytes.write(to: directory.appending(path: "\(name).png"), options: .atomic)
    }
}
#endif
