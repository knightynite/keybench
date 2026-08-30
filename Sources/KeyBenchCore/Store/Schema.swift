import Foundation

/// Forward-only schema migrations, applied in order and tracked by `user_version`.
public enum Schema {
    public static let migrations: [String] = [v1, v2]

    public static func migrate(_ db: Database) throws {
        let current = try db.queryOne("PRAGMA user_version") { Int($0.int(0)) } ?? 0
        guard current < migrations.count else { return }
        for i in current..<migrations.count {
            try db.execute(migrations[i])
            try db.execute("PRAGMA user_version = \(i + 1)")
        }
    }

    /// Records which word each keystroke belonged to.
    ///
    /// Error attribution has to align a whole word before it can charge a key, and once
    /// backspaces are in play the keystroke rows alone cannot be regrouped into words.
    /// Storing the index keeps stored sessions re-analysable when the attribution
    /// changes, instead of only being correct for whatever rollup ran at the time.
    static let v2 = """
    ALTER TABLE keystroke ADD COLUMN word_index INTEGER;
    """

    static let v1 = """
    -- A physical keyboard as seen by IOKit. Rows are never deleted, so a board that
    -- has been unplugged for months still resolves when its history is displayed.
    CREATE TABLE device (
        id             TEXT PRIMARY KEY,
        vendor_id      INTEGER NOT NULL,
        product_id     INTEGER NOT NULL,
        serial         TEXT,
        product_name   TEXT NOT NULL,
        manufacturer   TEXT,
        transport      TEXT NOT NULL,
        identity_basis TEXT NOT NULL,
        first_seen     REAL NOT NULL,
        last_seen      REAL NOT NULL
    );

    -- The user-facing keyboard. Separate from `device` so a board behind a KVM or a
    -- wireless receiver, which IOKit cannot identify, can still be tracked by hand,
    -- and so two device rows (same board, different USB port) can point at one profile.
    CREATE TABLE profile (
        id           INTEGER PRIMARY KEY AUTOINCREMENT,
        name         TEXT NOT NULL,
        switch_type  TEXT,
        spring_g     REAL,
        keycap       TEXT,
        layout       TEXT NOT NULL DEFAULT 'ANSI',
        actuation_mm REAL,
        firmware     TEXT,
        mounting     TEXT,
        lube         TEXT,
        notes        TEXT,
        photo_path   TEXT,
        retired      INTEGER NOT NULL DEFAULT 0,
        created_at   REAL NOT NULL
    );

    -- Many devices to one profile: replugging into another port, or a board that
    -- exposes both a wired and a wireless identity.
    CREATE TABLE device_profile (
        device_id  TEXT NOT NULL REFERENCES device(id) ON DELETE CASCADE,
        profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
        PRIMARY KEY (device_id, profile_id)
    );
    CREATE INDEX idx_device_profile_profile ON device_profile(profile_id);

    CREATE TABLE session (
        id            INTEGER PRIMARY KEY AUTOINCREMENT,
        profile_id    INTEGER REFERENCES profile(id) ON DELETE SET NULL,
        device_id     TEXT REFERENCES device(id) ON DELETE SET NULL,
        started_at    REAL NOT NULL,
        ended_at      REAL,
        mode          TEXT NOT NULL,
        target        TEXT NOT NULL,
        corpus        TEXT NOT NULL,
        text_seed     INTEGER NOT NULL,
        prompt_text   TEXT NOT NULL,
        experiment_id INTEGER REFERENCES experiment(id) ON DELETE SET NULL,
        block_id      INTEGER,
        is_warmup     INTEGER NOT NULL DEFAULT 0,
        completed     INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX idx_session_profile ON session(profile_id, started_at);
    CREATE INDEX idx_session_experiment ON session(experiment_id);

    -- Full-resolution keystrokes, tests only. The background monitor never writes here;
    -- it writes aggregates exclusively.
    CREATE TABLE keystroke (
        session_id    INTEGER NOT NULL REFERENCES session(id) ON DELETE CASCADE,
        seq           INTEGER NOT NULL,
        hid_usage     INTEGER,
        expected_char TEXT,
        typed_char    TEXT,
        correct       INTEGER NOT NULL,
        is_correction INTEGER NOT NULL DEFAULT 0,
        t_down_ns     INTEGER NOT NULL,
        t_up_ns       INTEGER,
        PRIMARY KEY (session_id, seq)
    );

    CREATE TABLE result (
        session_id      INTEGER PRIMARY KEY REFERENCES session(id) ON DELETE CASCADE,
        wpm_net         REAL NOT NULL,
        wpm_raw         REAL NOT NULL,
        cpm             REAL NOT NULL,
        accuracy        REAL NOT NULL,
        consistency     REAL NOT NULL,
        duration_s      REAL NOT NULL,
        errors          INTEGER NOT NULL,
        corrections     INTEGER NOT NULL,
        chars_correct   INTEGER NOT NULL,
        chars_incorrect INTEGER NOT NULL,
        chars_extra     INTEGER NOT NULL,
        chars_missed    INTEGER NOT NULL,
        first_key_ms    REAL,
        wpm_series      BLOB
    );

    -- Rolled-up analytics. `source` separates test data from background data so the
    -- heatmap can show either, and so purging background data leaves tests intact.
    CREATE TABLE key_stat (
        profile_id   INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
        source       TEXT NOT NULL,
        hid_usage    INTEGER NOT NULL,
        n            INTEGER NOT NULL DEFAULT 0,
        sum_iki_ms   REAL NOT NULL DEFAULT 0,
        sum_iki_sq   REAL NOT NULL DEFAULT 0,
        sum_dwell_ms REAL NOT NULL DEFAULT 0,
        n_dwell      INTEGER NOT NULL DEFAULT 0,
        errors       INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (profile_id, source, hid_usage)
    );

    CREATE TABLE bigram_stat (
        profile_id INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
        source     TEXT NOT NULL,
        k1         INTEGER NOT NULL,
        k2         INTEGER NOT NULL,
        n          INTEGER NOT NULL DEFAULT 0,
        sum_ms     REAL NOT NULL DEFAULT 0,
        sum_sq     REAL NOT NULL DEFAULT 0,
        errors     INTEGER NOT NULL DEFAULT 0,
        hist       BLOB,
        PRIMARY KEY (profile_id, source, k1, k2)
    );

    CREATE TABLE chatter_event (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        profile_id INTEGER REFERENCES profile(id) ON DELETE CASCADE,
        device_id  TEXT,
        hid_usage  INTEGER NOT NULL,
        at         REAL NOT NULL,
        gap_ms     REAL NOT NULL,
        source     TEXT NOT NULL
    );
    CREATE INDEX idx_chatter_profile ON chatter_event(profile_id, at);

    CREATE TABLE diag_run (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        profile_id  INTEGER REFERENCES profile(id) ON DELETE CASCADE,
        kind        TEXT NOT NULL,
        started_at  REAL NOT NULL,
        result_json TEXT NOT NULL
    );
    CREATE INDEX idx_diag_profile ON diag_run(profile_id, started_at);

    -- Background monitoring: aggregates only. No ordered character sequences,
    -- no window titles, no application content.
    CREATE TABLE bg_bucket (
        profile_id  INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
        hour_bucket INTEGER NOT NULL,
        presses     INTEGER NOT NULL DEFAULT 0,
        corrections INTEGER NOT NULL DEFAULT 0,
        active_s    REAL NOT NULL DEFAULT 0,
        wpm_p50     REAL,
        wpm_p90     REAL,
        iki_hist    BLOB,
        PRIMARY KEY (profile_id, hour_bucket)
    );

    CREATE TABLE experiment (
        id            INTEGER PRIMARY KEY AUTOINCREMENT,
        name          TEXT NOT NULL,
        profile_a     INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
        profile_b     INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
        started_at    REAL NOT NULL,
        status        TEXT NOT NULL,
        mode          TEXT NOT NULL,
        target        TEXT NOT NULL,
        corpus        TEXT NOT NULL,
        blocks_target INTEGER NOT NULL
    );

    -- One scheduled test. Pairs share a text_seed so the two boards are compared on
    -- identical content, which is what makes the paired analysis valid.
    CREATE TABLE block (
        id            INTEGER PRIMARY KEY AUTOINCREMENT,
        experiment_id INTEGER NOT NULL REFERENCES experiment(id) ON DELETE CASCADE,
        pair_index    INTEGER NOT NULL,
        block_index   INTEGER NOT NULL,
        profile_id    INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
        text_seed     INTEGER NOT NULL,
        is_warmup     INTEGER NOT NULL DEFAULT 0,
        session_id    INTEGER REFERENCES session(id) ON DELETE SET NULL
    );
    CREATE INDEX idx_block_experiment ON block(experiment_id, block_index);

    CREATE TABLE custom_corpus (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        name       TEXT NOT NULL UNIQUE,
        body       TEXT NOT NULL,
        created_at REAL NOT NULL
    );

    CREATE TABLE setting (
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );
    """
}
