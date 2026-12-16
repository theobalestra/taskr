package taskrio

import "base:runtime"
import "core:encoding/uuid"
import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"

import "../constants"

@(private)
EXPLAINER :: "\n# Anything above this line will be used for the task description.\n# Descriptions will be written in a markdown format"

get_user_description_input :: proc(allocator := context.allocator) -> (string, bool) {
	tmp_dir, tmp_err := os.temp_directory(context.temp_allocator)
	if tmp_err != nil {
		log.fatalf("could not get tmp dir: %v", tmp_err)
		return "", false
	}


	taskr_tmp_dir, alloc_err := filepath.join(
		[]string{tmp_dir, constants.CONFIG_DIR},
		context.temp_allocator,
	)

	if alloc_err != nil {
		log.fatalf("could not allocate: %v", alloc_err)
		return "", false
	}

	if (!os.exists(taskr_tmp_dir) || !os.is_dir(taskr_tmp_dir)) {
		make_tmp_err := os.make_directory_all(taskr_tmp_dir)
		if make_tmp_err != nil {
			log.fatalf("could not make tmp dir to get input: %v", make_tmp_err)
			return "", false
		}
	}


	id, u_err := uuid.to_string(uuid.generate_v7())
	if u_err != nil {
		log.fatalf("could not get uuid to get input: %v", u_err)
		return "", false
	}

	tmp_name := fmt.tprintf("tmp_%s", id)

	file_path: string
	file_path, alloc_err = filepath.join([]string{taskr_tmp_dir, tmp_name}, context.temp_allocator)
	if alloc_err != nil {
		log.errorf("could not allocate: %v", alloc_err)
		return "", false
	}

	make_err := os.write_entire_file_from_string(file_path, EXPLAINER)
	if make_err != nil {
		log.errorf("failed to make tmp file: %v", make_err)
		return "", false
	}

	defer os.remove(file_path)

	cmd := os.Process_Desc {
		command = []string{"vim", file_path},
		stderr  = os.stderr,
		stdin   = os.stdin,
		stdout  = os.stdout,
	}

	p, p_err := os.process_start(cmd)
	if p_err != nil {
		log.errorf("failed to open for input: %v", p_err)
		return "", false
	}

	s, pw_err := os.process_wait(p)
	if pw_err != nil {
		log.errorf("failed to wait for input: %v", pw_err)
		return "", false
	}

	if !s.exited || s.exit_code != 0 {
		return "", false
	}

	contents, r_err := os.read_entire_file(file_path, context.allocator)
	if r_err != nil {
		log.errorf("failed to open tmp file: %v", r_err)
		return "", false
	}
	defer delete(contents)

	str_contents := string(contents)
	raw := str_contents

	if idx := strings.index(str_contents, EXPLAINER); idx != -1 {
		raw = str_contents[:idx]
	}

	return strings.clone(strings.trim_space(raw), allocator), true
}

sanitize_alphanumeric :: proc(
	s: string,
	allocator := context.allocator,
) -> (
	cleansed: string,
	error: runtime.Allocator_Error,
) {
	sb: strings.Builder
	strings.builder_init(&sb, allocator) or_return

	for r in strings.trim_space(s) {
		switch r {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9':
			strings.write_rune(&sb, r)
		case:
			break
		}
	}

	return strings.to_string(sb), nil
}
