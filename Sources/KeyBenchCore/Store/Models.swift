import Foundation

/// A keyboard as the user thinks of it, with the metadata that makes a comparison
/// meaningful: two boards differing only in switch weight is the interesting case.
public struct Profile: Sendable, Identifiable, Equatable {
    public var id: Int64
    public var name: String
    public var switchType: String?
    public var springG: Double?
    public var keycap: String?
    public var layout: String
    public var actuationMM: Double?
    public var firmware: String?
    public var mounting: String?
    public var lube: String?
    public var notes: String?
    public var photoPath: String?
    public var retired: Bool
    public var createdAt: Date

    public init(id: Int64 = 0, name: String, switchType: String? = nil, springG: Double? = nil,
                keycap: String? = nil, layout: String = "ANSI", actuationMM: Double? = nil,
                firmware: String? = nil, mounting: String? = nil, lube: String? = nil,
                notes: String? = nil, photoPath: String? = nil, retired: Bool = false,
                createdAt: Date = Date()) {
        self.id = id; self.name = name; self.switchType = switchType; self.springG = springG
        self.keycap = keycap; self.layout = layout; self.actuationMM = actuationMM
        self.firmware = firmware; self.mounting = mounting; self.lube = lube
        self.notes = notes; self.photoPath = photoPath; self.retired = retired
        self.createdAt = createdAt
    }

    /// One-line summary for lists: "Gateron Brown 55g, Cherry PBT".
    public var specSummary: String {
        var parts: [String] = []
        if let s = switchType, !s.isEmpty {
            parts.append(springG.map { "\(s) \(Int($0))g" } ?? s)
        }
        if let k = keycap, !k.isEmpty { parts.append(k) }
        if let a = actuationMM { parts.append(String(format: "%.1fmm", a)) }
        return parts.joined(separator: ", ")
    }
}

public struct SessionRecord: Sendable, Identifiable {
    public var id: Int64
    public var profileID: Int64?
    public var deviceID: String?
    public var startedAt: Date
    public var mode: TestMode
    public var corpus: CorpusKind
    public var seed: UInt64
    public var experimentID: Int64?
    public var blockID: Int64?
    public var isWarmup: Bool
    public var completed: Bool
}

public struct StoredResult: Sendable, Identifiable {
    public var id: Int64 { sessionID }
    public var sessionID: Int64
    public var wpmNet: Double
    public var wpmRaw: Double
    public var accuracy: Double
    public var consistency: Double
    public var durationS: Double
    public var errors: Int
    public var corrections: Int
    public var startedAt: Date
    public var profileID: Int64?
    public var mode: TestMode
}

/// Which data a rolled-up statistic came from. Keeping these separate is what lets
/// the background data be purged without touching test results.
public enum StatSource: String, Sendable, Codable, CaseIterable {
    case test, background, diagnostic
}
