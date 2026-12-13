import CoreServices
import Foundation
import LocalLensKit

final class FolderWatcher {
    private final class Callback {
        let action: @Sendable () -> Void
        let paths: [String]

        init(paths: [String], action: @escaping @Sendable () -> Void) {
            self.paths = paths
            self.action = action
        }
    }

    private let callback: Callback
    private let stream: FSEventStreamRef

    init?(paths: [String], action: @escaping @Sendable () -> Void) {
        guard !paths.isEmpty else { return nil }
        let callback = Callback(paths: paths, action: action)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(callback).toOpaque(),
                                            retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents
                                            | kFSEventStreamCreateFlagUseCFTypes)
        guard let stream = FSEventStreamCreate(nil, { _, info, count, rawPaths, flags, _ in
            guard let info else { return }
            let callback = Unmanaged<Callback>.fromOpaque(info).takeUnretainedValue()
            let events = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as NSArray
            let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
            if (0..<count).contains(where: { flags[$0] & rescan != 0 }) || events.contains(where: {
                guard let path = $0 as? String else { return false }
                return LocalSearch.handlesChange(at: path, in: callback.paths)
            }) {
                callback.action()
            }
        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.8, flags) else {
            return nil
        }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.callback = callback
        self.stream = stream
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
