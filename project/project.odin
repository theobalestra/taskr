package project

import "../constants"
import taskrio "../io"
import "../task"
import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:sort"
import "core:strconv"
import "core:strings"

Project_Error :: enum {
	None,
	CouldNotResolveProject,
	ConfigFileNotFound,
	MisconfiguredDefaultProjectScope,
}

Error :: union #shared_nil {
	Project_Error,
	os.Error,
	json.Unmarshal_Error,
	json.Marshal_Error,
	runtime.Allocator_Error,
	task.Persist_Error,
	task.Load_Error,
}

ProjectConfig :: struct {
	name:          string `json:"name"`,
	default_scope: string `json:"default_scope,omitempty"`,
}

destroy_project_config :: proc(pc: ^ProjectConfig) {
	delete(pc.name)
}

Project :: struct {
	config: ProjectConfig,
	dir:    string,
}

destroy_project :: proc(p: ^Project) {
	delete(p.dir)
	destroy_project_config(&p.config)
}

@(private)
get_project_dir_path :: proc(
	p: ^Project,
	allocator := context.allocator,
) -> (
	path: string,
	err: Error,
) {
	return filepath.join([]string{p.dir, constants.TASKR_DIR}, allocator)
}

@(private)
get_project_config_path :: proc(
	p: ^Project,
	allocator := context.allocator,
) -> (
	path: string,
	err: Error,
) {
	return filepath.join(
		[]string{p.dir, constants.TASKR_DIR, constants.CONFIG_FILE_NAME},
		allocator,
	)
}

@(private)
get_project_scope_path :: proc(
	p: ^Project,
	scope: string,
	allocator := context.allocator,
) -> (
	path: string,
	err: Error,
) {
	return filepath.join([]string{p.dir, constants.TASKR_DIR, scope}, allocator)
}

@(private)
load_project_config :: proc(p: ^Project) -> (loaded: bool, err: Error) {
	project_config_path := get_project_config_path(p, context.temp_allocator) or_return

	if !os.exists(project_config_path) {
		return false, nil
	}

	b: []byte

	b = os.read_entire_file(project_config_path, context.temp_allocator) or_return
	json.unmarshal(b, &p.config) or_return

	return true, nil
}

@(private)
persist_project_config_update :: proc(p: ^Project) -> Error {
	project_config_path := get_project_config_path(p, context.temp_allocator) or_return

	f := os.open(project_config_path, os.File_Flags{.Write, .Create, .Read, .Trunc}) or_return
	defer os.close(f)

	json.marshal_to_writer(
		os.to_writer(f),
		p.config,
		json.Marshal_Options{pretty = true},
	) or_return
	return nil
}

@(private)
resolve_project_folder :: proc(
	start: string,
	allocator := context.allocator,
) -> (
	project_dir: string,
	found: bool,
	err: Error,
) {
	dir := start

	checker_loop: for {
		taskr_dir := filepath.join(
			[]string{dir, constants.TASKR_DIR},
			context.temp_allocator,
		) or_return

		if os.is_dir(taskr_dir) {
			return strings.clone(dir, allocator), true, nil
		}

		next := os.dir(dir)
		if next == "." || next == dir {
			break checker_loop
		}

		dir = next
	}

	return "", false, nil
}

setup_project :: proc(p: ^Project, allocator := context.allocator) -> (created: bool, err: Error) {
	taskr_dir := filepath.join(
		[]string{p.dir, constants.TASKR_DIR},
		context.temp_allocator,
	) or_return

	if (!os.exists(taskr_dir) || !os.is_dir(taskr_dir)) {
		os.make_directory_all(taskr_dir) or_return
		persist_project_config_update(p) or_return

		return true, nil
	}

	loaded := load_project_config(p) or_return

	if !loaded {
		persist_project_config_update(p) or_return
		return true, nil
	}

	return false, nil
}

load_project :: proc(
	p: ^Project,
	start: string,
	create_if_none: bool = true,
	allocator := context.allocator,
) -> Error {
	project_dir, found := resolve_project_folder(start, allocator) or_return

	if found {
		p.dir = project_dir
		loaded := load_project_config(p) or_return

		if !loaded {
			persist_project_config_update(p) or_return
			return nil
		}

		return nil
	}

	if !create_if_none {
		return Project_Error.CouldNotResolveProject
	}

	p.dir = strings.clone(start, allocator)
	if p.config.name == "" {
		p.config.name = os.base(start)
	}

	_, err := setup_project(p, allocator)

	return err
}

@(private)
get_project_default_scope :: proc(
	p: ^Project,
	allocator := context.allocator,
) -> (
	scope: string,
	err: Error,
) {
	if p.config.default_scope == "" {
		return "DFLT", nil
	}


	scope = strings.to_upper(p.config.default_scope, context.temp_allocator) or_return
	scope = taskrio.sanitize_alphanumeric(scope, context.temp_allocator) or_return

	if len(scope) < 2 || len(scope) > 5 {
		return "", Project_Error.MisconfiguredDefaultProjectScope
	}

	return strings.to_upper(scope, allocator)
}

@(private)
get_project_scope_next_id :: proc(root_scope_folder: string) -> (id: u64, err: Error) {
	if !os.exists(root_scope_folder) {
		return 1, nil
	}

	w := os.walker_create(root_scope_folder)
	defer os.walker_destroy(&w)

	id = 1

	for i in os.walker_walk(&w) {
		_ = os.walker_error(&w) or_return
		os.walker_skip_dir(&w)

		if i.type != .Directory {
			continue
		}

		val, ok := strconv.parse_u64(os.base(i.fullpath), 10)
		if !ok {
			continue
		}

		if val >= id {
			id = val + 1
		}
	}

	return id, nil
}

@(private)
write_task :: proc(p: ^Project, t: task.Task, scope_folder: string) -> Error {
	task_folder := filepath.join(
		[]string{scope_folder, fmt.tprint(t.id)},
		context.temp_allocator,
	) or_return

	if !os.exists(task_folder) {
		os.make_directory_all(task_folder) or_return
	}

	task.persist(t, task_folder) or_return
	return nil
}


add_project_task :: proc(p: ^Project, t: ^task.Task) -> Error {
	if t.scope == "" {
		t.scope = get_project_default_scope(p) or_return
	} else {
		t.scope = strings.to_upper(t.scope, context.temp_allocator) or_return
	}

	scope_folder := get_project_scope_path(p, t.scope, context.temp_allocator) or_return
	id := get_project_scope_next_id(scope_folder) or_return

	t.id = id

	write_task(p, t^, scope_folder) or_return

	return nil
}

find_task :: proc(
	p: ^Project,
	id: string,
	allocator := context.allocator,
) -> (
	t: task.Task,
	err: Error,
) {
	idp := id

	parts: [dynamic]string

	for part in strings.split_iterator(&idp, "-") {
		append(&parts, part)
	}

	if (len(parts) != 2) {
		return task.Task{}, task.Load_Error(.TaskNotFound)
	}

	scope := strings.to_upper(parts[0], allocator) or_return

	scope_folder := get_project_scope_path(p, scope, context.temp_allocator) or_return
	task_folder := filepath.join(
		[]string{scope_folder, parts[1]},
		context.temp_allocator,
	) or_return

	num_id, ok := strconv.parse_u64(parts[1], 10)
	if !ok {
		return task.Task{}, task.Load_Error(.TaskNotFound)
	}

	task.load(&t, task_folder, scope, num_id) or_return

	return t, nil
}

TaskUpdateName :: struct {
	name: string,
}

TaskUpdateStatus :: struct {
	status: task.TaskStatus,
}

TaskUpdateType :: struct {
	type: task.TaskType,
}

TaskUpdatePriority :: struct {
	priority: int,
}

TaskUpdateTags :: struct {
	tags: [dynamic]string,
}

TaskUpdatePatchTags :: struct {
	remove: [dynamic]string,
	add:    [dynamic]string,
}

TaskUpdate :: union {
	TaskUpdateName,
	TaskUpdateStatus,
	TaskUpdateType,
	TaskUpdatePriority,
	TaskUpdateTags,
	TaskUpdatePatchTags,
}

update_task :: proc(p: ^Project, id: string, updates: ..TaskUpdate) -> (t: task.Task, err: Error) {
	t = find_task(p, id) or_return
	scope_folder := get_project_scope_path(p, t.scope, context.temp_allocator) or_return

	for update in updates {
		switch u in update {
		case TaskUpdateName:
			t.name = u.name
		case TaskUpdateStatus:
			t.status = u.status
		case TaskUpdateType:
			t.type = u.type
		case TaskUpdatePriority:
			t.priority = u.priority
		case TaskUpdateTags:
			t.tags = u.tags
			slice.sort(t.tags[:])
			resize(&t.tags, len(slice.unique(t.tags[:])))
		case TaskUpdatePatchTags:
			append(&t.tags, ..u.add[:])
			slice.sort(t.tags[:])
			resize(&t.tags, len(slice.unique(t.tags[:])))

			for i := len(t.tags) - 1; i >= 0; i -= 1 {
				if _, found := slice.linear_search(u.remove[:], t.tags[i]); found {
					ordered_remove(&t.tags, i)
				}
			}
		}
	}

	write_task(p, t, scope_folder) or_return
	return t, nil
}

list_tasks :: proc(p: ^Project) -> (tasks: [dynamic]task.Task, err: Error) {
	taskr_dir := get_project_dir_path(p, context.temp_allocator) or_return
	scope_dirs := os.read_all_directory_by_path(taskr_dir, context.temp_allocator) or_return

	for scope_dir in scope_dirs {
		if scope_dir.type != .Directory {
			continue
		}

		scope := scope_dir.name

		task_dirs := os.read_all_directory_by_path(
			scope_dir.fullpath,
			context.temp_allocator,
		) or_return

		for task_dir in task_dirs {
			if task_dir.type != .Directory {
				continue
			}

			num_id, ok := strconv.parse_u64(task_dir.name, 10)
			if !ok {
				continue
			}
			t: task.Task
			if err := task.load(&t, task_dir.fullpath, scope, num_id, skip_description = true);
			   err != nil {
				continue
			} else {
				append(&tasks, t)
			}
		}
	}

	sort.quick_sort_proc(tasks[:], proc(a, b: task.Task) -> int {
		scope_sort := sort.compare_strings(a.scope, b.scope)
		if scope_sort == 0 {
			return sort.compare_u64s(a.id, b.id)
		}

		return scope_sort
	})
	return
}
