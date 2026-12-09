package keys

import "core:strings"
import dui "libs:dui"

Chord :: struct {
	key:  dui.Key,
	mods: dui.Mods,
}

PRIMARY_MOD :: dui.Mod.Cmd when ODIN_OS == .Darwin else dui.Mod.Ctrl

@(private)
Named_Key :: struct {
	name: string,
	key:  dui.Key,
}

@(private)
NAMED_KEYS :: [?]Named_Key {
	{"enter", .Enter},
	{"escape", .Escape},
	{"tab", .Tab},
	{"backspace", .Backspace},
	{"delete", .Delete},
	{"space", .Space},
	{"left", .Left},
	{"right", .Right},
	{"up", .Up},
	{"down", .Down},
	{"home", .Home},
	{"end", .End},
	{"pageup", .Page_Up},
	{"pagedown", .Page_Down},
	{"comma", .Comma},
	{"period", .Period},
	{"slash", .Slash},
	{"minus", .Minus},
	{"equals", .Equals},
	{"f2", .F2},
	{"f6", .F6},
	{"f10", .F10},
	{"[", .Left_Bracket},
	{"]", .Right_Bracket},
	{"insert", .Insert},
	{"menu", .Menu},
}

@(private)
letters := "abcdefghijklmnopqrstuvwxyz"
@(private)
digits := "0123456789"

@(private)
key_from_name :: proc(name: string) -> (dui.Key, bool) {
	if len(name) == 1 {
		c := name[0]
		if 'a' <= c && c <= 'z' do return dui.Key(int(dui.Key.A) + int(c - 'a')), true
		if '0' <= c && c <= '9' do return dui.Key(int(dui.Key.N0) + int(c - '0')), true
	}
	for named in NAMED_KEYS {
		if named.name == name do return named.key, true
	}
	return .None, false
}

@(private)
key_name :: proc(key: dui.Key) -> string {
	#partial switch key {
	case .A ..= .Z:
		return letters[int(key) - int(dui.Key.A):][:1]
	case .N0 ..= .N9:
		return digits[int(key) - int(dui.Key.N0):][:1]
	}
	for named in NAMED_KEYS {
		if named.key == key do return named.name
	}
	return ""
}

@(private)
modifier_from_name :: proc(name: string) -> (dui.Mod, bool) {
	switch name {
	case "mod":
		return PRIMARY_MOD, true
	case "cmd", "meta":
		return .Cmd, true
	case "ctrl", "control":
		return .Ctrl, true
	case "alt", "option":
		return .Alt, true
	case "shift":
		return .Shift, true
	}
	return .Shift, false
}

@(private)
modifier_name :: proc(mod: dui.Mod) -> string {
	if mod == PRIMARY_MOD do return "mod"
	switch mod {
	case .Cmd:
		return "cmd"
	case .Ctrl:
		return "ctrl"
	case .Alt:
		return "alt"
	case .Shift:
		return "shift"
	}
	return ""
}

@(private)
CANONICAL_MODS :: [?]dui.Mod{.Cmd, .Ctrl, .Alt, .Shift}

chord_parse :: proc(s: string) -> (chord: Chord, ok: bool) {
	rest := s
	has_key := false
	for token in strings.split_iterator(&rest, "+") {
		name := strings.to_lower(token, context.temp_allocator)
		if mod, is_mod := modifier_from_name(name); is_mod {
			chord.mods += {mod}
			continue
		}
		if has_key || name == "" do return {}, false
		key, is_key := key_from_name(name)
		if !is_key do return {}, false
		chord.key = key
		has_key = true
	}
	return chord, has_key
}

chord_format :: proc(chord: Chord) -> string {
	b := strings.builder_make(context.temp_allocator)
	for mod in CANONICAL_MODS {
		if mod not_in chord.mods do continue
		strings.write_string(&b, modifier_name(mod))
		strings.write_byte(&b, '+')
	}
	strings.write_string(&b, key_name(chord.key))
	return strings.to_string(b)
}

chord_display :: proc(chord: Chord) -> string {
	b := strings.builder_make(context.temp_allocator)
	for mod in CANONICAL_MODS {
		if mod not_in chord.mods do continue
		strings.write_string(&b, modifier_glyph(mod))
	}
	strings.write_string(&b, key_glyph(chord.key))
	return strings.to_string(b)
}

@(private)
modifier_glyph :: proc(mod: dui.Mod) -> string {
	switch mod {
	case .Cmd:
		return "⌘"
	case .Ctrl:
		return "⌃"
	case .Alt:
		return "⌥"
	case .Shift:
		return "⇧"
	}
	return ""
}

@(private)
key_glyph :: proc(key: dui.Key) -> string {
	#partial switch key {
	case .A ..= .Z:
		return strings.to_upper(key_name(key), context.temp_allocator)
	case .N0 ..= .N9:
		return key_name(key)
	case .Enter:
		return "↵"
	case .Escape:
		return "⎋"
	case .Tab:
		return "⇥"
	case .Backspace:
		return "⌫"
	case .Delete:
		return "⌦"
	case .Left:
		return "←"
	case .Right:
		return "→"
	case .Up:
		return "↑"
	case .Down:
		return "↓"
	case .Home:
		return "↖"
	case .End:
		return "↘"
	case .Page_Up:
		return "⇞"
	case .Page_Down:
		return "⇟"
	case .Space:
		return "Space"
	case .Insert:
		return "Ins"
	case .Menu:
		return "Menu"
	case .F2:
		return "F2"
	case .F6:
		return "F6"
	case .F10:
		return "F10"
	case .Comma:
		return ","
	case .Period:
		return "."
	case .Slash:
		return "/"
	case .Minus:
		return "-"
	case .Equals:
		return "="
	}
	return key_name(key)
}
