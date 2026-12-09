package config

import "core:fmt"
import "core:os"
import "core:path/filepath"

Env :: struct {
	home:   string,
	db:     string,
	claude: string,
}

env: Env

// Reads the variables once, at startup.
init :: proc() {
	env.home = getenv("HOME")
	env.db = getenv("T3_DB")
	env.claude = getenv("T3_CLAUDE")
}

// $T3_DB, else main.db in Application Support. ":memory:" keeps nothing.
db_path :: proc() -> string {
	if env.db != "" do return env.db

	return fmt.aprintf("%s/Library/Application Support/FastT3Code/main.db", env.home)
}

// Next to the database, so a dev database has its own shortcuts. "" for an in-memory one.
keybindings_path :: proc() -> string {
	path := db_path()
	if path == ":memory:" do return ""

	return fmt.aprintf("%s/keybindings.json", filepath.dir(path))
}

// The claude binary: $T3_CLAUDE, else "claude" on PATH.
claude_path :: proc() -> string {
	if env.claude != "" do return env.claude

	return "claude"
}

@(private)
getenv :: proc(name: string) -> string {
	value, _ := os.lookup_env(name, context.allocator)
	return value
}
