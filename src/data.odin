package app

import "core:math/rand"
import "core:strings"
import "core:time"
import "core:unicode/utf8"

Status :: enum u8 {
	Idle,
	Running,
	Done,
	Error,
}

Msg_Kind :: enum u8 {
	User,
	Assistant,
	Work,
}

Work_Kind :: enum u8 {
	Command,
	Edit,
	Read,
}

Work_Entry :: struct {
	kind:   Work_Kind,
	detail: string,
}

Message :: struct {
	kind:     Msg_Kind,
	text:     [dynamic]u8,
	work:     [dynamic]Work_Entry,
	expanded: bool,
	live:     bool,
	started:  f64,
	duration: f64,
	layout:   Layout,
}

Diff_Line_Kind :: enum u8 {
	Ctx,
	Add,
	Del,
	Hunk,
}

Diff_Line :: struct {
	kind:   Diff_Line_Kind,
	old_no: int,
	new_no: int,
	text:   string,
}

Diff_File :: struct {
	path:  string,
	lines: [dynamic]Diff_Line,
	adds:  int,
	dels:  int,
}

Sim :: struct {
	active:       bool,
	started:      f64,
	script:       int,
	next:         f64,
	step:         int,
	work:         ^Message,
	reply:        ^Message,
	stream_start: f64,
	pos:          int,
}

Thread :: struct {
	title:         string,
	status:        Status,
	updated:       f64,
	project:       ^Project,
	messages:      [dynamic]^Message,
	diffs:         [dynamic]^Diff_File,
	scroll:        f32,
	scroll_target: f32,
	stick:         bool,
	snap:          bool,
	sim:           Sim,
	diff_sel:      int,
	diff_scroll:   f32,
}

Project :: struct {
	name:     string,
	path:     string,
	expanded: bool,
	threads:  [dynamic]^Thread,
}

Script_Diff :: struct {
	path: string,
	body: string,
}

Script :: struct {
	work:  []Work_Entry,
	reply: string,
	diffs: []Script_Diff,
}

wall_now :: proc() -> f64 {
	return f64(time.time_to_unix_nano(time.now())) / 1e9
}

md :: proc(s: string) -> string {
	out, _ := strings.replace_all(strings.trim_space(s), "§", "`")
	return out
}

add_project :: proc(name, path: string, expanded: bool) -> ^Project {
	p := new(Project)
	p.name = name
	p.path = path
	p.expanded = expanded
	append(&app.projects, p)
	return p
}

make_thread :: proc(p: ^Project, title: string, status: Status, ago: f64) -> ^Thread {
	t := new(Thread)
	t.title = strings.clone(title)
	t.status = status
	t.updated = wall_now() - ago
	t.project = p
	t.stick = true
	t.snap = true
	return t
}

add_thread :: proc(p: ^Project, title: string, status: Status, ago: f64) -> ^Thread {
	t := make_thread(p, title, status, ago)
	append(&p.threads, t)
	return t
}

add_msg :: proc(t: ^Thread, kind: Msg_Kind, text: string) -> ^Message {
	m := new(Message)
	m.kind = kind
	append(&m.text, text)
	append(&t.messages, m)
	return m
}

add_work :: proc(t: ^Thread, duration: f64, entries: ..Work_Entry) -> ^Message {
	m := add_msg(t, .Work, "")
	m.duration = duration
	for e in entries do append(&m.work, e)
	return m
}

add_diff :: proc(t: ^Thread, path, body: string) {
	for d in t.diffs do if d.path == path do return
	append(&t.diffs, parse_diff(path, body))
}

new_thread :: proc(p: ^Project) {
	t := make_thread(p, "New thread", .Idle, 0)
	inject_at(&p.threads, 0, t)
	p.expanded = true
	select_thread(t)
	ui.focus = &app.composer.field
}

select_thread :: proc(t: ^Thread) {
	app.selected = t
	t.snap = true
	t.stick = true
	app.composer.model_open = false
}

title_from :: proc(text: string) -> string {
	first := text
	if i := strings.index_byte(first, '\n'); i >= 0 do first = first[:i]
	first = strings.trim_space(first)
	n := 0
	for _, i in first {
		if n == 48 do return strings.concatenate({strings.trim_right_space(first[:i]), "…"})
		n += 1
	}
	return strings.clone(first)
}

send_message :: proc(t: ^Thread, text: string) -> bool {
	s := strings.trim_space(text)
	if len(s) == 0 || t.status == .Running do return false
	if len(t.messages) == 0 do t.title = title_from(s)
	add_msg(t, .User, s)
	start_sim(t, app.script_next % len(scripts))
	app.script_next += 1
	t.stick = true
	return true
}

start_sim :: proc(t: ^Thread, script: int) {
	t.status = .Running
	t.updated = wall_now()
	t.sim = Sim {
		active  = true,
		script  = script,
		started = ui.time,
		next    = ui.time + 0.8,
	}
}

stop_sim :: proc(t: ^Thread) {
	if !t.sim.active do return
	if t.sim.work != nil && t.sim.work.live {
		t.sim.work.live = false
		t.sim.work.duration = ui.time - t.sim.work.started
	}
	if t.sim.reply == nil {
		add_msg(t, .Assistant, "Stopped. Let me know how you want to continue.")
	} else {
		append(&t.sim.reply.text, "\n\n_Interrupted._")
	}
	t.sim.active = false
	t.status = .Idle
}

update_sims :: proc() {
	for p in app.projects do for t in p.threads do update_sim(t)
}

update_sim :: proc(t: ^Thread) {
	s := &t.sim
	if !s.active || ui.time < s.next do return
	sc := &scripts[s.script]
	if s.step < len(sc.work) {
		if s.work == nil {
			s.work = add_msg(t, .Work, "")
			s.work.live = true
			s.work.expanded = true
			s.work.started = ui.time
		}
		append(&s.work.work, sc.work[s.step])
		s.step += 1
		s.next = ui.time + rand.float64_range(0.45, 1.25)
		t.updated = ui.wall
		return
	}
	if s.reply == nil {
		if s.work != nil {
			s.work.live = false
			s.work.duration = ui.time - s.work.started
			s.work.expanded = false
		}
		s.reply = add_msg(t, .Assistant, "")
		s.stream_start = ui.time
		s.pos = 0
		return
	}
	reply := md(sc.reply)
	target := min(len(reply), int((ui.time - s.stream_start) * 420))
	for target < len(reply) && !utf8.rune_start(reply[target]) do target += 1
	if target > s.pos {
		append(&s.reply.text, reply[s.pos:target])
		s.pos = target
	}
	if s.pos >= len(reply) {
		for d in sc.diffs do add_diff(t, d.path, d.body)
		s.active = false
		t.status = .Done
		t.updated = ui.wall
	}
}

flat_threads :: proc() -> []^Thread {
	out := make([dynamic]^Thread, 0, 16, context.temp_allocator)
	for p in app.projects do for t in p.threads do append(&out, t)
	return out[:]
}

data_init :: proc() {
	t3 := add_project("t3code", "~/code/t3code", true)
	fast := add_project("fast-t3code", "~/Documents/projects/fast-t3code", true)
	acme := add_project("acme-api", "~/work/acme-api", false)

	a := add_thread(t3, "Fix composer losing focus on thread switch", .Done, 4 * 60)
	add_msg(
		a,
		.User,
		"When I switch threads with the keyboard the composer loses focus and I have to click it again. Can you fix that? It should keep focus unless I explicitly clicked somewhere else.",
	)

	add_work(
		a,
		14,
		{.Read, "apps/web/src/components/ChatView.tsx"},
		{.Read, "apps/web/src/components/Composer.tsx"},
		{.Command, "rg \"useThreadNavigation\" apps/web/src"},
		{.Edit, "apps/web/src/components/ChatView.tsx"},
		{.Edit, "apps/web/src/hooks/useThreadNavigation.ts"},
		{.Command, "bun run typecheck"},
		{.Command, "bun run test -- composer"},
	)
	add_msg(
		a,
		.Assistant,
		md(
			`
Fixed. The composer was being unmounted on every thread switch because §ChatView§ keyed the whole timeline subtree on §threadId§, which threw away the textarea and its focus state.

## What changed

- §ChatView§ now keys only the message list on §threadId§, so the composer instance survives navigation.
- §useThreadNavigation§ restores focus to the composer after a keyboard switch, but **only** if it had focus before.
- Drafts are stored per thread, so switching no longer leaks text between threads.

§§§tsx
const wasFocused = document.activeElement === composerRef.current;
navigate({ to: "/$threadId", params: { threadId: next.id } });
if (wasFocused) {
  requestAnimationFrame(() => composerRef.current?.focus());
}
§§§

Typecheck passes and the composer tests are green (§14 passed§). Want me to add a regression test that drives this with the keyboard?
`,
		),
	)
	add_msg(a, .User, "Yes, add the regression test.")
	add_work(
		a,
		9,
		{.Edit, "apps/web/src/components/Composer.test.tsx"},
		{.Command, "bun run test -- composer"},
	)
	add_msg(
		a,
		.Assistant,
		md(
			`
Added **keeps focus when switching threads with ⌘↓** to §Composer.test.tsx§. It renders two threads, focuses the composer, fires the shortcut, and asserts that §document.activeElement§ is still the textarea.

All 15 composer tests pass.
`,
		),
	)
	add_diff(a, "apps/web/src/components/ChatView.tsx", DIFF_CHATVIEW)
	add_diff(a, "apps/web/src/hooks/useThreadNavigation.ts", DIFF_NAV)
	add_diff(a, "apps/web/src/components/Composer.test.tsx", DIFF_TEST)

	b := add_thread(t3, "Add keyboard shortcuts for thread navigation", .Idle, 60)
	add_msg(
		b,
		.User,
		"Add ⌘↑ / ⌘↓ shortcuts to move between threads in the sidebar, and make sure they respect the search filter.",
	)

	c := add_thread(t3, "Investigate websocket reconnect flakiness", .Error, 2 * 3600)
	add_msg(
		c,
		.User,
		"The websocket reconnect test fails about one in five runs on CI. Can you find out why?",
	)
	add_work(
		c,
		41,
		{.Read, "apps/server/src/wsServer.ts"},
		{.Read, "apps/server/src/wsServer.test.ts"},
		{.Command, "bun run test:ws --repeat 20"},
	)
	add_msg(
		c,
		.Assistant,
		md(
			`
The reconnect test timed out after 30s on run 7 of 20:

§§§
Error: connect ECONNREFUSED 127.0.0.1:3773
    at TCPConnectWrap.afterConnect [as oncomplete]
§§§

The server process exits before the client's second retry because §shutdownOnIdle§ fires while the client is in backoff. I stopped here because fixing it means changing the idle timeout semantics, which other code depends on. How do you want to handle that?
`,
		),
	)

	d := add_thread(t3, "Refactor provider session lifecycle", .Done, 26 * 3600)
	add_msg(
		d,
		.User,
		"Refactor provider sessions so they're created lazily on first message instead of on thread creation.",
	)
	add_work(
		d,
		95,
		{.Read, "apps/server/src/providerManager.ts"},
		{.Edit, "apps/server/src/providerManager.ts"},
		{.Command, "bun run test"},
	)
	add_msg(
		d,
		.Assistant,
		md(
			`
Sessions are now created lazily. §ProviderManager.ensureSession(threadId)§ is called from the message handler, and thread creation no longer spawns a provider process. Idle sessions are reaped after 10 minutes.
`,
		),
	)

	e := add_thread(fast, "Port sidebar to raylib", .Done, 12 * 60)
	add_msg(
		e,
		.User,
		"Port the sidebar to raylib. Projects should be collapsible and threads need a status dot and relative time.",
	)
	add_work(e, 22, {.Read, "src/ui.odin"}, {.Edit, "src/sidebar.odin"}, {.Command, "./build.sh"})
	add_msg(
		e,
		.Assistant,
		md(
			`
The sidebar now lives in §src/sidebar.odin§. Each frame it walks the project list and draws:

1. A project row with a chevron, folder icon and a hover-only **+** button.
2. Thread rows with a status dot, a truncated title and the relative time.
3. A drag handle on the right edge to resize between 200 and 420 points.

§§§odin
for t in p.threads {
    row := rl.Rectangle{x, y, w, 30}
    if clicked(row) do select_thread(t)
    y += 30
}
§§§
`,
		),
	)

	f := add_thread(fast, "Glyph atlas for HiDPI text", .Idle, 3 * 3600)
	add_msg(
		f,
		.User,
		"Text looks blurry on my Retina display. Can we render fonts at native resolution?",
	)
	add_msg(
		f,
		.Assistant,
		md(
			`
Yes. Load each font at §size * GetWindowScaleDPI().x§ pixels and draw glyphs with a scale of §1 / dpi§, snapping positions to physical pixels. That keeps every glyph texel mapped 1:1 to a screen pixel.
`,
		),
	)

	g := add_thread(acme, "Add rate limiting middleware", .Done, 2 * 86400)
	add_msg(g, .User, "Add a token bucket rate limiter to the public API routes.")
	add_msg(
		g,
		.Assistant,
		md(
			`Done. §rateLimit({ capacity: 60, refillPerSec: 1 })§ is applied to every route under §/v1/public§ and returns §429§ with a §Retry-After§ header.`,
		),
	)
	h := add_thread(acme, "Migrate to Postgres 17", .Done, 5 * 86400)
	add_msg(h, .User, "Bump the dev and CI databases to Postgres 17.")
	add_msg(
		h,
		.Assistant,
		md(
			`Updated §docker-compose.yml§ and the CI service image to §postgres:17§. All migrations apply cleanly.`,
		),
	)

	app.selected = a
	ui.time = 0
	start_sim(b, 0)
	b.sim.next = 1.2
	app.script_next = 1
}

DIFF_CHATVIEW :: `
@@ -42,11 +42,10 @@ export function ChatView({ threadId }: ChatViewProps) {
   const thread = useThread(threadId);
   const composerRef = useRef<HTMLTextAreaElement>(null);
 
   return (
-    <div key={threadId} className="flex h-full flex-col">
-      <MessageList thread={thread} />
+    <div className="flex h-full flex-col">
+      <MessageList key={threadId} thread={thread} />
       <Composer
         ref={composerRef}
         threadId={threadId}
-        initialValue=""
       />
     </div>
   );
`

DIFF_NAV :: `
@@ -1,6 +1,7 @@
 import { useNavigate } from "@tanstack/react-router";
 import { useHotkeys } from "../lib/hotkeys";
+import { focusComposer, isComposerFocused } from "../lib/focus";
 
 export function useThreadNavigation(threads: Thread[]) {
   const navigate = useNavigate();
@@ -14,8 +15,12 @@ export function useThreadNavigation(threads: Thread[]) {
   const go = (delta: number) => {
     const next = threads[clamp(index + delta, 0, threads.length - 1)];
     if (!next) return;
+    const wasFocused = isComposerFocused();
     navigate({ to: "/$threadId", params: { threadId: next.id } });
+    if (wasFocused) {
+      requestAnimationFrame(focusComposer);
+    }
   };
 
   useHotkeys("mod+arrowup", () => go(-1));
`

DIFF_TEST :: `
@@ -88,3 +88,22 @@ describe("Composer", () => {
     expect(onSend).toHaveBeenCalledWith("hello");
   });
+
+  it("keeps focus when switching threads with mod+arrowdown", async () => {
+    const user = userEvent.setup();
+    renderApp({ threads: [threadA, threadB] });
+
+    const composer = screen.getByRole("textbox");
+    await user.click(composer);
+    await user.keyboard("{Meta>}{ArrowDown}{/Meta}");
+
+    expect(await screen.findByText(threadB.title)).toBeVisible();
+    expect(document.activeElement).toBe(composer);
+  });
 });
`

scripts := [3]Script {
	{
		work = {
			{.Read, "apps/web/src/keybindings.ts"},
			{.Command, "rg \"registerShortcut\" -n apps/web/src"},
			{.Read, "apps/web/src/components/Sidebar.tsx"},
			{.Edit, "apps/web/src/keybindings.ts"},
			{.Edit, "apps/web/src/components/Sidebar.tsx"},
			{.Command, "bun run typecheck"},
		},
		reply = `
Added the shortcuts. Navigation now goes through the same filtered list the sidebar renders, so hidden threads are skipped.

## Changes

- §keybindings.ts§ registers §mod+arrowup§ and §mod+arrowdown§ as **global** shortcuts that also work while the composer is focused.
- §Sidebar.tsx§ exposes §visibleThreadIds§ from the search filter, and the hook moves through that list.
- The selected row scrolls into view with §block: "nearest"§.

§§§ts
export const threadShortcuts = [
  { keys: "mod+arrowup", run: () => moveSelection(-1) },
  { keys: "mod+arrowdown", run: () => moveSelection(1) },
] satisfies Shortcut[];
§§§

Typecheck passes. I didn't add tests yet; want me to cover the filtered case?
`,
		diffs = {
			{
				"apps/web/src/keybindings.ts",
				`
@@ -10,6 +10,13 @@ export const defaultShortcuts: Shortcut[] = [
   { keys: "mod+n", run: () => createThread() },
   { keys: "mod+b", run: () => toggleSidebar() },
 ];
+
+export const threadShortcuts = [
+  { keys: "mod+arrowup", run: () => moveSelection(-1) },
+  { keys: "mod+arrowdown", run: () => moveSelection(1) },
+] satisfies Shortcut[];
+
+registerShortcuts(threadShortcuts, { global: true });
`,
			},
			{
				"apps/web/src/components/Sidebar.tsx",
				`
@@ -71,9 +71,11 @@ export function Sidebar() {
   const [query, setQuery] = useState("");
-  const threads = useThreads();
+  const threads = useThreads();
+  const visible = useMemo(() => filterThreads(threads, query), [threads, query]);
+  useVisibleThreadIds(visible.map((t) => t.id));
 
   return (
     <aside className="flex w-64 flex-col border-r">
-      <ThreadList threads={threads} />
+      <ThreadList threads={visible} />
     </aside>
   );
`,
			},
		},
	},
	{
		work = {
			{.Command, "git status --short"},
			{.Read, "src/main.odin"},
			{.Read, "src/chat.odin"},
			{.Edit, "src/chat.odin"},
			{.Command, "./build.sh"},
		},
		reply = `
I looked through §src/chat.odin§ and made the change there. The timeline now measures every message first, then draws only the ones that intersect the viewport, so long threads stay cheap.

A few notes:

- Layouts are cached per message and keyed on **width** and **text length**, so streaming only re-lays out the message that is growing.
- Scrolling eases toward a target and sticks to the bottom while new content arrives, unless you scroll up.
- Work groups collapse automatically once the agent finishes.

§§§odin
if t.stick do t.scroll_target = max_scroll
t.scroll += (t.scroll_target - t.scroll) * (1 - math.exp(-ui.dt * 18))
§§§

The build is clean. Anything else you want me to tune?
`,
		diffs = {
			{
				"src/chat.odin",
				`
@@ -120,8 +120,14 @@ draw_timeline :: proc(t: ^Thread, r: rl.Rectangle) {
     y := r.y + 28 - t.scroll
     for m in t.messages {
         h := msg_height(m, col_w)
-        draw_message(m, col_x, y, col_w, h, r)
+        if y + h > r.y - 50 && y < r.y + r.height + 50 {
+            draw_message(m, col_x, y, col_w, h, r)
+        }
         y += h + GAP
     }
`,
			},
		},
	},
	{
		work = {
			{.Read, "package.json"},
			{.Command, "bun run lint"},
			{.Edit, "src/lib/format.ts"},
			{.Command, "bun run test -- format"},
		},
		reply = `
Done. The lint failure came from §formatRelativeTime§ returning §NaN m§ for timestamps in the future, so I clamped negative deltas to **now**.

§§§ts
const delta = Math.max(0, Date.now() - timestamp);
§§§

Lint and the §format§ tests pass.
`,
		diffs = {
			{
				"src/lib/format.ts",
				`
@@ -3,7 +3,7 @@
 export function formatRelativeTime(timestamp: number): string {
-  const delta = Date.now() - timestamp;
+  const delta = Math.max(0, Date.now() - timestamp);
   if (delta < 60_000) return "now";
   if (delta < 3_600_000) return Math.floor(delta / 60_000) + "m";
   if (delta < 86_400_000) return Math.floor(delta / 3_600_000) + "h";
`,
			},
		},
	},
}
