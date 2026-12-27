import Foundation

/// What one run started inside the app has saved, written by the service as it saves. The app reads
/// it to know what to show and what to put back; the agent's own output is never trusted for that.
public struct JobRecord: Codable, Sendable {
    public let id: UUID
    /// The widget the run changes, or the one it made once that exists.
    public var widget: UUID?
    public let isChange: Bool
    /// Nothing is saved for the job after this.
    public var isEnded = false
    /// The widget as it was before the job's save; nil when the job made it.
    public var before: WidgetDocument?
    /// The widget as the job last left it.
    public var after: WidgetDocument?

    public var hasSaved: Bool { after != nil }
}

public enum JobError: LocalizedError {
    case ended, alreadyMade(UUID), notItsWidget, deleted, changedMeanwhile

    public var errorDescription: String? {
        switch self {
        case .ended: "This request was stopped. Nothing more is saved for it."
        case .alreadyMade(let id): "This request is about one widget. Change it with update_widget, id \(id.uuidString)."
        case .notItsWidget: "This request can't change that widget."
        case .changedMeanwhile: "This was changed or removed while its data loaded. Read it again with get_widget."
        case .deleted: "The person deleted this widget. Don't make it again."
        }
    }
}

public enum JobUndo: Sendable { case nothingToUndo, undone, changedSince }

extension SpecStore {
    private var jobsDirectory: URL { root.appendingPathComponent("jobs", isDirectory: true) }
    private func jobURL(_ id: UUID) -> URL { jobsDirectory.appendingPathComponent("\(id.uuidString).json") }

    /// The app and the service both write here, so each step holds a file lock.
    private func locked<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: jobsDirectory, withIntermediateDirectories: true)
        let file = open(jobsDirectory.appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o600)
        guard file >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(file) }
        while flock(file, LOCK_EX) != 0 { guard errno == EINTR else { throw CocoaError(.fileWriteUnknown) } }
        return try body()
    }

    private func write(_ record: JobRecord) throws {
        try Self.encoder.encode(record).write(to: jobURL(record.id), options: .atomic)
    }

    public func job(_ id: UUID) -> JobRecord? {
        try? Self.decoder.decode(JobRecord.self, from: Data(contentsOf: jobURL(id)))
    }

    public func beginJob(_ id: UUID, changing widget: UUID?) throws {
        try locked { try write(JobRecord(id: id, widget: widget, isChange: widget != nil)) }
    }

    /// From here on the service refuses to save for the job, also for a request it is already handling.
    @discardableResult
    public func endJob(_ id: UUID) -> JobRecord? {
        try? locked {
            guard var record = job(id) else { return nil }
            record.isEnded = true
            try write(record)
            return record
        }
    }

    public func forgetJob(_ id: UUID) { try? FileManager.default.removeItem(at: jobURL(id)) }

    /// At launch no run is left from last time, so whatever still claims to be one may not save.
    public func forgetAllJobs() {
        try? locked {
            for file in try FileManager.default.contentsOfDirectory(at: jobsDirectory, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Saves for a job, and notes what was there before.
    func save(_ doc: WidgetDocument, forJob id: UUID, isNew: Bool) throws {
        try locked {
            guard var record = job(id), !record.isEnded else { throw JobError.ended }
            if isNew {
                if let made = record.widget { throw JobError.alreadyMade(made) }
            } else {
                guard record.widget == doc.id else { throw JobError.notItsWidget }
                guard let current = load(doc.id) else { throw JobError.deleted }
                // Edited by the person since the job's last save: that is what undoing goes back to.
                if record.after.map({ !$0.hasSameContent(as: current) }) ?? true { record.before = current }
            }
            try save(doc)
            record.widget = doc.id
            record.after = load(doc.id)
            try write(record)
        }
    }

    /// Takes back what a job saved, unless the widget has been changed since.
    public func undoJob(_ id: UUID, note: String) throws -> JobUndo {
        try locked {
            guard let record = job(id), let after = record.after, let current = load(after.id) else { return .nothingToUndo }
            guard current.hasSameContent(as: after) else { return .changedSince }
            if var before = record.before {
                let kept = Set(before.variants.map(\.id))
                for variant in after.variants where !kept.contains(variant.id) { deleteInstanceData(variant.id) }
                // Data fetched for other values, such as another city, mustn't show under the old ones.
                for variant in before.variants where after.variants.first(where: { $0.id == variant.id })?.values != variant.values {
                    removeCachedData(for: variant.id)
                }
                before.createdAt = current.createdAt
                try save(before, note: note)
            } else {
                delete(after.id)
            }
            return .undone
        }
    }
}

private extension WidgetDocument {
    func hasSameContent(as other: WidgetDocument) -> Bool { spec == other.spec && variants == other.variants }
}
