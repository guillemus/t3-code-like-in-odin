#+test
package db

import "core:testing"

@(test)
test_unset_pref_is_empty_not_an_error :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	value, err := pref_get("enter_steers", context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, value, "")
}

@(test)
test_set_pref_overwrites_the_value :: proc(t: ^testing.T) {
	open_memory(t)
	defer close()

	testing.expect_value(t, pref_set("enter_steers", "true"), Error.None)
	testing.expect_value(t, pref_set("enter_steers", "false"), Error.None)

	value, err := pref_get("enter_steers", context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, value, "false")
}
