package task

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"

TaskStatus :: enum u32 {
	Filed,
	InProgress,
	Done,
	WontDo,
}

parse_task_status :: proc(status: string) -> (TaskStatus, bool) {
	switch status {
	case "filed", "":
		return .Filed, true
	case "in_progress":
		return .InProgress, true
	case "done", "completed":
		return .Done, true
	case "wontdo":
		return .WontDo, true
	}

	return .Filed, false
}

string_task_status :: proc(status: TaskStatus) -> string {
	switch status {
	case .Filed:
		return "filed"
	case .InProgress:
		return "in_progress"
	case .Done:
		return "done"
	case .WontDo:
		return "wontdo"
	}

	unreachable()
}

Task :: struct {
	status:      TaskStatus `json:"status"`,
	priority:    int `json:"priority"`,
	id:          u64 `json:"-"`,
	name:        string `json:"name"`,
	author:      string `json:"author"`,
	scope:       string `json:"scope"`,
	tags:        [dynamic]string `json:"tags"`,
	description: string `json:"-"`,
}

Task_Error :: enum {
	None,
	NoTaskId,
}

Persist_Error :: union #shared_nil {
	Task_Error,
	os.Error,
	json.Marshal_Error,
	runtime.Allocator_Error,
}

persist :: proc(task: Task, task_folder: string) -> Persist_Error {
	if task.id == 0 {
		return Task_Error.NoTaskId
	}

	task_file_path := filepath.join(
		[]string{task_folder, "task.json"},
		context.temp_allocator,
	) or_return

	task_f := os.open(task_file_path, os.File_Flags{.Write, .Create, .Read, .Trunc}) or_return
	defer os.close(task_f)

	json.marshal_to_writer(
		os.to_writer(task_f),
		task,
		json.Marshal_Options{pretty = true, use_enum_names = true},
	) or_return

	if task.description != "" {
		desc_file_path := filepath.join(
			[]string{task_folder, "description.md"},
			context.temp_allocator,
		) or_return

		desc_f := os.open(desc_file_path, os.File_Flags{.Write, .Create, .Read, .Trunc}) or_return
		defer os.close(desc_f)

		_ = os.write_string(desc_f, task.description) or_return
	}

	return nil
}

get_print_id :: proc(task: Task) -> string {
	return fmt.tprintf("%s-%i", task.scope, task.id)
}
