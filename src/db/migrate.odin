package db

import "core:fmt"
import "core:log"
import "libs:dsql"

@(private)
SCHEMA :: #load("schema.sql", string)

// Each step takes the database one version up. Append; never edit a shipped step.
@(private, rodata)
migrations := [?]string{}

@(private)
steps: []string = migrations[:]

@(private)
schema_version :: proc() -> (int, Error) {
	version: int
	err := dsql.get(conn, &version, `PRAGMA user_version`)
	return version, err
}

// Makes an empty database at the schema, runs the steps an older one missed and refuses a newer
// one. Each step is a transaction of its own.
@(private)
migrate :: proc(file_path: string) -> Open_Error {
	version := schema_version() or_return
	empty := schema_empty() or_return
	if version == len(steps) && !empty do return nil

	dsql.exec(conn, `PRAGMA foreign_keys = OFF`) or_return
	steps_err := migrate_steps(file_path)
	keys_err := dsql.exec(conn, `PRAGMA foreign_keys = ON`)

	if steps_err != nil do return steps_err

	return keys_err
}

@(private = "file")
migrate_steps :: proc(file_path: string) -> Open_Error {
	for {
		begin() or_return

		done, step_err := migrate_next(file_path)
		if step_err != nil {
			if dsql.transaction_active(conn) do rollback()

			return step_err
		}

		commit() or_return
		if done do return nil
	}
}

// Takes the database one step closer to the schema, in the open transaction: done once it's there.
@(private = "file")
migrate_next :: proc(file_path: string) -> (done: bool, err: Open_Error) {
	version := schema_version() or_return
	if version > len(steps) {
		log.errorf("%s is at version %d, this build reads up to %d; update the app", file_path, version, len(steps))
		return false, Schema_Error.Too_New
	}

	empty := schema_empty() or_return
	if empty {
		if create_err := dsql.exec_script(conn, SCHEMA); create_err != nil {
			log.errorf("%s: can't create the database", file_path)
			return false, create_err
		}

		latest_version := fmt.tprintf("PRAGMA user_version = %d", len(steps))
		dsql.exec(conn, latest_version) or_return
		return true, nil
	}

	if version == len(steps) do return true, nil

	step_err := dsql.exec_script(conn, steps[version])
	if step_err == nil do step_err = keys_check()

	if step_err != nil {
		log.errorf("%s: migration %d failed, the database is left at version %d", file_path, version + 1, version)
		return false, step_err
	}

	next_version := fmt.tprintf("PRAGMA user_version = %d", version + 1)
	dsql.exec(conn, next_version) or_return
	return false, nil
}

@(private)
schema_empty :: proc() -> (bool, Error) {
	query :: `
		SELECT count(*)
		FROM sqlite_schema
		WHERE type = 'table'`

	table_count: int
	err := dsql.get(conn, &table_count, query)
	return table_count == 0, err
}

// .Foreign_Key when a row points at one that doesn't exist.
@(private)
keys_check :: proc() -> Error {
	query :: `
		SELECT count(*)
		FROM pragma_foreign_key_check`

	broken_rows: int
	dsql.get(conn, &broken_rows, query) or_return
	if broken_rows == 0 do return nil

	log.errorf("%d rows point at rows that don't exist", broken_rows)
	return .Foreign_Key
}
