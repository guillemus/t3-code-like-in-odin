#+test
package db

import "base:runtime"
import "core:os"
import "core:strings"
import "core:testing"
import "libs:dsql"

// A project with one thread holding one item. Tests that expect an error turn the logger on the
// way dsql does for the machine's and the file's failures; the test runner fails a test that logs.
@(private = "file")
open_seeded :: proc(t: ^testing.T) -> i64 {
	open_memory(t)
	thread := seed_thread(t)
	item_add(thread, 1, .User, "hi")
	return thread
}

@(private = "file")
expect_message :: proc(t: ^testing.T, parts: ..string, loc := #caller_location) {
	for part in parts {
		testing.expectf(
			t,
			strings.contains(error_message(), part),
			"error_message has no %q:\n%s",
			part,
			error_message(),
			loc = loc,
		)
	}
}

@(test)
test_get_without_a_row_is_no_rows :: proc(t: ^testing.T) {
	open_seeded(t)
	defer close()

	_, project_err := project_get(99)
	testing.expect_value(t, project_err, Error.No_Rows)
	_, thread_err := thread_get(99)
	testing.expect_value(t, thread_err, Error.No_Rows)
}

@(test)
test_list_without_rows_is_empty_not_an_error :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	projects, project_err := project_list(context.temp_allocator)
	testing.expect_value(t, project_err, Error.None)
	testing.expect_value(t, len(projects), 0)

	threads, thread_err := thread_list(context.temp_allocator)
	testing.expect_value(t, thread_err, Error.None)
	testing.expect_value(t, len(threads), 0)
}

@(test)
test_write_that_matches_nothing_is_not_an_error :: proc(t: ^testing.T) {
	open_seeded(t)
	defer close()

	testing.expect_value(t, thread_set_title(99, "x"), Error.None)
	testing.expect_value(t, thread_delete(99), Error.None)
}

@(test)
test_thread_in_a_gone_project_is_foreign_key :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	open_seeded(t)
	defer close()

	_, err := thread_create(99, "orphan", "", "")
	testing.expect_value(t, err, Error.Foreign_Key)
	expect_message(t, "FOREIGN KEY constraint failed")
}

@(test)
test_taken_path_is_unique :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	open_seeded(t)
	defer close()

	err := dsql.exec(conn, `INSERT INTO projects (name, path, created_at) VALUES ('again', '/work/app', 0)`)
	testing.expect_value(t, err, Error.Unique)
	expect_message(t, "UNIQUE constraint failed: projects.path")
}

@(test)
test_missing_value_is_constraint :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	open_seeded(t)
	defer close()

	err := dsql.exec(conn, `INSERT INTO projects (name, path, created_at) VALUES (NULL, '/x', 0)`)
	testing.expect_value(t, err, Error.Constraint)
	expect_message(t, "NOT NULL constraint failed: projects.name")
}

@(test)
test_missing_table_is_sql :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	thread := open_seeded(t)
	defer close()

	dsql.exec(conn, `DROP TABLE items`)
	_, err := items_latest(thread, 1, context.temp_allocator)
	testing.expect_value(t, err, Error.SQL)
	expect_message(t, "no such table: items")
}

@(test)
test_row_that_doesnt_fit_is_scan :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	thread := open_seeded(t)
	defer close()

	dsql.exec(conn, `UPDATE threads SET settled_at = 'soon' WHERE id = ?`, thread)
	_, err := thread_get(thread, context.temp_allocator)
	testing.expect_value(t, err, Error.Scan)
}

@(test)
test_unknown_item_kind_is_scan :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	thread := open_seeded(t)
	defer close()

	dsql.exec(conn, `UPDATE items SET kind = 'bogus'`)
	_, err := items_latest(thread, 1, context.temp_allocator)
	testing.expect_value(t, err, Error.Scan)
}

@(test)
test_failed_delete_leaves_the_thread_and_its_items :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	thread := open_seeded(t)
	defer close()

	dsql.exec(conn, `CREATE TRIGGER refuse BEFORE DELETE ON threads BEGIN SELECT RAISE(ABORT, 'refused'); END`)
	testing.expect_value(t, thread_delete(thread), Error.Constraint)

	items: i64
	dsql.get(conn, &items, `SELECT count(*) FROM items`)
	testing.expect_value(t, items, 1)
}

@(test)
test_held_lock_is_busy :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	dir, dir_err := os.make_directory_temp("", "fast-t3-db-test-*", context.temp_allocator)
	testing.expect(t, dir_err == nil)
	defer os.remove_all(dir)

	file := strings.concatenate({dir, "/busy.db"}, context.temp_allocator)
	testing.expect(t, open_at(file) == nil)
	defer close()
	thread := seed_thread(t)

	other, other_err := dsql.open(file, busy_ms = 0)
	testing.expect_value(t, other_err, Error.None)
	defer dsql.close(other)
	testing.expect_value(t, dsql.exec(other, `BEGIN IMMEDIATE`), Error.None)

	testing.expect_value(t, thread_set_title(thread, "x"), Error.Busy)
	expect_message(t, "database is locked")
}
