CREATE TABLE projects (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    path TEXT NOT NULL UNIQUE,
    created_at INTEGER NOT NULL
);

-- session_id is the Claude Code session to resume, '' before the first reply.
-- model and effort are '' for Claude Code's default.
-- status is '', done (finished unseen) or failed.
-- A past snoozed_until means the thread woke and hasn't been opened since.
CREATE TABLE threads (
    id INTEGER PRIMARY KEY,
    project INTEGER NOT NULL REFERENCES projects(id),
    title TEXT NOT NULL,
    session_id TEXT NOT NULL DEFAULT '',
    model TEXT NOT NULL DEFAULT '',
    effort TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT '',
    draft TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    settled_at INTEGER,
    snoozed_until INTEGER
);

-- The timeline. kind is user, assistant, tool, error, stopped or queued.
-- body is the text, or a tool call's input as JSON.
CREATE TABLE items (
    id INTEGER PRIMARY KEY,
    thread INTEGER NOT NULL REFERENCES threads(id),
    turn INTEGER NOT NULL,
    kind TEXT NOT NULL,
    body TEXT NOT NULL,
    tool_name TEXT NOT NULL DEFAULT '',
    tool_use_id TEXT NOT NULL DEFAULT '',
    result TEXT NOT NULL DEFAULT '',
    failed INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
);

CREATE INDEX items_thread
    ON items (thread, turn, id);

-- App settings, such as whether Enter steers or queues mid-turn.
CREATE TABLE prefs (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
