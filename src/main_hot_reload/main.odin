package main

import "core:dynlib"
import "core:fmt"
import "core:os"
import "core:time"

LIB_PATH :: "build/hot/app.dylib"

App_API :: struct {
	lib:             dynlib.Library,
	init_window:     proc(),
	init:            proc(args: []string),
	update:          proc() -> bool,
	shutdown:        proc(),
	shutdown_window: proc(),
	memory:          proc() -> rawptr,
	memory_size:     proc() -> int,
	hot_reloaded:    proc(mem: rawptr),
	force_restart:   proc() -> bool,
	modified:        time.Time,
	version:         int,
}

load_api :: proc(version: int) -> (api: App_API, ok: bool) {
	info, err := os.stat(LIB_PATH, context.temp_allocator)
	if err != nil do return
	copy_path := fmt.tprintf("build/hot/app_%d.dylib", version)
	data, read_err := os.read_entire_file(LIB_PATH, context.temp_allocator)
	if read_err != nil do return
	if os.write_entire_file(copy_path, data) != nil do return
	if _, ok = dynlib.initialize_symbols(&api, copy_path, "app_", "lib"); !ok {
		fmt.eprintln("hot reload: failed to load", copy_path, dynlib.last_error())
		return
	}
	api.modified = info.modification_time
	api.version = version
	return api, true
}

lib_modified :: proc() -> (time.Time, bool) {
	info, err := os.stat(LIB_PATH, context.temp_allocator)
	if err != nil do return {}, false
	return info.modification_time, true
}

main :: proc() {
	version := 0
	api, ok := load_api(version)
	if !ok {
		fmt.eprintln("hot reload: could not load", LIB_PATH)
		os.exit(1)
	}
	old_apis: [dynamic]App_API

	api.init_window()
	api.init(os.args)

	for api.update() {
		free_all(context.temp_allocator)
		if api.force_restart() {
			api.shutdown()
			api.init(os.args)
			fmt.println("hot reload: state reset")
		}
		mod, exists := lib_modified()
		if !exists || time.diff(api.modified, mod) <= 0 do continue
		version += 1
		new_api, loaded := load_api(version)
		if !loaded do continue
		if api.memory_size() != new_api.memory_size() {
			api.shutdown()
			new_api.init(os.args)
			fmt.println("hot reload: state layout changed, restarted app state")
		} else {
			new_api.hot_reloaded(api.memory())
			fmt.println("hot reload: reloaded")
		}
		append(&old_apis, api)
		api = new_api
	}

	api.shutdown()
	api.shutdown_window()
	for a in old_apis do dynlib.unload_library(a.lib)
	dynlib.unload_library(api.lib)
}
