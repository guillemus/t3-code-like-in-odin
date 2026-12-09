package keys

Command :: enum u8 {
	Thread_New,
	Thread_Settle,
	Thread_Snooze,
	Thread_Next,
	Thread_Previous,
	Thread_Stop,
	Thread_Steer_Queued,
	Composer_Send,
	Composer_Send_Alternate,
	Composer_Focus,
	Sidebar_Toggle,
	Search_Focus,
	Model_Picker,
	Settings_Open,
}

commands :: [?]Command {
	.Thread_New,
	.Thread_Settle,
	.Thread_Snooze,
	.Thread_Next,
	.Thread_Previous,
	.Thread_Stop,
	.Thread_Steer_Queued,
	.Composer_Send,
	.Composer_Send_Alternate,
	.Composer_Focus,
	.Sidebar_Toggle,
	.Search_Focus,
	.Model_Picker,
	.Settings_Open,
}

@(private)
Command_Info :: struct {
	name:  string,
	title: string,
}

@(private)
command_info := [Command]Command_Info {
	.Thread_New              = {"thread.new", "New thread"},
	.Thread_Settle           = {"thread.settle", "Settle thread"},
	.Thread_Snooze           = {"thread.snooze", "Snooze thread"},
	.Thread_Next             = {"thread.next", "Next thread"},
	.Thread_Previous         = {"thread.previous", "Previous thread"},
	.Thread_Stop             = {"thread.stop", "Stop turn"},
	.Thread_Steer_Queued     = {"thread.steer_queued", "Steer with first queued message"},
	.Composer_Send           = {"composer.send", "Send message"},
	.Composer_Send_Alternate = {"composer.send_alternate", "Send with alternate follow-up"},
	.Composer_Focus          = {"composer.focus", "Focus composer"},
	.Sidebar_Toggle          = {"sidebar.toggle", "Toggle sidebar"},
	.Search_Focus            = {"search.focus", "Focus search"},
	.Model_Picker            = {"model.picker", "Open model picker"},
	.Settings_Open           = {"settings.open", "Open settings"},
}

command_name :: proc(command: Command) -> string {
	return command_info[command].name
}

command_title :: proc(command: Command) -> string {
	return command_info[command].title
}

command_from_name :: proc(name: string) -> (Command, bool) {
	for command in commands {
		if command_info[command].name == name do return command, true
	}
	return {}, false
}

@(private)
Default :: struct {
	key:     string,
	command: Command,
	expr:    string,
}

@(private)
DEFAULTS :: [?]Default {
	{"mod+n", .Thread_New, ""},
	{"mod+shift+s", .Thread_Settle, ""},
	{"mod+alt+s", .Thread_Snooze, ""},
	{"mod+alt+down", .Thread_Next, ""},
	{"mod+alt+up", .Thread_Previous, ""},
	{"mod+period", .Thread_Stop, "turnRunning"},
	{"mod+shift+enter", .Thread_Steer_Queued, ""},
	{"enter", .Composer_Send, "composerFocus"},
	{"mod+enter", .Composer_Send_Alternate, "composerFocus && turnRunning"},
	{"mod+l", .Composer_Focus, ""},
	{"mod+b", .Sidebar_Toggle, ""},
	{"mod+k", .Search_Focus, ""},
	{"mod+shift+m", .Model_Picker, ""},
	{"mod+comma", .Settings_Open, ""},
}
