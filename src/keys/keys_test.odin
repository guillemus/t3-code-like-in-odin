package keys

import os "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import dui "libs:dui"

GOLDEN_SETTLE_RULES :: `[
  {
    "key": "mod+shift+s",
    "command": "-thread.settle"
  },
  {
    "key": "mod+shift+x",
    "command": "thread.settle"
  }
]
`

temp_config :: proc() -> (dir, path: string) {
	dir, _ = os.make_directory_temp("", "keys-test", context.temp_allocator)
	path, _ = filepath.join({dir, "keybindings.json"}, context.temp_allocator)
	return
}

write_config :: proc(t: ^testing.T, path, content: string) {
	err := os.write_entire_file_from_string(path, content)
	testing.expectf(t, err == nil, "write %s: %v", path, err)
}

chord_of :: proc(t: ^testing.T, text: string, loc := #caller_location) -> Chord {
	chord, ok := chord_parse(text)
	testing.expectf(t, ok, "chord %q should parse", text, loc = loc)
	return chord
}

expect_resolve :: proc(
	t: ^testing.T,
	km: ^Keymap,
	text: string,
	ctx: Context,
	want: Maybe(Command),
	loc := #caller_location,
) {
	command, found := resolve(km, chord_of(t, text, loc), ctx)
	if expected, has := want.?; has {
		testing.expectf(
			t,
			found && command == expected,
			"%s: want %v, got %v (found %v)",
			text,
			expected,
			command,
			found,
			loc = loc,
		)
	} else {
		testing.expectf(t, !found, "%s: want no binding, got %v", text, command, loc = loc)
	}
}

@(test)
test_chord_round_trip :: proc(t: ^testing.T) {
	cases := [?][2]string {
		{"mod+n", "mod+n"},
		{"MOD+SHIFT+S", "mod+shift+s"},
		{"cmd+alt+down", "mod+alt+down"},
		{"ctrl+alt+shift+left", "ctrl+alt+shift+left"},
		{"mod+comma", "mod+comma"},
		{"shift+f10", "shift+f10"},
		{"alt+7", "alt+7"},
		{"option+pageup", "alt+pageup"},
		{"escape", "escape"},
		{"mod+shift+enter", "mod+shift+enter"},
	}
	for c in cases {
		chord, ok := chord_parse(c[0])
		testing.expectf(t, ok, "parse %q", c[0])
		testing.expect_value(t, chord_format(chord), c[1])
		again, _ := chord_parse(chord_format(chord))
		testing.expect_value(t, again, chord)
	}
	testing.expect_value(t, chord_of(t, "meta+k"), chord_of(t, "mod+k"))
}

@(test)
test_chord_parse_rejects :: proc(t: ^testing.T) {
	bad := [?]string{"", "mod+", "mod+foo", "s+t", "mod+shift", "+s", "mod+s+t", "mod++s", "mod+mod"}
	for text in bad {
		_, ok := chord_parse(text)
		testing.expectf(t, !ok, "%q should not parse", text)
	}
}

@(test)
test_chord_display :: proc(t: ^testing.T) {
	testing.expect_value(t, chord_display(chord_of(t, "mod+shift+s")), "⌘⇧S")
	testing.expect_value(t, chord_display(chord_of(t, "mod+alt+down")), "⌘⌥↓")
	testing.expect_value(t, chord_display(chord_of(t, "enter")), "↵")
	testing.expect_value(t, chord_display(chord_of(t, "ctrl+alt+shift+left")), "⌃⌥⇧←")
}

@(test)
test_when_eval :: proc(t: ^testing.T) {
	cases := [?]struct {
		expr: string,
		ctx:  Context,
		want: bool,
	} {
		{"composerFocus && !turnRunning", {composer_focus = true}, true},
		{"composerFocus && !turnRunning", {composer_focus = true, turn_running = true}, false},
		{"textFocus || turnRunning", {text_focus = true}, true},
		{"!(textFocus || turnRunning) && composerFocus", {composer_focus = true}, true},
		{"!(textFocus || turnRunning) && composerFocus", {composer_focus = true, text_focus = true}, false},
		{"composerFocus || turnRunning && textFocus", {turn_running = true}, false},
		{"composerFocus || turnRunning && textFocus", {composer_focus = true}, true},
	}
	for c in cases {
		got, ok := when_eval(c.expr, c.ctx)
		testing.expectf(t, ok, "%q should evaluate", c.expr)
		testing.expectf(t, got == c.want, "%q: want %v", c.expr, c.want)
	}
	bad := [?]string {
		"",
		"foo",
		"composerFocus &&",
		"(composerFocus",
		"composerFocus turnRunning",
		"!",
		"composerFocus)",
	}
	for expr in bad {
		testing.expectf(t, !when_valid(expr), "%q should be invalid", expr)
	}
	testing.expect(t, when_overlap("composerFocus", "textFocus"))
	testing.expect(t, when_overlap("", "turnRunning"))
	testing.expect(t, !when_overlap("turnRunning", "!turnRunning"))
}

@(test)
test_defaults :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	km, problems := load(path)
	defer destroy(&km)
	testing.expect_value(t, len(problems), 0)
	testing.expect(t, !km.exists)

	for d in DEFAULTS {
		_, ok := chord_parse(d.key)
		testing.expectf(t, ok, "default %s should parse", d.key)
	}
	expect_resolve(t, &km, "mod+period", {turn_running = true}, Command.Thread_Stop)
	expect_resolve(t, &km, "mod+period", {}, nil)
	expect_resolve(t, &km, "enter", {composer_focus = true}, Command.Composer_Send)
	expect_resolve(t, &km, "enter", {}, nil)
	expect_resolve(t, &km, "mod+enter", {composer_focus = true, turn_running = true}, Command.Composer_Send_Alternate)
	expect_resolve(t, &km, "mod+enter", {composer_focus = true}, nil)
	expect_resolve(t, &km, "mod+n", {}, Command.Thread_New)
	testing.expect(t, is_default(&km, .Thread_Settle))
}

@(test)
test_last_rule_wins :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	write_config(
		t,
		path,
		`[
  {"key": "mod+n", "command": "thread.settle"},
  {"key": "mod+x", "command": "composer.focus", "when": "composerFocus"},
  {"key": "mod+x", "command": "sidebar.toggle", "when": "turnRunning"}
]`,
	)
	km, problems := load(path)
	defer destroy(&km)
	testing.expect_value(t, len(problems), 0)
	expect_resolve(t, &km, "mod+n", {}, Command.Thread_Settle)
	expect_resolve(t, &km, "mod+x", {composer_focus = true}, Command.Composer_Focus)
	expect_resolve(t, &km, "mod+x", {turn_running = true}, Command.Sidebar_Toggle)
	expect_resolve(t, &km, "mod+x", {composer_focus = true, turn_running = true}, Command.Sidebar_Toggle)
	expect_resolve(t, &km, "mod+x", {}, nil)
	testing.expect_value(t, len(effective(&km, .Thread_New)), 1)
}

@(test)
test_removal :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	write_config(
		t,
		path,
		`[
  {"key": "mod+period", "command": "-thread.stop"},
  {"key": "mod+n", "command": "thread.settle"},
  {"key": "mod+n", "command": "-thread.new"},
  {"key": "mod+shift+s", "command": "-thread.settle"},
  {"key": "mod+shift+s", "command": "thread.settle", "when": "textFocus"}
]`,
	)
	km, problems := load(path)
	defer destroy(&km)
	testing.expect_value(t, len(problems), 0)
	expect_resolve(t, &km, "mod+period", {turn_running = true}, nil)
	expect_resolve(t, &km, "mod+n", {}, Command.Thread_Settle)
	testing.expect_value(t, len(effective(&km, .Thread_New)), 0)
	testing.expect_value(t, len(effective(&km, .Thread_Settle)), 2)
	expect_resolve(t, &km, "mod+shift+s", {text_focus = true}, Command.Thread_Settle)
	expect_resolve(t, &km, "mod+shift+s", {}, nil)
}

@(test)
test_bad_rules_are_skipped :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	write_config(
		t,
		path,
		`[
  {"key": "mod+q", "command": "sidebar.toggle"},
  {"key": "mod+x", "command": "thread.foo"},
  {"key": "mod+y+z", "command": "sidebar.toggle"},
  "oops",
  {"key": "mod+y", "command": "sidebar.toggle", "when": "nope"},
  {"key": "mod+y", "command": "-sidebar.toggle", "when": "turnRunning"},
  {"command": "sidebar.toggle"},
  {"key": "mod+y", "command": "sidebar.toggle", "when": 3}
]`,
	)
	km, problems := load(path)
	defer destroy(&km)
	testing.expect_value(t, len(problems), 7)
	if len(problems) == 7 {
		testing.expect_value(t, problems[0], "keybindings.json: rule 2: unknown command thread.foo")
		testing.expect(t, strings.has_prefix(problems[1], "keybindings.json: rule 3: invalid key"))
		testing.expect_value(t, problems[2], "keybindings.json: rule 4: expected an object")
	}
	expect_resolve(t, &km, "mod+q", {}, Command.Sidebar_Toggle)
	expect_resolve(t, &km, "mod+y", {turn_running = true}, nil)
}

@(test)
test_bad_json_means_defaults :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	write_config(t, path, `[{"key": "mod+n",`)
	km, problems := load(path)
	defer destroy(&km)
	testing.expect_value(t, len(problems), 1)
	testing.expect(t, strings.has_prefix(problems[0], "keybindings.json: invalid JSON"))
	expect_resolve(t, &km, "mod+n", {}, Command.Thread_New)

	time.sleep(20 * time.Millisecond)
	write_config(t, path, `{}`)
	reload_changed := reload(&km, path)
	testing.expect(t, reload_changed)
	testing.expect_value(t, len(km.problems), 1)
	testing.expect_value(t, km.problems[0], "keybindings.json: expected an array of rules")
}

@(test)
test_rebind_save_golden :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	km, _ := load(path)
	defer destroy(&km)

	conflicts := rebind(&km, .Thread_Settle, chord_of(t, "mod+shift+x"))
	testing.expect_value(t, len(conflicts), 0)
	testing.expect(t, save(&km, path) == nil)

	data, read_err := os.read_entire_file_from_path(path, context.temp_allocator)
	testing.expect(t, read_err == nil)
	testing.expect_value(t, string(data), GOLDEN_SETTLE_RULES)
	testing.expect(t, !os.exists(strings.concatenate({path, ".tmp"}, context.temp_allocator)))

	reloaded, problems := load(path)
	defer destroy(&reloaded)
	testing.expect_value(t, len(problems), 0)
	chords := effective(&reloaded, .Thread_Settle)
	testing.expect_value(t, len(chords), 1)
	if len(chords) == 1 do testing.expect_value(t, chords[0], chord_of(t, "mod+shift+x"))
	testing.expect(t, !is_default(&reloaded, .Thread_Settle))
}

@(test)
test_save_creates_folder :: proc(t: ^testing.T) {
	dir, _ := temp_config()
	defer _ = os.remove_all(dir)
	path, _ := filepath.join({dir, "nested", "deeper", "keybindings.json"}, context.temp_allocator)
	km, _ := load(path)
	defer destroy(&km)

	testing.expect(t, save(&km, path) == nil)
	data, _ := os.read_entire_file_from_path(path, context.temp_allocator)
	testing.expect_value(t, string(data), "[]\n")

	rebind(&km, .Settings_Open, chord_of(t, "mod+j"))
	testing.expect(t, save(&km, path) == nil)
	data, _ = os.read_entire_file_from_path(path, context.temp_allocator)
	testing.expect(t, strings.contains(string(data), "\"command\": \"settings.open\""))
}

@(test)
test_rebind_conflicts :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	km, _ := load(path)
	defer destroy(&km)

	conflicts := rebind(&km, .Thread_Settle, chord_of(t, "mod+n"))
	testing.expect(t, len(conflicts) == 1 && conflicts[0] == .Thread_New)
	expect_resolve(t, &km, "mod+n", {}, Command.Thread_Settle)
	testing.expect_value(t, len(effective(&km, .Thread_New)), 1)

	conflicts = rebind(&km, .Thread_Settle, chord_of(t, "mod+n"), true)
	testing.expect(t, len(conflicts) == 1 && conflicts[0] == .Thread_New)
	testing.expect_value(t, len(effective(&km, .Thread_New)), 0)
	testing.expect_value(t, len(effective(&km, .Thread_Settle)), 1)
}

@(test)
test_conflicts_changes_nothing :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	km, _ := load(path)
	defer destroy(&km)

	found := conflicts(&km, .Thread_Settle, chord_of(t, "mod+n"))
	testing.expect(t, len(found) == 1 && found[0] == .Thread_New)
	expect_resolve(t, &km, "mod+n", {}, Command.Thread_New)
	testing.expect_value(t, len(km.rules), 0)
}

@(test)
test_rebind_keeps_when_and_skips_disjoint :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	write_config(t, path, `[{"key": "mod+x", "command": "composer.focus", "when": "composerFocus && !turnRunning"}]`)
	km, _ := load(path)
	defer destroy(&km)

	conflicts := rebind(&km, .Thread_Stop, chord_of(t, "mod+x"))
	testing.expect_value(t, len(conflicts), 0)
	expect_resolve(t, &km, "mod+x", {composer_focus = true, turn_running = true}, Command.Thread_Stop)
	expect_resolve(t, &km, "mod+x", {composer_focus = true}, Command.Composer_Focus)
	expect_resolve(t, &km, "mod+period", {turn_running = true}, nil)

	testing.expect(t, save(&km, path) == nil)
	reloaded, problems := load(path)
	defer destroy(&reloaded)
	testing.expect_value(t, len(problems), 0)
	expect_resolve(t, &reloaded, "mod+x", {composer_focus = true, turn_running = true}, Command.Thread_Stop)
	expect_resolve(t, &reloaded, "mod+x", {composer_focus = true}, Command.Composer_Focus)
	expect_resolve(t, &reloaded, "mod+period", {turn_running = true}, nil)
}

@(test)
test_reset_and_default :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	km, _ := load(path)
	defer destroy(&km)

	testing.expect(t, is_default(&km, .Thread_Settle))
	rebind(&km, .Thread_Settle, chord_of(t, "mod+shift+x"))
	testing.expect(t, !is_default(&km, .Thread_Settle))
	rebind(&km, .Thread_Settle, chord_of(t, "mod+shift+s"))
	testing.expect(t, is_default(&km, .Thread_Settle))
	rebind(&km, .Thread_Settle, chord_of(t, "mod+shift+x"))
	reset(&km, .Thread_Settle)
	testing.expect(t, is_default(&km, .Thread_Settle))
	chords := effective(&km, .Thread_Settle)
	testing.expect_value(t, len(chords), 1)
	if len(chords) == 1 do testing.expect_value(t, chords[0], chord_of(t, "mod+shift+s"))
}

@(test)
test_reload_by_mtime :: proc(t: ^testing.T) {
	dir, path := temp_config()
	defer _ = os.remove_all(dir)
	km, _ := load(path)
	defer destroy(&km)
	testing.expect(t, !reload(&km, path))

	write_config(t, path, `[{"key": "mod+x", "command": "thread.new"}]`)
	testing.expect(t, reload(&km, path))
	expect_resolve(t, &km, "mod+x", {}, Command.Thread_New)
	testing.expect(t, !reload(&km, path))

	time.sleep(20 * time.Millisecond)
	write_config(t, path, `[{"key": "mod+x", "command": "thread.settle"}]`)
	testing.expect(t, reload(&km, path))
	expect_resolve(t, &km, "mod+x", {}, Command.Thread_Settle)

	testing.expect(t, os.remove(path) == nil)
	testing.expect(t, reload(&km, path))
	expect_resolve(t, &km, "mod+x", {}, nil)
}

@(test)
test_dui_key_names :: proc(t: ^testing.T) {
	testing.expect_value(t, chord_of(t, "f10").key, dui.Key.F10)
	testing.expect_value(t, chord_of(t, "pagedown").key, dui.Key.Page_Down)
	testing.expect_value(t, chord_of(t, "9").key, dui.Key.N9)
}
