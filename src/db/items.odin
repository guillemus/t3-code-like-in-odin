package db

import "base:runtime"
import "core:log"
import "libs:dsql"

Item_Kind :: enum {
	User,
	Assistant,
	Tool,
	Error,
	Stopped,
	Queued,
}

// One entry of a thread's timeline. A turn groups the items of one user message and its reply;
// queued messages are turn 0 until they're sent.
Item :: struct {
	id:          i64,
	thread:      i64,
	turn:        i64,
	kind:        Item_Kind,
	body:        string,
	tool_name:   string,
	tool_use_id: string,
	result:      string,
	failed:      bool,
	created_at:  i64,
}

@(private = "file")
kind_names := [Item_Kind]string {
	.User      = "user",
	.Assistant = "assistant",
	.Tool      = "tool",
	.Error     = "error",
	.Stopped   = "stopped",
	.Queued    = "queued",
}

item_add :: proc(
	thread, turn: i64,
	kind: Item_Kind,
	body: string,
	tool_name := "",
	tool_use_id := "",
	result := "",
	failed := false,
) -> (
	id: i64,
	err: Error,
) {
	query :: `
		INSERT INTO items (thread, turn, kind, body, tool_name, tool_use_id, result, failed, created_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`

	return dsql.insert(
		conn,
		query,
		thread,
		turn,
		kind_names[kind],
		body,
		tool_name,
		tool_use_id,
		result,
		failed,
		now_unix(),
	)
}

// Sets the result of the tool call tool_use_id in thread.
item_set_result :: proc(thread: i64, tool_use_id, result: string, failed: bool) -> Error {
	query :: `
		UPDATE items
		SET result = ?, failed = ?
		WHERE thread = ? AND kind = 'tool' AND tool_use_id = ?`

	return dsql.exec(conn, query, result, failed, thread, tool_use_id)
}

item_delete :: proc(id: i64) -> Error {
	query :: `
		DELETE FROM items
		WHERE id = ?`

	return dsql.exec(conn, query, id)
}

// The turn after the thread's last one; 1 when it has none.
item_turn_next :: proc(thread: i64) -> (turn: i64, err: Error) {
	query :: `
		SELECT coalesce(max(turn), 0) + 1
		FROM items
		WHERE thread = ?`

	err = dsql.get(conn, &turn, query, thread)
	return turn, err
}

// Every item of the last turns turns, oldest first. Queued items aren't in a turn.
items_latest :: proc(thread: i64, turns: int, allocator := context.allocator) -> ([]Item, Error) {
	query :: `
		SELECT id, thread, turn, kind, body, tool_name, tool_use_id, result, failed, created_at
		FROM items
		WHERE thread = ? AND turn IN (
			SELECT DISTINCT turn
			FROM items
			WHERE thread = ? AND turn > 0
			ORDER BY turn DESC
			LIMIT ?
		)
		ORDER BY turn, id`

	return item_select(allocator, query, thread, thread, turns)
}

// Every item of the turns turns before turn, oldest first: empty once there are none left.
items_before :: proc(thread, turn: i64, turns: int, allocator := context.allocator) -> ([]Item, Error) {
	query :: `
		SELECT id, thread, turn, kind, body, tool_name, tool_use_id, result, failed, created_at
		FROM items
		WHERE thread = ? AND turn IN (
			SELECT DISTINCT turn
			FROM items
			WHERE thread = ? AND turn > 0 AND turn < ?
			ORDER BY turn DESC
			LIMIT ?
		)
		ORDER BY turn, id`

	return item_select(allocator, query, thread, thread, turn, turns)
}

items_queued :: proc(thread: i64, allocator := context.allocator) -> ([]Item, Error) {
	query :: `
		SELECT id, thread, turn, kind, body, tool_name, tool_use_id, result, failed, created_at
		FROM items
		WHERE thread = ? AND kind = ?
		ORDER BY id`

	return item_select(allocator, query, thread, kind_names[.Queued])
}

// Reads the rows of an items query. The kind is TEXT, which dsql can't read into the enum, so the
// rows go through Item_Row first; their strings are allocated in allocator and shared with the
// result.
@(private = "file")
item_select :: proc(allocator: runtime.Allocator, query: string, args: ..any) -> (items: []Item, err: Error) {
	rows := make([dynamic]Item_Row, allocator)
	defer delete(rows)
	dsql.select(conn, &rows, query, ..args) or_return

	items = make([]Item, len(rows), allocator)
	for row, i in rows {
		kind, known := kind_from_name(row.kind)
		if !known {
			log.errorf("item %d has the kind %q", row.id, row.kind)
			return nil, .Scan
		}

		items[i] = Item {
			id          = row.id,
			thread      = row.thread,
			turn        = row.turn,
			kind        = kind,
			body        = row.body,
			tool_name   = row.tool_name,
			tool_use_id = row.tool_use_id,
			result      = row.result,
			failed      = row.failed,
			created_at  = row.created_at,
		}
	}

	return items, nil
}

@(private = "file")
kind_from_name :: proc(name: string) -> (Item_Kind, bool) {
	for kind in Item_Kind {
		if kind_names[kind] == name do return kind, true
	}

	return .User, false
}
