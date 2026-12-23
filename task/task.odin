package task

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:os"
import "core:path/filepath"
import "core:terminal/ansi"
import "core:text/table"

@(private)
TASK_FILE :: "task.json"
@(private)
DESCRIPTION_FILE :: "description.md"

TaskStatus :: enum u32 {
	Filed,
	InProgress,
	Done,
	WontDo,
}

TaskType :: enum u32 {
	Task,
	Bug,
	Spike,
}

Task :: struct {
	status:      TaskStatus,
	type:        TaskType,
	priority:    int,
	id:          u64,
	name:        string,
	author:      string,
	scope:       string,
	tags:        [dynamic]string,
	description: string,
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

@(private)
Disk_Task :: struct {
	status:   TaskStatus,
	type:     TaskType,
	priority: int,
	name:     string,
	author:   string,
	tags:     [dynamic]string,
}

persist :: proc(task: Task, task_folder: string) -> Persist_Error {
	if task.id == 0 {
		return Task_Error.NoTaskId
	}

	task_file_path := filepath.join(
		[]string{task_folder, TASK_FILE},
		context.temp_allocator,
	) or_return

	task_f := os.open(task_file_path, os.File_Flags{.Write, .Create, .Read, .Trunc}) or_return
	defer os.close(task_f)

	json.marshal_to_writer(
		os.to_writer(task_f),
		Disk_Task {
			status = task.status,
			type = task.type,
			priority = task.priority,
			name = task.name,
			author = task.author,
			tags = task.tags,
		},
		json.Marshal_Options{pretty = true, use_enum_names = true},
	) or_return

	if task.description != "" {
		desc_file_path := filepath.join(
			[]string{task_folder, DESCRIPTION_FILE},
			context.temp_allocator,
		) or_return

		desc_f := os.open(desc_file_path, os.File_Flags{.Write, .Create, .Read, .Trunc}) or_return
		defer os.close(desc_f)

		_ = os.write_string(desc_f, task.description) or_return
	}

	return nil
}

Task_Load_Error :: enum u32 {
	None,
	TaskNotFound,
}

Load_Error :: union #shared_nil {
	Task_Load_Error,
	os.Error,
	json.Unmarshal_Error,
	runtime.Allocator_Error,
}

load :: proc(
	t: ^Task,
	task_folder: string,
	scope: string,
	id: u64,
	skip_description := false,
	allocator := context.allocator,
) -> Load_Error {
	task_file_path := filepath.join(
		[]string{task_folder, TASK_FILE},
		context.temp_allocator,
	) or_return
	desc_file_path := filepath.join(
		[]string{task_folder, DESCRIPTION_FILE},
		context.temp_allocator,
	) or_return

	if (!os.exists(task_file_path)) {
		return Task_Load_Error.TaskNotFound
	}

	b: []byte

	b = os.read_entire_file(task_file_path, context.temp_allocator) or_return
	json.unmarshal(b, t) or_return

	t.scope = scope
	t.id = id

	if (!skip_description && os.exists(desc_file_path)) {
		b = os.read_entire_file(desc_file_path, allocator) or_return
		t.description = string(b)
	}
	return nil
}

get_print_id :: proc(task: Task) -> string {
	return fmt.tprintf("%s-%i", task.scope, task.id)
}

pretty_print :: proc(task: Task, w: io.Writer) {
	fmt.wprintf(
		w,
		"%s%s%s\n\nName: %s\nType: ",
		ansi.CSI + ansi.BOLD + ";" + ansi.UNDERLINE + ansi.SGR,
		get_print_id(task),
		ansi.CSI + ansi.RESET + ansi.SGR,
		task.name,
	)

	type_color: string
	switch task.type {
	case .Task:
		type_color = ansi.CSI + ansi.BG_WHITE + ";" + ansi.FG_BLUE + ansi.SGR
	case .Bug:
		type_color = ansi.CSI + ansi.BG_WHITE + ";" + ansi.FG_BRIGHT_RED + ansi.SGR
	case .Spike:
		type_color = ansi.CSI + ansi.BG_WHITE + ";" + ansi.FG_GREEN + ansi.SGR
	}

	fmt.wprintf(w, "%s %v %s\nStatus: ", type_color, task.type, ansi.CSI + ansi.RESET + ansi.SGR)

	status_color: string
	switch task.status {
	case .Filed:
		status_color = ansi.CSI + ansi.BG_WHITE + ";" + ansi.FG_BLACK + ansi.SGR
	case .InProgress:
		status_color = ansi.CSI + ansi.BG_BLUE + ";" + ansi.FG_BLACK + ansi.SGR
	case .Done:
		status_color = ansi.CSI + ansi.BG_GREEN + ";" + ansi.FG_BLACK + ansi.SGR
	case .WontDo:
		status_color = ansi.CSI + ansi.BG_RED + ";" + ansi.FG_BLACK + ansi.SGR
	}

	fmt.wprintf(w, "%s %v %s\n", status_color, task.status, ansi.CSI + ansi.RESET + ansi.SGR)
	fmt.wprintf(w, "Priority: %d\nAuthor: %s\n", task.priority, task.author)

	if len(task.tags) > 0 {
		fmt.wprintf(w, "Tags:\n")
		for t in task.tags {
			fmt.wprintf(w, "  - %s\n", t)
		}
	}

	if len(task.description) > 0 {
		fmt.wprintf(w, "\n----------------------------------\n\n%s\n", task.description)
	} else {
		fmt.wprintf(w, "")
	}
}

row_print :: proc(task: Task, t: ^table.Table) {
	type_color: string
	switch task.type {
	case .Task:
		type_color = ansi.CSI + ansi.BG_WHITE + ";" + ansi.FG_BLUE + ansi.SGR
	case .Bug:
		type_color = ansi.CSI + ansi.BG_WHITE + ";" + ansi.FG_BRIGHT_RED + ansi.SGR
	case .Spike:
		type_color = ansi.CSI + ansi.BG_WHITE + ";" + ansi.FG_GREEN + ansi.SGR
	}

	status_color: string
	switch task.status {
	case .Filed:
		status_color = ansi.CSI + ansi.BG_WHITE + ";" + ansi.FG_BLACK + ansi.SGR
	case .InProgress:
		status_color = ansi.CSI + ansi.BG_BLUE + ";" + ansi.FG_BLACK + ansi.SGR
	case .Done:
		status_color = ansi.CSI + ansi.BG_GREEN + ";" + ansi.FG_BLACK + ansi.SGR
	case .WontDo:
		status_color = ansi.CSI + ansi.BG_RED + ";" + ansi.FG_BLACK + ansi.SGR
	}

	table.row(
		t,
		get_print_id(task),
		task.name,
		fmt.tprintf("%s %-5v %s", type_color, task.type, ansi.CSI + ansi.RESET + ansi.SGR),
		fmt.tprintf("%s %-10v %s", status_color, task.status, ansi.CSI + ansi.RESET + ansi.SGR),
		task.priority,
		task.author,
	)
}
