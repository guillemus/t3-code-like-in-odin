package main

import app ".."
import "core:os"

main :: proc() {
	app.app_init_window()
	app.app_init(os.args)
	for app.app_update() {}
	app.app_shutdown()
	app.app_shutdown_window()
}
