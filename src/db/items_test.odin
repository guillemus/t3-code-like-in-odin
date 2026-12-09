#+test
package db

import "core:fmt"
import "core:testing"

// Adds count assistant items to turn, with bodies "turn.index".
@(private = "file")
add_turn :: proc(t: ^testing.T, thread, turn: i64, count: int) {
	for i in 0 ..< count {
		_, err := item_add(thread, turn, .Assistant, fmt.tprintf("%d.%d", turn, i))
		testing.expect_value(t, err, Error.None)
	}
}

// Turns of 1, 40, 2, 1 and 3 items, so a page of two turns is not two pages of rows.
@(private = "file")
add_uneven_turns :: proc(t: ^testing.T, thread: i64) {
	add_turn(t, thread, 1, 1)
	add_turn(t, thread, 2, 40)
	add_turn(t, thread, 3, 2)
	add_turn(t, thread, 4, 1)
	add_turn(t, thread, 5, 3)
}

@(test)
test_latest_takes_whole_turns_oldest_first :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	add_uneven_turns(t, thread)

	last_two, err := items_latest(thread, 2, context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, len(last_two), 4)
	testing.expect_value(t, last_two[0].turn, 4)
	testing.expect_value(t, last_two[3].body, "5.2")

	last_three, _ := items_latest(thread, 3, context.temp_allocator)
	testing.expect_value(t, len(last_three), 6)
	testing.expect_value(t, last_three[0].turn, 3)

	everything, _ := items_latest(thread, 10, context.temp_allocator)
	testing.expect_value(t, len(everything), 47)
	testing.expect_value(t, everything[0].body, "1.0")
	testing.expect_value(t, everything[46].body, "5.2")
}

@(test)
test_before_pages_back_through_the_turns :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	add_uneven_turns(t, thread)

	before_four, err := items_before(thread, 4, 2, context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, len(before_four), 42)
	testing.expect_value(t, before_four[0].body, "2.0")
	testing.expect_value(t, before_four[41].body, "3.1")

	before_two, _ := items_before(thread, 2, 5, context.temp_allocator)
	testing.expect_value(t, len(before_two), 1)
	testing.expect_value(t, before_two[0].turn, 1)

	none, none_err := items_before(thread, 1, 5, context.temp_allocator)
	testing.expect_value(t, none_err, Error.None)
	testing.expect_value(t, len(none), 0)
}

@(test)
test_empty_thread_has_no_turns :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	latest, err := items_latest(thread, 5, context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, len(latest), 0)

	before, before_err := items_before(thread, 1, 5, context.temp_allocator)
	testing.expect_value(t, before_err, Error.None)
	testing.expect_value(t, len(before), 0)

	queued, queued_err := items_queued(thread, context.temp_allocator)
	testing.expect_value(t, queued_err, Error.None)
	testing.expect_value(t, len(queued), 0)
}

@(test)
test_turn_next_follows_the_last_turn :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	first, first_err := item_turn_next(thread)
	testing.expect_value(t, first_err, Error.None)
	testing.expect_value(t, first, 1)

	add_turn(t, thread, 1, 1)
	add_turn(t, thread, 2, 3)
	next, _ := item_turn_next(thread)
	testing.expect_value(t, next, 3)
}

@(test)
test_queued_items_are_outside_the_turns :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	add_turn(t, thread, 1, 2)
	item_add(thread, 0, .Queued, "first later")
	item_add(thread, 0, .Queued, "second later")

	latest, _ := items_latest(thread, 5, context.temp_allocator)
	testing.expect_value(t, len(latest), 2)

	queued, err := items_queued(thread, context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, len(queued), 2)
	testing.expect_value(t, queued[0].body, "first later")
	testing.expect_value(t, queued[1].body, "second later")
	testing.expect_value(t, queued[1].kind, Item_Kind.Queued)

	next, _ := item_turn_next(thread)
	testing.expect_value(t, next, 2)
}

@(test)
test_every_kind_reads_back_as_itself :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	for kind in Item_Kind {
		item_add(thread, 1, kind, "x")
	}

	latest, err := items_latest(thread, 1, context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, len(latest), len(Item_Kind))
	for item, i in latest {
		testing.expect_value(t, item.kind, Item_Kind(i))
	}
}

@(test)
test_set_result_finds_the_tool_call :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	item_add(thread, 1, .Tool, `{"path":"a"}`, tool_name = "Read", tool_use_id = "u1")
	item_add(thread, 1, .Tool, `{}`, tool_name = "Bash", tool_use_id = "u2")
	testing.expect_value(t, item_set_result(thread, "u1", "contents", false), Error.None)

	latest, _ := items_latest(thread, 1, context.temp_allocator)
	testing.expect_value(t, latest[0].tool_name, "Read")
	testing.expect_value(t, latest[0].result, "contents")
	testing.expect_value(t, latest[0].failed, false)
	testing.expect_value(t, latest[1].result, "")

	testing.expect_value(t, item_set_result(thread, "u2", "boom", true), Error.None)
	latest, _ = items_latest(thread, 1, context.temp_allocator)
	testing.expect_value(t, latest[1].result, "boom")
	testing.expect_value(t, latest[1].failed, true)
}

@(test)
test_delete_removes_one_item :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	thread := seed_thread(t)
	id, _ := item_add(thread, 1, .User, "hi")
	item_add(thread, 1, .Assistant, "hello")
	testing.expect_value(t, item_delete(id), Error.None)

	latest, _ := items_latest(thread, 1, context.temp_allocator)
	testing.expect_value(t, len(latest), 1)
	testing.expect_value(t, latest[0].body, "hello")
}

@(test)
test_items_stay_in_their_thread :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	mine := seed_thread(t)
	other := seed_thread(t)
	add_turn(t, mine, 1, 2)
	add_turn(t, other, 1, 5)

	latest, _ := items_latest(thread = mine, turns = 1, allocator = context.temp_allocator)
	testing.expect_value(t, len(latest), 2)
	next, _ := item_turn_next(mine)
	testing.expect_value(t, next, 2)
}
