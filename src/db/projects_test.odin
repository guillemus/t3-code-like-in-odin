#+test
package db

import "core:testing"

@(test)
test_add_names_the_project_by_its_folder :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	id, err := project_add("/Users/me/code/shop")
	testing.expect_value(t, err, Error.None)

	project, get_err := project_get(id, context.temp_allocator)
	testing.expect_value(t, get_err, Error.None)
	testing.expect_value(t, project.name, "shop")
	testing.expect_value(t, project.path, "/Users/me/code/shop")
}

@(test)
test_add_of_a_known_path_returns_its_id :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	first, _ := project_add("/a/shop")
	again, err := project_add("/a/shop")
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, again, first)

	other, _ := project_add("/b/shop")
	testing.expect(t, other != first)

	projects, list_err := project_list(context.temp_allocator)
	testing.expect_value(t, list_err, Error.None)
	testing.expect_value(t, len(projects), 2)
}

@(test)
test_list_is_by_name :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	project_add("/x/beta")
	project_add("/x/Alpha")
	project_add("/x/gamma")

	projects, err := project_list(context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, len(projects), 3)
	testing.expect_value(t, projects[0].name, "Alpha")
	testing.expect_value(t, projects[1].name, "beta")
	testing.expect_value(t, projects[2].name, "gamma")
}
