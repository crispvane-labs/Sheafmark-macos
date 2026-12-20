import Foundation
import Darwin

/// Lightweight, App-Sandbox-safe directory monitor watching a Vault Finder folder (and its non-hidden subdirectories)
/// for added, modified, renamed, or deleted Markdown files without triggering iCloud stub downloads.
public final class VaultFolderMonitor: @unchecked Sendable {
    private let rootURL: URL
    private let debounceInterval: TimeInterval
    private let onChange: @Sendable () -> Void

    private let queue = DispatchQueue(label: "au.com.sheafmark.macos.vault-folder-monitor", qos: .utility)
    private let queueContextKey = DispatchSpecificKey<UInt8>()
    private var sourcesByPath: [String: (fd: Int32, source: DispatchSourceFileSystemObject)] = [:]
    private var pendingDebounceWorkItem: DispatchWorkItem?
    private var isRunning = false

    public init(
        rootURL: URL,
        debounceInterval: TimeInterval = 0.45,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.rootURL = rootURL.standardizedFileURL
        self.debounceInterval = max(0.05, debounceInterval)
        self.onChange = onChange
        queue.setSpecific(key: queueContextKey, value: 1)
    }

    deinit {
        stop()
    }

    public func start() {
        performOnQueue {
            guard !isRunning else { return }
            isRunning = true
            try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
            refreshWatchedDirectoriesLocked()
        }
    }

    public func stop() {
        performOnQueue {
            isRunning = false
            pendingDebounceWorkItem?.cancel()
            pendingDebounceWorkItem = nil
            for (_, entry) in sourcesByPath {
                entry.source.cancel()
            }
            sourcesByPath.removeAll()
        }
    }

    private func performOnQueue(_ operation: () -> Void) {
        if DispatchQueue.getSpecific(key: queueContextKey) != nil {
            operation()
        } else {
            queue.sync(execute: operation)
        }
    }

    private func refreshWatchedDirectoriesLocked() {
        guard isRunning else { return }
        let fm = FileManager.default
        var desiredPaths: Set<String> = [rootURL.path]

        if let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            while let itemURL = enumerator.nextObject() as? URL {
                let name = itemURL.lastPathComponent
                if name.hasPrefix(".") {
                    enumerator.skipDescendants()
                    continue
                }
                guard let vals = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      vals.isSymbolicLink != true,
                      vals.isDirectory == true else {
                    continue
                }
                desiredPaths.insert(itemURL.standardizedFileURL.path)
            }
        }

        // Tear down watchers for removed directories.
        for existingPath in Array(sourcesByPath.keys) where !desiredPaths.contains(existingPath) {
            if let removed = sourcesByPath.removeValue(forKey: existingPath) {
                removed.source.cancel()
            }
        }

        // Register watchers for newly discovered directories.
        for dirPath in desiredPaths where sourcesByPath[dirPath] == nil {
            let fd = open(dirPath, O_EVTONLY)
            guard fd >= 0 else { continue }

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend, .attrib],
                queue: queue
            )
            source.setEventHandler { [weak self] in
                self?.scheduleDebouncedChangeLocked()
            }
            source.setCancelHandler {
                close(fd)
            }
            sourcesByPath[dirPath] = (fd, source)
            source.resume()
        }
    }

    private func scheduleDebouncedChangeLocked() {
        guard isRunning else { return }
        // Refresh subdirectory watch list so newly created Finder folders are immediately monitored too.
        refreshWatchedDirectoriesLocked()

        pendingDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            self.onChange()
        }
        pendingDebounceWorkItem = work
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }
}
