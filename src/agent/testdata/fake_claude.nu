#!/usr/bin/env -S nu --no-config-file --stdin
# Stands in for claude in the process tests.

def --wrapped main [...args] {
    if ($env.FAKE_MODE? == "live") {
        live_main
        return
    }

    print -e "fake claude stderr"

    mut turn = 0
    for line in (open --raw /dev/stdin | lines) {
        if ($line | from json).type == "control_request" {
            print '{"type":"control_response","response":{"subtype":"success","request_id":"req_1","response":{"models":[{"value":"opus","resolvedModel":"claude-opus","displayName":"Opus","description":"Opus · Everyday","supportedEffortLevels":["low","max"]},{"value":"haiku","displayName":"Haiku"}]}}}'

            # Leaves a process behind that holds stderr open.
            if $env.FAKE_MODE? == "orphan" {
                ^sh -c "sleep 5 >/dev/null &"
                return
            }
            continue
        }

        $turn += 1
        let current = $turn
        let padding = "" | fill --width 200 --character x
        # All in one write, so one read holds many lines.
        let messages = 0..<20 | each {|i|
            {type: assistant, message: {content: [{type: text, text: $"turn($current)-msg($i)-($padding)"}]}} | to json --raw
        }
        print ($messages | append '{"type":"result","subtype":"success","result":"ok"}' | str join "\n")
    }
}

# FAKE_MODE=live follows the real protocol closely enough to test steering. Input is read
# while a turn runs. A prompt with "tool:MS" runs a fake tool for MS milliseconds, and
# messages that arrive meanwhile are folded into the turn when the tool ends. Messages
# that arrive later start a turn of their own. "interrupt" stops the tool, and messages
# still waiting then start their own turns. A prompt with "crash" makes the process exit.
def live_main [] {
    let main_id = 0
    job spawn {
        open --raw /dev/stdin | lines | each {|line| $line | job send $main_id }
        "__eof__" | job send $main_id
    }

    loop {
        let line = job recv
        if $line == "__eof__" { break }
        if (is_control $line) {
            control $line | ignore
            continue
        }
        run_chain (user_text $line)
    }
}

def run_chain [first: string] {
    mut queue = [$first]
    mut continued = false
    loop {
        if ($queue | is-empty) {
            let late = next_user 0ms
            if $late == null {
                emit {type: "system", subtype: "session_state_changed", state: "idle", session_id: "fake-session"}
                return
            }
            $queue = [$late]
        }

        let prompt = $queue.0
        $queue = $queue | skip 1
        let outcome = turn $prompt $continued
        $continued = true
        $queue = $queue ++ $outcome.queued
    }
}

def turn [prompt: string, continued: bool] {
    if not $continued {
        emit {type: "system", subtype: "session_state_changed", state: "running", session_id: "fake-session"}
    }
    emit {type: "system", subtype: "init", session_id: "fake-session", model: "haiku", cwd: $env.PWD, permissionMode: "default", tools: [], claude_code_version: "fake"}
    emit {type: "user", isReplay: true, message: {role: "user", content: $prompt}, session_id: "fake-session"}
    if ($prompt | str contains "crash") { exit 1 }

    mut steers: list<string> = []
    let tool = $prompt | parse -r 'tool:(?<ms>\d+)'
    if ($tool | is-not-empty) {
        emit {type: "assistant", message: {role: "assistant", content: [{type: "tool_use", id: "tool_1", name: "Bash", input: {command: "fake"}}]}, session_id: "fake-session"}
        let stop = (date now) + (($tool.0.ms | into int) * 1ms)
        mut interrupted = false
        while ((date now) < $stop) and (not $interrupted) {
            let line = next_line 20ms
            if $line == null { continue }
            if (is_control $line) {
                $interrupted = control $line
            } else {
                $steers = $steers ++ [(user_text $line)]
            }
        }

        if $interrupted {
            emit {type: "user", message: {role: "user", content: [{type: "tool_result", tool_use_id: "tool_1", is_error: true, content: "interrupted"}]}, session_id: "fake-session"}
            emit {type: "result", subtype: "error_during_execution", is_error: true, result: "", session_id: "fake-session"}
            return {queued: $steers}
        }

        emit {type: "user", message: {role: "user", content: [{type: "tool_result", tool_use_id: "tool_1", content: "done"}]}, session_id: "fake-session"}
        for text in $steers {
            emit {type: "user", isReplay: true, message: {role: "user", content: $text}, session_id: "fake-session"}
        }
    }

    let answer = ([$prompt] ++ $steers | str join " + ")
    emit {type: "stream_event", event: {type: "content_block_delta", index: 0, delta: {type: "text_delta", text: $"answer: ($answer)"}}, session_id: "fake-session"}
    emit {type: "assistant", message: {role: "assistant", content: [{type: "text", text: $"answer: ($answer)"}]}, session_id: "fake-session"}
    emit {type: "result", subtype: "success", is_error: false, result: $"answer: ($answer)", session_id: "fake-session"}
    {queued: []}
}

# The next user message, answering control requests on the way. Null when none came in time.
def next_user [wait: duration] {
    loop {
        let line = next_line $wait
        if $line == null { return null }
        if (is_control $line) {
            control $line | ignore
            continue
        }
        return (user_text $line)
    }
}

# The next line from stdin, null when none came within `wait`.
def next_line [wait: duration] {
    let line = try { job recv --timeout $wait } catch { null }
    if $line == "__eof__" { exit 0 }
    $line
}

def is_control [line: string] {
    ($line | from json).type == "control_request"
}

def user_text [line: string] {
    ($line | from json).message.content
}

# Answers a control request. Returns true for an interrupt.
def control [line: string] {
    let request = $line | from json
    let answer = if $request.request.subtype == "initialize" {
        {models: [{value: "opus", resolvedModel: "claude-opus", displayName: "Opus", description: "Opus · Everyday", supportedEffortLevels: ["low", "max"]}, {value: "haiku", displayName: "Haiku"}]}
    } else {
        {}
    }
    emit {type: "control_response", response: {subtype: "success", request_id: $request.request_id, response: $answer}}
    $request.request.subtype == "interrupt"
}

def emit [value: record] {
    print ($value | to json --raw)
}
