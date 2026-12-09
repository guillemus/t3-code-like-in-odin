package db

import "libs:dsql"

// The value of key, "" when it's unset.
pref_get :: proc(key: string, allocator := context.allocator) -> (string, Error) {
	query :: `
		SELECT value
		FROM prefs
		WHERE key = ?`

	value: string
	err := dsql.get(conn, &value, query, key, allocator = allocator)
	if err == .No_Rows do return "", nil

	return value, err
}

pref_set :: proc(key, value: string) -> Error {
	query :: `
		INSERT INTO prefs (key, value)
		VALUES (?, ?)
		ON CONFLICT (key) DO UPDATE SET value = excluded.value`

	return dsql.exec(conn, query, key, value)
}
