#+test
package db

import "base:runtime"
import "core:testing"
import "libs:dsql"

@(private = "file")
version_now :: proc() -> int {
	version, err := schema_version()
	assert(err == nil)
	return version
}

@(private = "file")
count :: proc(query: string, args: ..any) -> i64 {
	rows: i64
	dsql.get(conn, &rows, query, ..args)
	return rows
}

@(private = "file")
run :: proc(sql: string) {
	dsql.exec_script(conn, sql)
}

@(private = "file")
has_column :: proc(table, column: string) -> bool {
	return count(`SELECT count(*) FROM pragma_table_info(?) WHERE name = ?`, table, column) == 1
}

// Swaps in sql as the only step; the result puts the shipped steps back.
@(private = "file")
added_step: [1]string

@(private = "file")
with_step :: proc(sql: string) -> []string {
	shipped := steps
	added_step[0] = sql
	steps = added_step[:]
	return shipped
}

@(test)
test_new_database_is_the_schema_at_the_latest_version :: proc(t: ^testing.T) {
	shipped := with_step(`ALTER TABLE projects ADD COLUMN later TEXT`)
	defer steps = shipped

	open_memory(t)
	defer close()

	testing.expect_value(t, version_now(), 1)
	testing.expect(t, has_column("threads", "draft"))
	testing.expect(t, !has_column("projects", "later"))
}

@(test)
test_old_database_runs_the_steps_it_missed :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	run(`INSERT INTO projects (id, name, path, created_at) VALUES (7, 'kept', '/kept', 0)`)
	shipped := with_step(`ALTER TABLE projects ADD COLUMN later TEXT`)
	defer steps = shipped

	testing.expect(t, migrate(":memory:") == nil)
	testing.expect_value(t, version_now(), 1)
	testing.expect(t, has_column("projects", "later"))
	testing.expect_value(t, count(`SELECT count(*) FROM projects WHERE id = 7`), 1)
}

@(test)
test_newer_database_is_refused :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	open_memory(t)
	defer close()

	run(`PRAGMA user_version = 99`)
	migrate_err := migrate(":memory:")
	schema_err, is_schema_err := migrate_err.(Schema_Error)
	testing.expect(t, is_schema_err && schema_err == .Too_New)
	testing.expect_value(t, version_now(), 99)
}

@(test)
test_failed_step_changes_nothing :: proc(t: ^testing.T) {
	context.logger = runtime.default_logger()
	open_memory(t)
	defer close()

	shipped := with_step(`ALTER TABLE projects ADD COLUMN half TEXT; CREATE TABLE broken (;`)
	defer steps = shipped

	testing.expect(t, migrate(":memory:") != nil)
	testing.expect_value(t, version_now(), 0)
	testing.expect(t, !has_column("projects", "half"))
}
