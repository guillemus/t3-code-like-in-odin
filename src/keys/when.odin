package keys

import "core:strings"

Context :: struct {
	composer_focus: bool,
	turn_running:   bool,
	text_focus:     bool,
}

@(private)
When_Parser :: struct {
	src: string,
	pos: int,
	ctx: Context,
	ok:  bool,
}

when_eval :: proc(src: string, ctx: Context) -> (value: bool, ok: bool) {
	p := When_Parser {
		src = src,
		ctx = ctx,
		ok  = true,
	}
	value = parse_or(&p)
	skip_space(&p)
	return value, p.ok && p.pos == len(src)
}

when_valid :: proc(src: string) -> bool {
	_, ok := when_eval(src, {})
	return ok
}

// The empty expression is "always", the same as a binding without `when`.
@(private)
when_true :: proc(src: string, ctx: Context) -> bool {
	if src == "" do return true
	value, _ := when_eval(src, ctx)
	return value
}

// Two bindings can fire on the same key press when some context makes both `when` true.
@(private)
when_overlap :: proc(a, b: string) -> bool {
	for bits in 0 ..< 8 {
		ctx := Context {
			composer_focus = bits & 1 != 0,
			turn_running   = bits & 2 != 0,
			text_focus     = bits & 4 != 0,
		}
		if when_true(a, ctx) && when_true(b, ctx) do return true
	}
	return false
}

@(private)
skip_space :: proc(p: ^When_Parser) {
	for p.pos < len(p.src) && (p.src[p.pos] == ' ' || p.src[p.pos] == '\t') {
		p.pos += 1
	}
}

@(private)
accept :: proc(p: ^When_Parser, op: string) -> bool {
	skip_space(p)
	if strings.has_prefix(p.src[p.pos:], op) {
		p.pos += len(op)
		return true
	}
	return false
}

@(private)
parse_or :: proc(p: ^When_Parser) -> bool {
	value := parse_and(p)
	for p.ok && accept(p, "||") {
		right := parse_and(p)
		value = value || right
	}
	return value
}

@(private)
parse_and :: proc(p: ^When_Parser) -> bool {
	value := parse_unary(p)
	for p.ok && accept(p, "&&") {
		right := parse_unary(p)
		value = value && right
	}
	return value
}

@(private)
parse_unary :: proc(p: ^When_Parser) -> bool {
	if accept(p, "!") do return !parse_unary(p)
	return parse_primary(p)
}

@(private)
parse_primary :: proc(p: ^When_Parser) -> bool {
	if !p.ok do return false
	if accept(p, "(") {
		value := parse_or(p)
		if !accept(p, ")") do p.ok = false
		return value
	}
	skip_space(p)
	start := p.pos
	for p.pos < len(p.src) && is_ident_char(p.src[p.pos]) {
		p.pos += 1
	}
	switch p.src[start:p.pos] {
	case "composerFocus":
		return p.ctx.composer_focus
	case "turnRunning":
		return p.ctx.turn_running
	case "textFocus":
		return p.ctx.text_focus
	}
	p.ok = false
	return false
}

@(private)
is_ident_char :: proc(c: byte) -> bool {
	return ('a' <= c && c <= 'z') || ('A' <= c && c <= 'Z') || ('0' <= c && c <= '9') || c == '_'
}
