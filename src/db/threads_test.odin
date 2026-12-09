#+test
package db

import "core:testing"
import "libs:dsql"

// A project with one thread in it, for the tests that need a thread to act on.
@(private)
seed_thread :: proc(t: ^testing.T) -> i64 {
	project, project_err := project_add("/work/app")
	testing.expect_value(t, project_err, Error.None)

	thread, err := thread_create(project, "First", "opus", "high")
	testing.expect_value(t, err, Error.None)
	return thread
}

@(test)
test_create_starts_empty_and_unsettled :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	got, err := thread_get(thread, context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, got.title, "First")
	testing.expect_value(t, got.model, "opus")
	testing.expect_value(t, got.effort, "high")
	testing.expect_value(t, got.session_id, "")
	testing.expect_value(t, got.status, "")
	testing.expect_value(t, got.draft, "")
	_, settled := got.settled_at.?
	testing.expect(t, !settled)
	_, snoozed := got.snoozed_until.?
	testing.expect(t, !snoozed)
}

@(test)
test_setters_write_their_fields :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	testing.expect_value(t, thread_set_title(thread, "Renamed"), Error.None)
	testing.expect_value(t, thread_set_session(thread, "sess-1"), Error.None)
	testing.expect_value(t, thread_set_model(thread, "sonnet", "low"), Error.None)
	testing.expect_value(t, thread_set_status(thread, "done"), Error.None)
	testing.expect_value(t, thread_set_draft(thread, "half a sentence"), Error.None)
	testing.expect_value(t, thread_settle(thread, 100), Error.None)
	testing.expect_value(t, thread_snooze(thread, 200), Error.None)

	got, err := thread_get(thread, context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, got.title, "Renamed")
	testing.expect_value(t, got.session_id, "sess-1")
	testing.expect_value(t, got.model, "sonnet")
	testing.expect_value(t, got.effort, "low")
	testing.expect_value(t, got.status, "done")
	testing.expect_value(t, got.draft, "half a sentence")
	settled_at, _ := got.settled_at.?
	snoozed_until, _ := got.snoozed_until.?
	testing.expect_value(t, settled_at, 100)
	testing.expect_value(t, snoozed_until, 200)

	testing.expect_value(t, thread_settle(thread, nil), Error.None)
	testing.expect_value(t, thread_snooze(thread, nil), Error.None)
	got, _ = thread_get(thread, context.temp_allocator)
	_, settled := got.settled_at.?
	testing.expect(t, !settled)
	_, snoozed := got.snoozed_until.?
	testing.expect(t, !snoozed)
}

@(test)
test_draft_does_not_bump_updated_at :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	testing.expect_value(t, dsql.exec(conn, `UPDATE threads SET updated_at = 5 WHERE id = ?`, thread), Error.None)

	testing.expect_value(t, thread_set_draft(thread, "typing"), Error.None)
	got, _ := thread_get(thread, context.temp_allocator)
	testing.expect_value(t, got.updated_at, 5)
	testing.expect_value(t, got.draft, "typing")

	testing.expect_value(t, thread_touch(thread), Error.None)
	got, _ = thread_get(thread, context.temp_allocator)
	testing.expect(t, got.updated_at > 5)
}

@(test)
test_list_is_the_most_recently_updated_first :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	project, _ := project_add("/work/app")
	a, _ := thread_create(project, "a", "", "")
	b, _ := thread_create(project, "b", "", "")
	c, _ := thread_create(project, "c", "", "")
	dsql.exec(conn, `UPDATE threads SET updated_at = 10 WHERE id = ?`, a)
	dsql.exec(conn, `UPDATE threads SET updated_at = 30 WHERE id = ?`, b)
	dsql.exec(conn, `UPDATE threads SET updated_at = 20 WHERE id = ?`, c)

	threads, err := thread_list(context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, len(threads), 3)
	testing.expect_value(t, threads[0].id, b)
	testing.expect_value(t, threads[1].id, c)
	testing.expect_value(t, threads[2].id, a)
}

@(test)
test_delete_takes_the_items_with_it :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	item_add(thread, 1, .User, "hi")
	item_add(thread, 1, .Assistant, "hello")
	testing.expect_value(t, thread_delete(thread), Error.None)

	_, err := thread_get(thread)
	testing.expect_value(t, err, Error.No_Rows)
	left: i64
	dsql.get(conn, &left, `SELECT count(*) FROM items`)
	testing.expect_value(t, left, 0)
}
