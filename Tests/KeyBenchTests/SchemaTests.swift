import XCTest
@testable import KeyBenchCore

final class SchemaTests: XCTestCase {
    private func tempDB() throws -> Database {
        let path = NSTemporaryDirectory() + "kb-\(UUID().uuidString).sqlite"
        let db = try Database(path: path)
        try Schema.migrate(db)
        return db
    }

    func testMigrationCreatesAllTables() throws {
        let db = try tempDB()
        let tables = try db.query(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        ) { $0.text(0) }
        XCTAssertEqual(tables, [
            "bg_bucket", "bigram_stat", "block", "chatter_event", "custom_corpus",
            "device", "device_profile", "diag_run", "experiment", "key_stat",
            "keystroke", "profile", "result", "session", "setting",
        ])
    }

    func testMigrationIsIdempotent() throws {
        let path = NSTemporaryDirectory() + "kb-\(UUID().uuidString).sqlite"
        let db = try Database(path: path)
        try Schema.migrate(db)
        try Schema.migrate(db)   // must not throw on re-run
        let v = try db.queryOne("PRAGMA user_version") { Int($0.int(0)) }
        XCTAssertEqual(v, Schema.migrations.count)
    }

    /// `session` declares a foreign key onto `experiment`, which the migration creates
    /// later in the same script. SQLite resolves FK targets at DML time, so this is
    /// legal, but it only actually holds if foreign_keys enforcement works at runtime.
    func testForwardForeignKeyResolves() throws {
        let db = try tempDB()
        try db.run("INSERT INTO profile (name, layout, created_at) VALUES (?, 'ANSI', ?)",
                   [.text("A"), .double(0)])
        try db.run("""
            INSERT INTO experiment (name, profile_a, profile_b, started_at, status,
                                    mode, target, corpus, blocks_target)
            VALUES ('e', 1, 1, 0, 'active', 'time', '60', 'english', 10)
            """)
        try db.run("""
            INSERT INTO session (profile_id, started_at, mode, target, corpus,
                                 text_seed, prompt_text, experiment_id)
            VALUES (1, 0, 'time', '60', 'english', 1, 'hi', 1)
            """)
        let n = try db.queryOne("SELECT COUNT(*) FROM session WHERE experiment_id = 1") { $0.int(0) }
        XCTAssertEqual(n, 1)
    }

    func testForeignKeyEnforcementIsOn() throws {
        let db = try tempDB()
        XCTAssertThrowsError(
            try db.run("""
                INSERT INTO session (profile_id, started_at, mode, target, corpus,
                                     text_seed, prompt_text, experiment_id)
                VALUES (NULL, 0, 'time', '60', 'english', 1, 'hi', 9999)
                """),
            "a session pointing at a nonexistent experiment must be rejected")
    }
}
