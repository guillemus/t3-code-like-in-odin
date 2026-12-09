package db

import "app:config"
import "base:runtime"
import "core:os"
import "core:time"
import "libs:dsql"

// The database: one SQLite file that only the UI thread touches. Agent workers hand their events to
// the UI thread instead, so there is one connection and no reader connections.

// This thread's connection.
@(private, thread_local)
conn: ^dsql.DB

// What a db call can fail with. None is zero, so or_return works. Wrong arguments aren't here:
// dsql panics on them.
Error :: dsql.Error

// Why open failed: dsql's error, or a database this build can't read.
Open_Error :: union #shared_nil {
	Error,
	Schema_Error,
}

Schema_Error :: enum {
	None,
	Too_New, // made by a newer build
}

// config.db_path(), with its folder made if need be.
open :: proc(busy_ms := 0) -> Open_Error {
	return open_at(config.db_path(), busy_ms)
}

@(private)
open_at :: proc(file_path: string, busy_ms := 0) -> Open_Error {
	if file_path != ":memory:" {
		if dir, _ := os.split_path(file_path); dir != "" {
			// A folder that can't be made fails the open below, with SQLite's reason.
			_ = os.make_directory_all(dir)
		}
	}

	opened, open_err := dsql.open(file_path, busy_ms = busy_ms, allocator = runtime.heap_allocator())
	if open_err != nil do return open_err

	conn = opened
	if setup_err := connection_setup(file_path); setup_err != nil {
		close()
		return setup_err
	}

	return nil
}

@(private = "file")
connection_setup :: proc(file_path: string) -> Open_Error {
	dsql.exec(conn, `PRAGMA journal_mode = WAL`) or_return
	dsql.exec(conn, `PRAGMA foreign_keys = ON`) or_return

	return migrate(file_path)
}

// Closes this thread's connection.
close :: proc() -> Error {
	if conn == nil do return nil

	err := dsql.close(conn)
	conn = nil
	return err
}

begin :: proc(loc := #caller_location) -> Error {
	return dsql.exec(conn, `BEGIN IMMEDIATE`, loc = loc)
}

commit :: proc(loc := #caller_location) -> Error {
	return dsql.exec(conn, `COMMIT`, loc = loc)
}

rollback :: proc(loc := #caller_location) -> Error {
	return dsql.exec(conn, `ROLLBACK`, loc = loc)
}

// SQLite's message for this thread's last failure, such as "UNIQUE constraint failed:
// projects.path". It's "" with no connection.
error_message :: proc() -> string {
	if conn == nil do return ""

	return dsql.error_message(conn)
}

now_unix :: proc() -> i64 {
	return time.time_to_unix(time.now())
}
