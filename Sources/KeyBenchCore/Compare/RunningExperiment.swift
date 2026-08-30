import Foundation

/// A comparison in progress: the schedule, how far through it we are, and the results
/// gathered so far.
public struct RunningExperiment: Sendable {
    public let profileA: Int64
    public let profileB: Int64
    public let blocks: [PlannedBlock]
    public let mode: TestMode
    public let corpus: CorpusKind
    public var position: Int = 0
    /// Measured block index to its result.
    public var results: [Int: (wpm: Double, sessionIndex: Int)] = [:]

    public var current: PlannedBlock? {
        position < blocks.count ? blocks[position] : nil
    }
    public var isFinished: Bool { position >= blocks.count }
    public var progress: Double {
        blocks.isEmpty ? 0 : Double(position) / Double(blocks.count)
    }
    public var completedPairs: Int {
        ExperimentPlanner.pairResults(blocks: blocks, results: results, profileA: profileA).count
    }
    public var samples: [PairedSample] {
        ExperimentPlanner.pairResults(blocks: blocks, results: results, profileA: profileA)
    }
}
