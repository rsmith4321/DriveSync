import Foundation

public struct TransferRate: Codable, Hashable, Sendable {
    public let bytesPerSecond: Double
    /// Older reports have a recorded speed but no timestamp for that speed.
    public let measuredAt: Date?

    static func legacy(_ speed: Double?) -> TransferRate? {
        guard let speed, speed.isFinite, speed > 0 else { return nil }
        return TransferRate(bytesPerSecond: speed, measuredAt: nil)
    }
}

public struct TransferSummary: Hashable, Sendable {
    /// Discovered upload volume. An unfinished run can still discover more files.
    public let totalBytes: Int64?
    public let totalIsPartial: Bool
    /// Sizes of completed copies whose size was available.
    public let uploadedBytes: Int64
    public let uploadedBytesIsPartial: Bool
    public let lastRate: TransferRate?
}

struct ConfirmedUploads: Codable, Hashable, Sendable {
    var files: Int64 = 0
    var bytes: Int64 = 0
    var sizesIncomplete = false

    func adding(_ other: ConfirmedUploads) -> ConfirmedUploads {
        ConfirmedUploads(files: files + other.files, bytes: bytes + other.bytes,
                         sizesIncomplete: sizesIncomplete || other.sizesIncomplete)
    }
}

struct TransferAttemptBaseline {
    let confirmed: ConfirmedUploads
    let activity: TransferActivity?
}

extension PairReport {
    public var transferSummary: TransferSummary {
        // A legacy report never distinguished an absent copy size from zero.
        let partialUploads = uploadSizesIncomplete ?? (uploadedFiles > 0)
        let planned: Int64?
        if state == .complete {
            planned = partialUploads && uploadedBytes == 0 ? nil : uploadedBytes
        } else if let remainingBytes, remainingBytes > 0 {
            planned = uploadedBytes + remainingBytes
        } else if let discoveredUploadTotalBytes {
            planned = max(discoveredUploadTotalBytes, uploadedBytes)
        } else if uploadSizesIncomplete == nil, let progress, progress.totalBytes > 0 || progress.totalTransfers > 0 {
            // Legacy progress can be from the current attempt or the original
            // one. Adding it to the saved bytes would count some uploads twice.
            planned = max(progress.totalBytes, uploadedBytes)
        } else {
            planned = uploadedBytes > 0 ? uploadedBytes : nil
        }
        let legacyRate = uploadSizesIncomplete == nil ? TransferRate.legacy(progress?.speed) : nil
        return TransferSummary(totalBytes: planned, totalIsPartial: state != .complete || partialUploads,
                               uploadedBytes: uploadedBytes, uploadedBytesIsPartial: partialUploads,
                               lastRate: lastTransferRate ?? progress?.lastRate ?? legacyRate)
    }

    mutating func beginTransferAttempt() -> TransferAttemptBaseline {
        let summary = transferSummary
        let base = ConfirmedUploads(files: uploadedFiles, bytes: uploadedBytes, sizesIncomplete: summary.uploadedBytesIsPartial)
        discoveredUploadTotalBytes = summary.totalBytes
        uploadSizesIncomplete = base.sizesIncomplete
        lastTransferRate = summary.lastRate
        progress = nil
        return TransferAttemptBaseline(confirmed: base, activity: recordedActivity)
    }

    mutating func recordTransferProgress(_ measurement: TransferProgress, after base: TransferAttemptBaseline, planned: Tally? = nil) {
        if let planned {
            let copies = measurement.confirmedUploads ?? ConfirmedUploads()
            remainingBytes = max(0, max(planned.bytes, measurement.discoveredUploadBytes ?? 0) - copies.bytes)
            remainingFiles = max(0, planned.files - copies.files)
        }
        progress = measurement
        progress?.transferActivity = nil
        // The same cumulative stats can be published live and again on exit.
        // Rebuild from the fixed attempt baseline on both paths.
        if let previous = base.activity {
            recordedActivity = previous.adding(measurement.transferActivity ?? TransferActivity())
        } else {
            recordedActivity = measurement.transferActivity
        }
        let confirmed = base.confirmed.adding(measurement.confirmedUploads ?? ConfirmedUploads())
        uploadedFiles = confirmed.files
        uploadedBytes = confirmed.bytes
        uploadSizesIncomplete = confirmed.sizesIncomplete
        if let observed = measurement.discoveredUploadBytes {
            // Stats are scoped to an invocation. The completed copies from
            // earlier attempts belong to the overall backup, not these stats.
            discoveredUploadTotalBytes = max(discoveredUploadTotalBytes ?? 0, base.confirmed.bytes + observed)
        }
        if let rate = measurement.lastRate { lastTransferRate = rate }
    }
}

extension RunReport {
    public var transferSummary: TransferSummary {
        let summaries = pairs.map(\.transferSummary)
        let known = summaries.compactMap(\.totalBytes)
        let lastRate = summaries.reversed().compactMap(\.lastRate).max {
            ($0.measuredAt ?? .distantPast) < ($1.measuredAt ?? .distantPast)
        }
        return TransferSummary(totalBytes: known.isEmpty && !pairs.isEmpty ? nil : known.reduce(0, +),
                               totalIsPartial: summaries.contains { $0.totalIsPartial || $0.totalBytes == nil },
                               uploadedBytes: summaries.reduce(0) { $0 + $1.uploadedBytes },
                               uploadedBytesIsPartial: summaries.contains(where: \.uploadedBytesIsPartial),
                               lastRate: lastRate)
    }
}
