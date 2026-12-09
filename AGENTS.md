# fast-t3code

A minimal T3 Code in Odin: threads you chat with Claude Code in, settle and snooze. The UI is dui, the agent is dclaude, storage is dsql.

- Run `mise format` before finishing, `mise check` and `mise test` to verify.
- `libs/` is vendored. Don't edit it: change dui, dsql or dclaude in their repos (`~/projects/...`), then `mise run libs:sync <name>`.
- Import with collections, never relative paths: `import "libs:dui"`, `import "app:db"`.
- No backward compatibility: this project is new.
- Few comments, only for a non-obvious why.
- Drive the app hidden with a `build:dev` binary (it has dui's test harness): `T3_DB=tmp/x.db T3_CLAUDE=$PWD/src/agent/testdata/fake_claude.nu FAKE_MODE=live ./build/t3-dev --dui-size=1200x800 "--dui-do=type:hi;key:enter;wait:1500;expect:answer: hi;shot:PATH;quit"`. Steps are in `libs/dui/sdl_script.odin`.

## Layout

- `src/` the app (package `t3`): `main.odin` loop and layout, one file per screen part.
- `src/db/` all SQL. Same rules as designobo's `src/db/AGENTS.md` (typed procs, `Error` last, `schema.sql` + `schema.odin` + migrations).
- `src/agent/` Claude Code sessions: one worker thread per live thread, events handed to the UI thread.
- `src/keys/` keybindings: defaults, `keybindings.json` overrides, `when` clauses, conflicts.
- `src/config/` environment: database path, `keybindings.json` path, claude binary.

## Threads

- Only the UI thread touches dui and the database.
- Agent workers read Claude's output, queue events under a mutex and wake the UI loop (coalesced). The UI drains them each frame, persists finished blocks and shows streaming text from memory.
- Workers never allocate into the UI's temp allocator.

## Claude Code facts (probed, claude 2.1.x)

- A user message written while a turn runs is folded into that turn at the next tool boundary: one `result` for both. With no boundary left it becomes its own turn: a second `init` and `result`. The count of results is not predictable.
- `--replay-user-messages` echoes each user message when it enters the conversation (`isReplay`), which is when it belongs in the timeline.
- `CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS=1` emits `system/session_state_changed` with `running` or `idle`. `idle` is the only reliable end of work.
