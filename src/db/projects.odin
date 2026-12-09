package db

import "core:path/filepath"
import "libs:dsql"

// A folder the user works in. The name is the folder's last path element.
Project :: Project_Row

// Adds the folder at path, or returns the id of the project already there.
project_add :: proc(path: string) -> (id: i64, err: Error) {
	insert :: `
		INSERT INTO projects (name, path, created_at)
		VALUES (?, ?, ?)
		ON CONFLICT (path) DO NOTHING`
	find :: `
		SELECT id
		FROM projects
		WHERE path = ?`

	dsql.exec(conn, insert, filepath.base(path), path, now_unix()) or_return
	err = dsql.get(conn, &id, find, path)
	return id, err
}

project_list :: proc(allocator := context.allocator) -> ([]Project, Error) {
	query :: `
		SELECT id, name, path, created_at
		FROM projects
		ORDER BY name COLLATE NOCASE, id`

	projects := make([dynamic]Project, allocator)
	if err := dsql.select(conn, &projects, query); err != nil {
		delete(projects)
		return nil, err
	}

	return projects[:], nil
}

project_get :: proc(id: i64, allocator := context.allocator) -> (Project, Error) {
	query :: `
		SELECT id, name, path, created_at
		FROM projects
		WHERE id = ?`

	project: Project
	err := dsql.get(conn, &project, query, id, allocator = allocator)
	return project, err
}
