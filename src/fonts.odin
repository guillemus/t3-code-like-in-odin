package app

import "core:fmt"
import "core:math"
import "core:strings"
import rl "vendor:raylib"

Font_Kind :: enum u8 {
	UI,
	UI_Bold,
	Mono,
	Mono_Bold,
}

Font_Entry :: struct {
	font:    rl.Font,
	ascii:   [128]i32,
	cap_mid: f32,
	track:   f32,
}

Font_Key :: struct {
	file: u8,
	px:   i32,
}

FONT_FILES := [3]string{"ui.ttf", "mono.ttf", "mono-bold.ttf"}
FONT_K := [3]f32{1.193, 1.32, 1.32}
EXTRA_RUNES :: "−…·→←↑↓•✓—–’‘“”×⌘⇧⌥●▸▾"

Fonts :: struct {
	cache: map[Font_Key]^Font_Entry,
	runes: [dynamic]rune,
	dir:   string,
}

fonts: ^Fonts

fonts_init :: proc() {
	for r in 32 ..= 126 do append(&fonts.runes, rune(r))
	for r in EXTRA_RUNES do append(&fonts.runes, r)
	dir := fmt.tprintf("%s../assets/fonts/", rl.GetApplicationDirectory())
	if !rl.FileExists(fmt.ctprintf("%sui.ttf", dir)) do dir = "assets/fonts/"
	fonts.dir = strings.clone(dir)
}

fonts_reset :: proc() {
	for _, e in fonts.cache {
		rl.UnloadFont(e.font)
		free(e)
	}
	clear(&fonts.cache)
}

font_file :: proc(kind: Font_Kind) -> u8 {
	switch kind {
	case .UI, .UI_Bold:
		return 0
	case .Mono:
		return 1
	case .Mono_Bold:
		return 2
	}
	return 0
}

get_font :: proc(kind: Font_Kind, size: f32) -> ^Font_Entry {
	file := font_file(kind)
	key := Font_Key{file, i32(math.round(size * FONT_K[file] * ui.dpi))}
	if e, ok := fonts.cache[key]; ok do return e
	e := new(Font_Entry)
	path := fmt.ctprintf("%s%s", fonts.dir, FONT_FILES[file])
	e.font = rl.LoadFontEx(path, key.px, raw_data(fonts.runes), i32(len(fonts.runes)))
	rl.SetTextureFilter(e.font.texture, .BILINEAR)
	for i in 0 ..< 128 do e.ascii[i] = rl.GetGlyphIndex(e.font, rune(i))
	hi := e.ascii['H']
	e.cap_mid = f32(e.font.glyphs[hi].offsetY) + e.font.recs[hi].height * 0.5
	if file == 0 do e.track = size * 0.012 * ui.dpi
	fonts.cache[key] = e
	return e
}

glyph_idx :: #force_inline proc(e: ^Font_Entry, r: rune) -> i32 {
	if r >= 0 && r < 128 do return e.ascii[r]
	return rl.GetGlyphIndex(e.font, r)
}

glyph_adv :: #force_inline proc(e: ^Font_Entry, idx: i32) -> f32 {
	adv := f32(e.font.glyphs[idx].advanceX)
	if adv == 0 do adv = e.font.recs[idx].width
	return adv + e.track
}

snap :: proc(v: f32) -> f32 {
	return math.round(v * ui.dpi) / ui.dpi
}

measure :: proc(s: string, size: f32, kind := Font_Kind.UI) -> f32 {
	e := get_font(kind, size)
	w: f32
	for r in s do w += glyph_adv(e, glyph_idx(e, r))
	return w / ui.dpi
}

draw_text :: proc(s: string, x, cy, size: f32, color: rl.Color, kind := Font_Kind.UI) -> f32 {
	e := get_font(kind, size)
	inv := 1 / ui.dpi
	pad := f32(e.font.glyphPadding)
	top := snap(cy - e.cap_mid * inv)
	px := x
	for r in s {
		idx := glyph_idx(e, r)
		if r > ' ' {
			g := e.font.glyphs[idx]
			rec := e.font.recs[idx]
			src := rl.Rectangle {
				rec.x - pad,
				rec.y - pad,
				rec.width + 2 * pad,
				rec.height + 2 * pad,
			}
			dst := rl.Rectangle {
				snap(px + (f32(g.offsetX) - pad) * inv),
				top + (f32(g.offsetY) - pad) * inv,
				src.width * inv,
				src.height * inv,
			}
			rl.DrawTexturePro(e.font.texture, src, dst, {}, 0, color)
			if kind == .UI_Bold {
				dst.x += inv
				rl.DrawTexturePro(e.font.texture, src, dst, {}, 0, color)
			}
		}
		px += glyph_adv(e, idx) * inv
	}
	return px
}

draw_text_right :: proc(
	s: string,
	right, cy, size: f32,
	color: rl.Color,
	kind := Font_Kind.UI,
) -> f32 {
	x := right - measure(s, size, kind)
	draw_text(s, x, cy, size, color, kind)
	return x
}

draw_text_center :: proc(s: string, cx, cy, size: f32, color: rl.Color, kind := Font_Kind.UI) {
	draw_text(s, cx - measure(s, size, kind) / 2, cy, size, color, kind)
}

truncate :: proc(s: string, size, max_w: f32, kind := Font_Kind.UI) -> string {
	if measure(s, size, kind) <= max_w do return s
	e := get_font(kind, size)
	ell := measure("…", size, kind)
	w: f32
	for r, i in s {
		rw := glyph_adv(e, glyph_idx(e, r)) / ui.dpi
		if w + rw + ell > max_w do return fmt.tprintf("%s…", strings.trim_right_space(s[:i]))
		w += rw
	}
	return s
}

fit_end :: proc(text: string, s, e: int, size, max_w: f32, kind: Font_Kind) -> int {
	fe := get_font(kind, size)
	w: f32
	for r, i in text[s:e] {
		rw := glyph_adv(fe, glyph_idx(fe, r)) / ui.dpi
		if w + rw > max_w && i > 0 do return s + i
		w += rw
	}
	return e
}
