#+test
package db

import "core:os"
import "core:strings"
import "core:testing"
import "libs:dsql"

// An empty in-memory database on this thread, closed by the test.
@(private)
open_memory :: proc(t: ^testing.T) {
	testing.expect(t, open_at(":memory:") == nil)
}

@(test)
test_file_is_made_with_its_folder_and_keeps_its_rows :: proc(t: ^testing.T) {
	dir, dir_err := os.make_directory_temp("", "fast-t3-db-test-*", context.temp_allocator)
	testing.expect(t, dir_err == nil)
	defer os.remove_all(dir)

	file := strings.concatenate({dir, "/sub/main.db"}, context.temp_allocator)
	testing.expect(t, open_at(file) == nil)

	id, add_err := project_add("/work/app")
	testing.expect_value(t, add_err, Error.None)
	mode: string
	dsql.get(conn, &mode, `PRAGMA journal_mode`, allocator = context.temp_allocator)
	testing.expect_value(t, mode, "wal")
	testing.expect_value(t, close(), Error.None)

	testing.expect(t, open_at(file) == nil)
	defer close()
	project, get_err := project_get(id, context.temp_allocator)
	testing.expect_value(t, get_err, Error.None)
	testing.expect_value(t, project.name, "app")

	foreign_keys: i64
	dsql.get(conn, &foreign_keys, `PRAGMA foreign_keys`)
	testing.expect_value(t, foreign_keys, 1)
}

@(test)
test_rollback_takes_back_the_writes :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	testing.expect_value(t, begin(), Error.None)
	_, add_err := project_add("/work/app")
	testing.expect_value(t, add_err, Error.None)
	testing.expect_value(t, rollback(), Error.None)

	projects, list_err := project_list(context.temp_allocator)
	testing.expect_value(t, list_err, Error.None)
	testing.expect_value(t, len(projects), 0)
}

@(test)
test_commit_keeps_the_writes :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	testing.expect_value(t, begin(), Error.None)
	_, add_err := project_add("/work/app")
	testing.expect_value(t, add_err, Error.None)
	testing.expect_value(t, commit(), Error.None)

	projects, list_err := project_list(context.temp_allocator)
	testing.expect_value(t, list_err, Error.None)
	testing.expect_value(t, len(projects), 1)
}

@(test)
test_now_unix_is_the_clock :: proc(t: ^testing.T) {
	testing.expect(t, now_unix() > 1_700_000_000)
}

@(test)
test_close_without_a_connection_is_none :: proc(t: ^testing.T) {
	testing.expect_value(t, close(), Error.None)
	testing.expect_value(t, close(), Error.None)
	testing.expect_value(t, error_message(), "")
}
