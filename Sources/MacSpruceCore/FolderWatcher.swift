import Foundation
import CoreServices

/// Surveillance de dossiers via FSEvents. Elle signale les fichiers créés ou modifiés APRÈS coup :
/// elle ne bloque jamais l'ouverture ou l'exécution d'un fichier.
public final class FolderWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let paths: [String]
    private let latency: TimeInterval
    private let handler: @Sendable ([String]) -> Void
    /// Signale aussi les dossiers (et paquets .app) créés ou déplacés dans le dossier surveillé.
    private let includeDirectories: Bool
    private let queue = DispatchQueue(label: "puremac.folderwatcher", qos: .utility)

    public init(paths: [String], latency: TimeInterval = 2.0, includeDirectories: Bool = false, handler: @escaping @Sendable ([String]) -> Void) {
        self.includeDirectories = includeDirectories
        self.paths = paths
        self.latency = latency
        self.handler = handler
    }

    public func start() {
        guard stream == nil, !paths.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let me = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            var changed: [String] = []
            for i in 0..<count where i < list.count {
                let f = eventFlags[i]
                let isFile = f & UInt32(kFSEventStreamEventFlagItemIsFile) != 0 || (me.includeDirectories && f & UInt32(kFSEventStreamEventFlagItemIsDir) != 0)
                let touched = f & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemRenamed) != 0
                if isFile && touched { changed.append(list[i]) }
            }
            if !changed.isEmpty { me.handler(changed) }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, callback, &ctx, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    deinit { stop() }
}
