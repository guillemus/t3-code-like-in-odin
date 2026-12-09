# fast-t3code

This is **not** [T3 Code](https://github.com/pingdotgg/t3code). It's a small desktop app in [Odin](https://odin-lang.org/) for chatting with Claude Code in threads, which you settle or snooze when done.

## Build

Needs macOS, [mise](https://mise.jdx.dev) and `claude` on your PATH. Libraries are vendored in `libs/`: [dui](https://github.com/guillemus/dui) (UI), dsql (SQLite) and dclaude (Claude Code).

```sh
mise run libs:sync  # rebuild ~/projects/{dui,dsql,dclaude} into libs/
mise run dev        # build unoptimized and open the app (database in tmp/dev.db)
mise run test       # db, keys and agent tests
```

## Files

- Database: `~/Library/Application Support/FastT3Code/main.db`, or `$T3_DB`.
- Shortcuts: `keybindings.json` next to the database. It holds only your changes, in T3 Code's format; edit it in Settings or by hand (reloaded live).
- `$T3_CLAUDE` replaces the `claude` binary.
