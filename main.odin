package main

import "base:runtime"
import "constants"
import "core:encoding/json"
import "core:flags"
import "core:fmt"
import "core:os"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:text/table"

import "global"
import taskrio "io"
import "project"
import "task"


Cmd_Error :: union #shared_nil {
	project.Error,
	global.Error,
	os.Error,
	runtime.Allocator_Error,
	json.Marshal_Error,
	Maybe(string),
}

Cmd :: struct($T: typeid) {
	handler: proc(flags: T) -> Cmd_Error,
	help:    proc(),
}

CLI_Op_Handler :: proc(args: []string) -> int

print_flag_helper :: proc(flag: string, explainer: string) {
	fmt.printfln("\n\t%s\n\t\t%s", flag, explainer)
}

Help_Flags :: struct {}

print_help :: proc() {
	fmt.println(constants.TAG_LINE)
	fmt.printfln(constants.USAGE_FMT, "command")
	fmt.println("Commands:")
	fmt.println("\tadd        Adds a local task")
	fmt.println("\tcomplete   Completes the task")
	fmt.println("\tedit       Edits a local task")
	fmt.println("\tget        Gets a local task")
	fmt.println("\tinit       Inits the current directory for taskr")
	fmt.println("\nFor further details on a command, invoke command help:")
	fmt.println("\te.g. `taskr add --help`")
}

help := Cmd(Help_Flags) {
	help = proc() {
		print_help()
	},
	handler = proc(f: Help_Flags) -> Cmd_Error {
		print_help()
		return nil
	},
}

Version_Flags :: struct {}

version := Cmd(Version_Flags) {
	help = proc() {
		fmt.printfln("Taskr %s", constants.VERSION)
	},
	handler = proc(flags: Version_Flags) -> Cmd_Error {
		fmt.printfln("Taskr %s", constants.VERSION)
		return nil
	},
}

Init_Flags :: struct {
	overflow: [dynamic]string `usage:"The name to use for the project"`,
}

init := Cmd(Init_Flags) {
	help = proc() {
		flags.write_usage(os.to_stream(os.stdout), Init_Flags, "taskr init", .Unix)
	},
	handler = proc(flags: Init_Flags) -> Cmd_Error {
		wd := os.getwd(context.allocator) or_return

		p := project.Project {
			dir = wd,
			config = project.ProjectConfig {
				name = len(flags.overflow) > 0 ? strings.join(flags.overflow[:], " ") : os.base(wd),
			},
		}

		created := project.setup_project(&p) or_return

		if created {
			fmt.printfln("Project '%s' initialized at %s", p.config.name, p.dir)
		} else {
			fmt.printfln("Project '%s' already exists at %s", p.config.name, p.dir)
		}

		return nil
	},
}

Add_Flags :: struct {
	tags:     [dynamic]string `args:"name=tag,short=t" usage:"Tags to put on the task"`,
	overflow: [dynamic]string `usage:"The name of the task"`,
	scope:    string `args:"name=scope,short=sc" usage:"Defines the scope for the task"`,
	priority: int `args:"name=priority,short=p" usage:"Sets the priority on a task"`,
	status:   task.TaskStatus `args:"name=status,short=s" usage:"Possible values are: 'Filed', 'InProgress', 'Done', 'WontDo'. Default: 'Filed'"`,
	type:     task.TaskType `args:"name=type,short=y" usage:"Possible values are: 'Task', 'Bug', 'Spike'. Default: 'Task'"`,
}

add := Cmd(Add_Flags) {
	help = proc() {
		flags.write_usage(os.to_stream(os.stdout), Add_Flags, "taskr add", .Unix)
	},
	handler = proc(f: Add_Flags) -> Cmd_Error {
		if (len(f.overflow) == 0) {
			return Maybe(string)("task name is required")
		}

		scope := ""
		if (f.scope != "") {
			scope = taskrio.sanitize_alphanumeric(f.scope) or_return

			if (len(scope) < 2 || len(scope) > 5) {
				return Maybe(string)("scope must be between 2-5 characters")
			}
		}

		cfg: global.GlobalConfig
		global.resolve_global_config(&cfg) or_return
		defer global.destroy_global(&cfg)

		wd := os.getwd(context.allocator) or_return

		p: project.Project
		project.load_project(&p, wd) or_return


		if cfg.username == "" {
			success := global.prompt_and_write_username(&cfg) or_return

			if !success {
				return Maybe(string)("username not inputed")
			}
		}

		inp, ok := taskrio.get_user_description_input()
		if !ok {
			return Maybe(string)("aborted during description input")
		}

		defer delete(inp)

		name := strings.join(f.overflow[:], " ", context.allocator) or_return

		t := task.Task {
			status      = f.status,
			type        = f.type,
			priority    = f.priority,
			name        = name,
			scope       = scope,
			author      = cfg.username,
			tags        = f.tags,
			description = inp,
		}

		slice.sort(t.tags[:])
		resize(&t.tags, len(slice.unique(t.tags[:])))

		project.add_project_task(&p, &t) or_return

		fmt.printfln("Task %s created", task.get_print_id(t))
		return nil
	},
}

Opt_Int :: struct {
	value:  int,
	is_set: bool,
}

Opt_TaskStatus :: struct {
	value:  task.TaskStatus,
	is_set: bool,
}

Edit_Flags :: struct {
	tags:        [dynamic]string `args:"name=tag,short=t" usage:"Tags to set. Will override all tags. Cannot be used with --remove-tag and --add-tag"`,
	add_tags:    [dynamic]string `args:"name=add-tag,short=a" usage:"Tags to add. Will preserve all other tags. Cannot be used with --tag"`,
	remove_tags: [dynamic]string `args:"name=remove-tag,short=r" usage:"Tags to remove. Will preserve all other tags. Cannot be used with --tag"`,
	id:          string `args:"pos=0,required" usage:"The task id. Format: {scope}-{id}"`,
	name:        string `args:"name=name,short=n" usage:"The name to set for the task"`,
	priority:    Maybe(int) `args:"name=priority,short=p" usage:"The priority to set for the tag"`,
	status:      Maybe(
		task.TaskStatus,
	) `args:"name=status,short=s" usage:"Possible values are: 'Filed', 'InProgress', 'Done', 'WontDo'"`,
	type:        Maybe(
		task.TaskType,
	) `args:"name=type,short=y" usage:"Possible values are: 'Task', 'Bug', 'Spike'"`,
}

edit := Cmd(Edit_Flags) {
	help = proc() {
		flags.write_usage(os.to_stream(os.stdout), Edit_Flags, "taskr edit", .Unix)
	},
	handler = proc(f: Edit_Flags) -> Cmd_Error {
		if (len(f.tags) > 0 && (len(f.add_tags) > 0 || len(f.remove_tags) > 0)) {
			return Maybe(string)("cannot specify --tag with --add-tag/--remove-tag")
		}

		cfg: global.GlobalConfig
		global.resolve_global_config(&cfg) or_return
		defer global.destroy_global(&cfg)

		wd := os.getwd(context.allocator) or_return

		p: project.Project
		project.load_project(&p, wd, false) or_return


		if cfg.username == "" {
			success := global.prompt_and_write_username(&cfg) or_return

			if !success {
				return Maybe(string)("username not inputed")
			}
		}

		updates: [dynamic]project.TaskUpdate

		if len(f.tags) > 0 {
			append(&updates, project.TaskUpdateTags{tags = f.tags})
		}

		if len(f.add_tags) > 0 || len(f.remove_tags) > 0 {
			append(&updates, project.TaskUpdatePatchTags{add = f.add_tags, remove = f.remove_tags})
		}

		if len(f.name) > 0 {
			append(&updates, project.TaskUpdateName{name = f.name})
		}

		if f.priority != nil {
			append(&updates, project.TaskUpdatePriority{priority = f.priority.(int)})

		}

		if f.status != nil {
			append(&updates, project.TaskUpdateStatus{status = f.status.(task.TaskStatus)})
		}

		if f.type != nil {
			append(&updates, project.TaskUpdateType{type = f.type.(task.TaskType)})
		}
		t := project.update_task(&p, f.id, ..updates[:]) or_return

		fmt.printfln("Task %s updated", task.get_print_id(t))
		return nil
	},
}

Complete_Flags :: struct {
	id: string `args:"pos=0,required" usage:"The task id. Format: {scope}-{id}"`,
}

complete := Cmd(Complete_Flags) {
	help = proc() {
		flags.write_usage(os.to_stream(os.stdout), Complete_Flags, "taskr complete", .Unix)
	},
	handler = proc(f: Complete_Flags) -> Cmd_Error {
		cfg: global.GlobalConfig
		global.resolve_global_config(&cfg) or_return
		defer global.destroy_global(&cfg)

		wd := os.getwd(context.allocator) or_return

		p: project.Project
		project.load_project(&p, wd, false) or_return

		if cfg.username == "" {
			success := global.prompt_and_write_username(&cfg) or_return

			if !success {
				return Maybe(string)("username not inputed")
			}
		}

		t := project.update_task(
			&p,
			f.id,
			project.TaskUpdateStatus{status = task.TaskStatus.Done},
		) or_return

		fmt.printfln("Task %s marked as completed", task.get_print_id(t))
		return nil
	},
}

Output_Type :: enum {
	default,
	json,
}
Get_Flags :: struct {
	id:     string `args:"pos=0,required" usage:"The task id. Format: {scope}-{id}"`,
	output: Output_Type `args:"name=output" usage:"The output format for the task. Supported are 'default' or 'json'"`,
}

get := Cmd(Get_Flags) {
	help = proc() {
		flags.write_usage(os.to_stream(os.stdout), Get_Flags, "taskr get", .Unix)
	},
	handler = proc(f: Get_Flags) -> Cmd_Error {
		wd := os.getwd(context.allocator) or_return

		p: project.Project
		project.load_project(&p, wd, false) or_return

		t := project.find_task(&p, f.id) or_return

		switch (f.output) {
		case .default:
			task.pretty_print(t, os.to_writer(os.stdout))
		case .json:
			json.marshal_to_writer(
				os.to_writer(os.stdout),
				t,
				json.Marshal_Options{pretty = true, use_enum_names = true},
			) or_return
			fmt.println("")
		}

		return nil
	},
}

List_Flags :: struct {}

list := Cmd(List_Flags) {
	help = proc() {
		flags.write_usage(os.to_stream(os.stdout), List_Flags, "taskr list", .Unix)
	},
	handler = proc(f: List_Flags) -> Cmd_Error {
		wd := os.getwd(context.allocator) or_return

		p: project.Project
		project.load_project(&p, wd, false) or_return

		tasks := project.list_tasks(&p) or_return

		t: table.Table
		table.init(&t)
		table.padding(&t, 1, 1)

		table.header(&t, "ID", "Name", "Type", "Status", "Priority", "Author")

		for tsk in tasks {
			task.row_print(tsk, &t)
		}

		table.write_plain_table(os.to_writer(os.stdout), &t, proc(str: string) -> (width: int) {
			in_escape := false
			for r in str {
				if in_escape {
					if r == 'm' {
						in_escape = false
					}
					continue
				}
				if r == '\x1b' {
					in_escape = true
					continue
				}
				width += 1
			}
			return
		})
		return nil
	},
}

run_cmd :: proc(cmd: Cmd($T), args: []string) -> int {
	opts: T
	#partial switch err in flags.parse(&opts, args, .Unix) {
	case flags.Help_Request:
		cmd.help()
		return 0
	case nil:
		cmd_err := cmd.handler(opts)
		if cmd_err != nil {
			#partial switch e in cmd_err {
			case project.Error:
				if e == .MisconfiguredDefaultProjectScope {
					fmt.eprintfln(
						"command failed: the default project key must be 2-5 characters and must only contain a-z,A-Z,0-9",
					)
					return 1
				}

				if e == task.Load_Error(task.Task_Load_Error.TaskNotFound) {
					fmt.eprintfln("command failed: the task could not be found")
					return 1
				}
			}

			fmt.eprintfln("command failed: %v", cmd_err)
			return 1
		}
		return 0
	case:
		fmt.eprintfln("Error processing flags: %v", err)
		return 1
	}
}

main :: proc() {
	flags.register_type_setter(
		proc(
			data: rawptr,
			data_type: typeid,
			unparsed_value: string,
			args_tag: string,
		) -> (
			error: string,
			handled: bool,
			alloc_error: runtime.Allocator_Error,
		) {
			switch data_type {
			case Maybe(int):
				handled = true
				if val, ok := strconv.parse_int(unparsed_value); !ok {
					error = fmt.tprintf("invalid int %s", unparsed_value)
				} else {
					(cast(^Maybe(int))data)^ = val
				}
				break
			case Maybe(task.TaskStatus):
				handled = true
				if val, ok := reflect.enum_from_name(task.TaskStatus, unparsed_value); !ok {
					error = fmt.tprintf("invalid TaskStatus %s", unparsed_value)
				} else {
					(cast(^Maybe(task.TaskStatus))data)^ = val
				}
				break
			case Maybe(task.TaskType):
				handled = true
				if val, ok := reflect.enum_from_name(task.TaskType, unparsed_value); !ok {
					error = fmt.tprintf("invalid TaskType %s", unparsed_value)
				} else {
					(cast(^Maybe(task.TaskType))data)^ = val
				}
				break
			}

			return
		},
	)
	if len(os.args) < 2 {
		help.help()
		return
	}

	cmd := os.args[1]
	args := os.args[2:]

	switch cmd {
	case "help":
		os.exit(run_cmd(help, args))
	case "add":
		os.exit(run_cmd(add, args))
	case "complete":
		os.exit(run_cmd(complete, args))
	case "edit":
		os.exit(run_cmd(edit, args))
	case "get":
		os.exit(run_cmd(get, args))
	case "list":
		os.exit(run_cmd(list, args))
	case "version":
		os.exit(run_cmd(version, args))
	case "init":
		os.exit(run_cmd(init, args))
	case:
		fmt.printfln("Unrecognized command: %s", cmd)
		help.help()
		os.exit(1)
	}
}
