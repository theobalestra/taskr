package project

import "../constants"
import taskrio "../io"
import "../task"
import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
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

add_project_task :: proc(p: ^Project, t: ^task.Task, allocator := context.allocator) -> Error {
	if t.scope == "" {
		t.scope = get_project_default_scope(p) or_return
	} else {
		t.scope = strings.to_upper(t.scope, context.temp_allocator) or_return
	}

	scope_folder := get_project_scope_path(p, t.scope, context.temp_allocator) or_return
	id := get_project_scope_next_id(scope_folder) or_return

	t.id = id

	task_folder := filepath.join(
		[]string{scope_folder, fmt.tprint(t.id)},
		context.temp_allocator,
	) or_return

	if !os.exists(task_folder) {
		os.make_directory_all(task_folder) or_return
	}

	task.persist(t^, task_folder) or_return

	return nil
}
