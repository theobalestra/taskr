package global

import "base:runtime"
import "core:bufio"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

import "../constants"


GlobalConfig :: struct {
	username: string,
}

Error :: union #shared_nil {
	os.Error,
	bufio.Scanner_Error,
	runtime.Allocator_Error,
	json.Unmarshal_Error,
	json.Marshal_Error,
}


resolve_global_config :: proc(cfg: ^GlobalConfig) -> Error {
	global_config_dir := ensure_global_config_dir_exists(context.temp_allocator) or_return

	global_config_file := filepath.join(
		[]string{global_config_dir, constants.CONFIG_FILE_NAME},
		context.temp_allocator,
	) or_return

	if (os.exists(global_config_file)) {
		b: []byte

		b = os.read_entire_file(global_config_file, context.temp_allocator) or_return
		json.unmarshal(b, cfg) or_return

		return nil
	}

	write_global_config(global_config_file, cfg) or_return

	return nil
}

persist_update :: proc(cfg: ^GlobalConfig) -> Error {
	global_config_dir := get_global_config_dir(context.temp_allocator) or_return

	global_config_file := filepath.join(
		[]string{global_config_dir, constants.CONFIG_FILE_NAME},
		context.temp_allocator,
	) or_return

	write_global_config(global_config_file, cfg) or_return
	return nil
}

prompt_and_write_username :: proc(cfg: ^GlobalConfig) -> (success: bool, err: Error) {
	s: bufio.Scanner

	bufio.scanner_init(&s, os.to_stream(os.stdin), context.temp_allocator)
	defer bufio.scanner_destroy(&s)

	name: string

	input_loop: for {
		fmt.print("Enter your name: ")
		if !bufio.scan(&s) {
			return false, bufio.scanner_error(&s)
		}

		temp_name := bufio.scanner_text(&s)
		if temp_name == "" {
			fmt.eprintfln("invalid name, must contain characters")
			continue
		}

		name = strings.clone(string(temp_name))
		break input_loop
	}

	fmt.println("name", name)
	cfg^.username = name

	dir_path := ensure_global_config_dir_exists() or_return
	defer delete(dir_path)

	app_config_file := filepath.join(
		[]string{dir_path, constants.CONFIG_FILE_NAME},
		context.temp_allocator,
	) or_return

	write_global_config(app_config_file, cfg) or_return

	return true, nil
}

destroy_global :: proc(cfg: ^GlobalConfig) {
	delete(cfg.username)
}

@(private)
get_global_config_dir :: proc(allocator := context.allocator) -> (path: string, err: Error) {
	base_config := os.user_config_dir(context.temp_allocator) or_return

	global_config_dir := filepath.join(
		[]string{base_config, constants.CONFIG_DIR},
		allocator,
	) or_return

	return global_config_dir, nil
}

@(private)
ensure_global_config_dir_exists :: proc(
	allocator := context.allocator,
) -> (
	path: string,
	err: Error,
) {
	global_config_dir := get_global_config_dir(allocator) or_return

	if (!os.exists(global_config_dir)) {
		os.make_directory_all(global_config_dir) or_return
	}

	return global_config_dir, nil
}

@(private)
write_global_config :: proc(file_path: string, cfg: ^GlobalConfig) -> Error {
	f := os.open(file_path, os.File_Flags{.Write, .Create, .Read, .Trunc}) or_return
	defer os.close(f)

	json.marshal_to_writer(os.to_writer(f), cfg^, json.Marshal_Options{pretty = true}) or_return

	return nil
}
