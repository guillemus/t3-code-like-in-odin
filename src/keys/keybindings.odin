package keys

import "core:encoding/json"
import "core:fmt"
import os "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"

Rule :: struct {
	chord:   Chord,
	command: Command,
	remove:  bool,
	expr:    string, // owned; "" when absent
}

// Effective binding in resolution order (later wins). expr aliases a Rule or DEFAULTS entry.
Binding :: struct {
	chord:   Chord,
	command: Command,
	expr:    string,
}

Keymap :: struct {
	rules:    [dynamic]Rule,
	bindings: [dynamic]Binding,
	problems: [dynamic]string,
	mtime:    time.Time,
	exists:   bool,
}

// Problems are owned by the keymap and stay valid until the next reload or destroy.
load :: proc(path: string) -> (km: Keymap, problems: []string) {
	read_file(&km, path)
	rebuild(&km)
	return km, km.problems[:]
}

destroy :: proc(km: ^Keymap) {
	clear_rules(km)
	delete(km.rules)
	delete(km.bindings)
	delete(km.problems)
	km^ = {}
}

reload :: proc(km: ^Keymap, path: string) -> bool {
	mtime, err := os.last_write_time_by_name(path)
	exists := err == nil
	if exists == km.exists && (!exists || mtime == km.mtime) do return false
	clear_rules(km)
	read_file(km, path)
	rebuild(km)
	return true
}

resolve :: proc(km: ^Keymap, chord: Chord, ctx: Context) -> (Command, bool) {
	for i := len(km.bindings) - 1; i >= 0; i -= 1 {
		binding := km.bindings[i]
		if binding.chord == chord && when_true(binding.expr, ctx) do return binding.command, true
	}
	return {}, false
}

// Temp-allocated.
effective :: proc(km: ^Keymap, command: Command) -> []Chord {
	chords := make([dynamic]Chord, context.temp_allocator)
	for binding in km.bindings {
		if binding.command == command && !slice.contains(chords[:], binding.chord) {
			append(&chords, binding.chord)
		}
	}
	return chords[:]
}

is_default :: proc(km: ^Keymap, command: Command) -> bool {
	for binding in km.bindings {
		if binding.command == command && !has_default(command, binding.chord, binding.expr) do return false
	}
	for d in DEFAULTS {
		if d.command != command do continue
		chord, _ := chord_parse(d.key)
		if !has_binding(km, command, chord, d.expr) do return false
	}
	return true
}

// Makes chord the only binding of command. Returns the other commands whose bindings
// on chord overlap the new one (temp-allocated). With replace_conflicts they are removed too.
rebind :: proc(km: ^Keymap, command: Command, chord: Chord, replace_conflicts := false) -> []Command {
	when_expr := default_when(command)
	drop_command_rules(km, command)
	for d in DEFAULTS {
		if d.command != command do continue
		default_chord, _ := chord_parse(d.key)
		if default_chord != chord do append_rule(km, default_chord, command, true, "")
	}
	append_rule(km, chord, command, false, when_expr)
	rebuild(km)

	conflicts := conflicts_on(km, command, chord, when_expr)
	if replace_conflicts {
		for other in conflicts do append_rule(km, chord, other, true, "")
		rebuild(km)
	}
	return conflicts
}

// The other commands rebind(km, command, chord) would conflict with. Changes nothing. Temp-allocated.
conflicts :: proc(km: ^Keymap, command: Command, chord: Chord) -> []Command {
	return conflicts_on(km, command, chord, default_when(command))
}

reset :: proc(km: ^Keymap, command: Command) {
	drop_command_rules(km, command)
	rebuild(km)
}

save :: proc(km: ^Keymap, path: string) -> os.Error {
	b := strings.builder_make(context.temp_allocator)
	if len(km.rules) == 0 {
		strings.write_string(&b, "[]\n")
	} else {
		strings.write_string(&b, "[\n")
		for rule, i in km.rules {
			if i > 0 do strings.write_string(&b, ",\n")
			dash := "-" if rule.remove else ""
			fmt.sbprintf(
				&b,
				"  {{\n    \"key\": \"%s\",\n    \"command\": \"%s%s\"",
				chord_format(rule.chord),
				dash,
				command_name(rule.command),
			)
			if rule.expr != "" do fmt.sbprintf(&b, ",\n    \"when\": %q", rule.expr)
			strings.write_string(&b, "\n  }")
		}
		strings.write_string(&b, "\n]\n")
	}

	if dir := filepath.dir(path); !os.is_directory(dir) {
		if err := os.make_directory_all(dir); err != nil do return err
	}
	tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	if err := os.write_entire_file_from_string(tmp, strings.to_string(b)); err != nil do return err
	if err := os.rename(tmp, path); err != nil do return err

	km.mtime, _ = os.last_write_time_by_name(path)
	km.exists = true
	return nil
}

@(private)
read_file :: proc(km: ^Keymap, path: string) {
	file := filepath.base(path)
	mtime, err := os.last_write_time_by_name(path)
	km.exists = err == nil
	km.mtime = mtime
	if !km.exists do return

	data, read_err := os.read_entire_file_from_path(path, context.allocator)
	if read_err != nil {
		add_problem(km, "%s: cannot read: %v", file, read_err)
		return
	}
	defer delete(data)
	parse_rules(km, data, file)
}

@(private)
parse_rules :: proc(km: ^Keymap, data: []byte, file: string) {
	value, err := json.parse_string(string(data), .JSON)
	if err != .None {
		add_problem(km, "%s: invalid JSON: %v", file, err)
		return
	}
	defer json.destroy_value(value)

	items, is_array := value.(json.Array)
	if !is_array {
		add_problem(km, "%s: expected an array of rules", file)
		return
	}
	for item, i in items {
		rule, problem := parse_rule(item)
		if problem != "" {
			add_problem(km, "%s: rule %d: %s", file, i + 1, problem)
			continue
		}
		append(&km.rules, rule)
	}
}

@(private)
parse_rule :: proc(item: json.Value) -> (rule: Rule, problem: string) {
	object, is_object := item.(json.Object)
	if !is_object do return {}, "expected an object"

	key, has_key := object_string(object, "key")
	if !has_key do return {}, "missing string \"key\""
	chord, chord_ok := chord_parse(key)
	if !chord_ok do return {}, fmt.tprintf("invalid key %q", key)

	name, has_name := object_string(object, "command")
	if !has_name do return {}, "missing string \"command\""
	remove := strings.has_prefix(name, "-")
	command, command_ok := command_from_name(name[1:] if remove else name)
	if !command_ok do return {}, fmt.tprintf("unknown command %s", name)

	when_expr := ""
	if when_value, has_when := object["when"]; has_when {
		if remove do return {}, "a removal takes no when"
		text, is_string := when_value.(json.String)
		if !is_string do return {}, "\"when\" must be a string"
		if !when_valid(text) do return {}, fmt.tprintf("invalid when %q", text)
		when_expr = strings.clone(text)
	}
	return Rule{chord = chord, command = command, remove = remove, expr = when_expr}, ""
}

@(private)
object_string :: proc(object: json.Object, field: string) -> (string, bool) {
	value, found := object[field]
	if !found do return "", false
	text, is_string := value.(json.String)
	return text, is_string
}

@(private)
add_problem :: proc(km: ^Keymap, format: string, args: ..any) {
	append(&km.problems, fmt.aprintf(format, ..args))
}

@(private)
rebuild :: proc(km: ^Keymap) {
	clear(&km.bindings)
	for d in DEFAULTS {
		chord, _ := chord_parse(d.key)
		append(&km.bindings, Binding{chord, d.command, d.expr})
	}
	for rule in km.rules {
		if !rule.remove {
			append(&km.bindings, Binding{rule.chord, rule.command, rule.expr})
			continue
		}
		n := 0
		for binding in km.bindings {
			if binding.chord == rule.chord && binding.command == rule.command do continue
			km.bindings[n] = binding
			n += 1
		}
		resize(&km.bindings, n)
	}
}

@(private)
append_rule :: proc(km: ^Keymap, chord: Chord, command: Command, remove: bool, when_expr: string) {
	rule := Rule {
		chord   = chord,
		command = command,
		remove  = remove,
	}
	if when_expr != "" do rule.expr = strings.clone(when_expr)
	append(&km.rules, rule)
}

// Callers rebuild afterwards: this leaves bindings pointing at freed text until then.
@(private)
drop_command_rules :: proc(km: ^Keymap, command: Command) {
	clear(&km.bindings)
	n := 0
	for rule in km.rules {
		if rule.command == command {
			delete_rule(rule)
			continue
		}
		km.rules[n] = rule
		n += 1
	}
	resize(&km.rules, n)
}

@(private)
delete_rule :: proc(rule: Rule) {
	if rule.expr != "" do delete(rule.expr)
}

@(private)
clear_rules :: proc(km: ^Keymap) {
	clear(&km.bindings)
	for rule in km.rules do delete_rule(rule)
	clear(&km.rules)
	for problem in km.problems do delete(problem)
	clear(&km.problems)
}

@(private)
default_when :: proc(command: Command) -> string {
	for d in DEFAULTS {
		if d.command == command do return d.expr
	}
	return ""
}

@(private)
has_default :: proc(command: Command, chord: Chord, when_expr: string) -> bool {
	for d in DEFAULTS {
		if d.command != command || d.expr != when_expr do continue
		default_chord, _ := chord_parse(d.key)
		if default_chord == chord do return true
	}
	return false
}

@(private)
has_binding :: proc(km: ^Keymap, command: Command, chord: Chord, when_expr: string) -> bool {
	for binding in km.bindings {
		if binding.command == command && binding.chord == chord && binding.expr == when_expr do return true
	}
	return false
}

@(private)
conflicts_on :: proc(km: ^Keymap, command: Command, chord: Chord, when_expr: string) -> []Command {
	found := make([dynamic]Command, context.temp_allocator)
	for binding in km.bindings {
		if binding.command == command || binding.chord != chord do continue
		if !when_overlap(binding.expr, when_expr) || slice.contains(found[:], binding.command) do continue
		append(&found, binding.command)
	}
	return found[:]
}
