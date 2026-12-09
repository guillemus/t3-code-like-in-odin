package db

import "libs:dsql"

// One conversation with Claude Code in a project. settled_at and snoozed_until place it in the list.
Thread :: Thread_Row

// The setters don't bump updated_at: thread_touch does, when the user has done something.
thread_create :: proc(project: i64, title, model, effort: string) -> (id: i64, err: Error) {
	query :: `
		INSERT INTO threads (project, title, model, effort, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?)`

	now := now_unix()
	return dsql.insert(conn, query, project, title, model, effort, now, now)
}

// Every thread, the most recently updated first.
thread_list :: proc(allocator := context.allocator) -> ([]Thread, Error) {
	query :: `
		SELECT id, project, title, session_id, model, effort, status, draft, created_at, updated_at,
			settled_at, snoozed_until
		FROM threads
		ORDER BY updated_at DESC, id DESC`

	threads := make([dynamic]Thread, allocator)
	if err := dsql.select(conn, &threads, query); err != nil {
		delete(threads)
		return nil, err
	}

	return threads[:], nil
}

thread_get :: proc(id: i64, allocator := context.allocator) -> (Thread, Error) {
	query :: `
		SELECT id, project, title, session_id, model, effort, status, draft, created_at, updated_at,
			settled_at, snoozed_until
		FROM threads
		WHERE id = ?`

	thread: Thread
	err := dsql.get(conn, &thread, query, id, allocator = allocator)
	return thread, err
}

thread_set_title :: proc(id: i64, title: string) -> Error {
	query :: `
		UPDATE threads
		SET title = ?
		WHERE id = ?`

	return dsql.exec(conn, query, title, id)
}

thread_set_session :: proc(id: i64, session_id: string) -> Error {
	query :: `
		UPDATE threads
		SET session_id = ?
		WHERE id = ?`

	return dsql.exec(conn, query, session_id, id)
}

thread_set_model :: proc(id: i64, model, effort: string) -> Error {
	query :: `
		UPDATE threads
		SET model = ?, effort = ?
		WHERE id = ?`

	return dsql.exec(conn, query, model, effort, id)
}

thread_set_draft :: proc(id: i64, draft: string) -> Error {
	query :: `
		UPDATE threads
		SET draft = ?
		WHERE id = ?`

	return dsql.exec(conn, query, draft, id)
}

// status is "", "done" (finished, not yet seen) or "failed".
thread_set_status :: proc(id: i64, status: string) -> Error {
	query :: `
		UPDATE threads
		SET status = ?
		WHERE id = ?`

	return dsql.exec(conn, query, status, id)
}

thread_touch :: proc(id: i64) -> Error {
	query :: `
		UPDATE threads
		SET updated_at = ?
		WHERE id = ?`

	return dsql.exec(conn, query, now_unix(), id)
}

// nil unsettles the thread.
thread_settle :: proc(id: i64, at: Maybe(i64)) -> Error {
	query :: `
		UPDATE threads
		SET settled_at = ?
		WHERE id = ?`

	return dsql.exec(conn, query, at, id)
}

// nil wakes the thread.
thread_snooze :: proc(id: i64, until: Maybe(i64)) -> Error {
	query :: `
		UPDATE threads
		SET snoozed_until = ?
		WHERE id = ?`

	return dsql.exec(conn, query, until, id)
}

thread_delete :: proc(id: i64) -> (err: Error) {
	delete_items :: `
		DELETE FROM items
		WHERE thread = ?`
	delete_thread :: `
		DELETE FROM threads
		WHERE id = ?`

	begin() or_return
	defer if err != nil do rollback()

	dsql.exec(conn, delete_items, id) or_return
	dsql.exec(conn, delete_thread, id) or_return
	return commit()
}
