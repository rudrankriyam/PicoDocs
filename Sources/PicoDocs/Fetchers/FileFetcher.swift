//
//  File.swift
//  PicoDocs
//
//  Created by Ronald Mannak on 1/12/25.
//

import Foundation
import UniformTypeIdentifiers

#if os(macOS)
import Foundation
#else
import Foundation
#endif

open class FileFetcher: FetcherProtocol {
    
    public let url: URL
    
    public required init(url: URL) {
        self.url = url
    }
    
    public func fetch(progressHandler: (@Sendable (Progress) -> Void)? = nil) async throws -> (Data?, UTType?, [URL]?) {
        
        // Check if file needs to be downloaded from the cloud first
        if try await self.url.isStoredOniCloud {
            try await downloadFromCloud(progressHandler: progressHandler)
        }
        
        if self.url.isDirectory {
            
            // url is a directory
            
            let files = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [
                    .isUbiquitousItemKey,
                    .nameKey,
                    .fileSizeKey
                ],
                options: [
                    .skipsHiddenFiles,
                ]
            )
            
            return (nil, nil, files)

        } else {
            
            // url is a file
            
            let data = try Data(contentsOf: self.url)
            let utType = UTType(filenameExtension: self.url.path())
            return (data, utType, nil)
        }
    }
    
    private func downloadFromCloud(progressHandler: (@Sendable (Progress) -> Void)?) async throws {
        try FileManager.default.startDownloadingUbiquitousItem(at: self.url)

        try await UbiquitousDownloadMonitor(url: url, progressHandler: progressHandler).wait()
    }
}

@MainActor
private final class UbiquitousDownloadMonitor {
    private let url: URL
    private let progressHandler: (@Sendable (Progress) -> Void)?
    private let query = NSMetadataQuery()
    private var observers: [NSObjectProtocol] = []
    private var continuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    init(url: URL, progressHandler: (@Sendable (Progress) -> Void)?) {
        self.url = url
        self.progressHandler = progressHandler
    }

    func wait(timeout: Duration = .seconds(60)) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.configureQuery(timeout: timeout)
                self.query.start()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finish(with: .failure(CancellationError()))
            }
        }
    }

    private func configureQuery(timeout: Duration) {
        query.predicate = NSPredicate(format: "%K == %@", NSMetadataItemURLKey, url as NSURL)
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]

        observers = [
            NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleQueryUpdate()
                }
            },
            NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleQueryUpdate()
                }
            },
        ]

        timeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }

            self?.finish(with: .failure(URLError(.timedOut)))
        }
    }

    private func handleQueryUpdate() {
        guard continuation != nil else { return }

        query.disableUpdates()
        defer {
            if continuation != nil {
                query.enableUpdates()
            }
        }

        guard let item = query.results.first as? NSMetadataItem else { return }

        if let percentDownloaded = item.value(forAttribute: NSMetadataUbiquitousItemPercentDownloadedKey) as? Double {
            let progress = Progress(totalUnitCount: 100)
            progress.completedUnitCount = Int64(percentDownloaded)
            progressHandler?(progress)
        }

        if item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String == NSMetadataUbiquitousItemDownloadingStatusCurrent {
            finish(with: .success(()))
        }
    }

    private func finish(with result: Result<Void, Error>) {
        guard let continuation else { return }

        self.continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        query.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()

        continuation.resume(with: result)
    }
}
