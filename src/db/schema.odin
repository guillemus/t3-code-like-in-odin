package db

// Every table of schema.sql as a struct, column for column and in the same order, so the shape of
// the data reads in one place. A nullable column is a Maybe. schema_test.odin fails when the two
// drift apart: change both together. Item_Row keeps kind as TEXT; Item (items.odin) has the enum.

Project_Row :: struct {
	id:         i64,
	name:       string,
	path:       string,
	created_at: i64,
}

Thread_Row :: struct {
	id:            i64,
	project:       i64,
	title:         string,
	session_id:    string,
	model:         string,
	effort:        string,
	status:        string,
	draft:         string,
	created_at:    i64,
	updated_at:    i64,
	settled_at:    Maybe(i64),
	snoozed_until: Maybe(i64),
}

Item_Row :: struct {
	id:          i64,
	thread:      i64,
	turn:        i64,
	kind:        string,
	body:        string,
	tool_name:   string,
	tool_use_id: string,
	result:      string,
	failed:      bool,
	created_at:  i64,
}

Pref_Row :: struct {
	key:   string,
	value: string,
}

// Each table and its struct, for schema_test.odin.
@(private, rodata)
schema_rows := [?]struct {
	table: string,
	row:   typeid,
}{{"projects", Project_Row}, {"threads", Thread_Row}, {"items", Item_Row}, {"prefs", Pref_Row}}
