package main

import "base:runtime"
import "constants"
import "core:flags"
import "core:fmt"
import "core:os"
import "core:strings"

import "global"
import taskrio "io"
import "project"
import "task"


Cmd_Error :: union #shared_nil {
	project.Error,
	global.Error,
	os.Error,
	runtime.Allocator_Error,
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

help := Cmd(Help_Flags) {
	help = proc() {
		fmt.println(constants.TAG_LINE)
		fmt.printfln(constants.USAGE_FMT, "command")
		fmt.println("Commands:")
		fmt.println("\tadd\tAdds a local task")
		fmt.println("\tinit\tInits the current directory for taskr")
		fmt.println("\nFor further details on a command, invoke command help:")
		fmt.println("\te.g. `taskr add -help`")
	},
	handler = proc(f: Help_Flags) -> Cmd_Error {
		fmt.println(constants.TAG_LINE)
		fmt.printfln(constants.USAGE_FMT, "command")
		fmt.println("Commands:")
		fmt.println("\tadd\tAdds a local task")
		fmt.println("\tinit\tInits the current directory for taskr")
		fmt.println("\nFor further details on a command, invoke command help:")
		fmt.println("\te.g. `taskr add -help`")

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
	overflow: [dynamic]string,
}

init := Cmd(Init_Flags) {
	help = proc() {
		fmt.println(constants.TAG_LINE)
		fmt.printfln(constants.USAGE_FMT, "init")
		fmt.println("\n\tinit\tInits the current directory for taskr")
		fmt.println("\t\tExamples:")
		fmt.println("\t\t\ttaskr init                       Initializes the current directory")
		fmt.println(
			"\t\t\ttaskr init Test Project          Initializes the current directory with the project name",
		)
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
	tags:     [dynamic]string `args:"name=tag,short=t"`,
	overflow: [dynamic]string,
	scope:    string `args:"name=scope"`,
	priority: int `args:"name=priority,short=p"`,
	status:   task.TaskStatus `args:"name=status,short=s"`,
}

add := Cmd(Add_Flags) {
	help = proc() {
		fmt.println(constants.TAG_LINE)
		fmt.printfln(constants.USAGE_FMT, "add")
		fmt.println("\n\tadd\tAdds a local task")
		fmt.println("\t\tExamples:")
		fmt.println(
			"\t\t\ttaskr add task with long name                       Creates a task with the name",
		)
		fmt.println(
			"\t\t\ttaskr add -p 100 -status in_progress Add hellope    Creates a task with the specified priority, status, and name",
		)
		fmt.println(
			"\t\t\ttaskr add Add hellope -t starter -t \"Needs QA\"    Creates a task with the specified name and tags",
		)
		fmt.println("\n\tFlags\n")
		print_flag_helper(
			"-p,--priority",
			"Defines the priority for the task. Can be any positive or negative integer",
		)
		print_flag_helper(
			"-s,--status",
			"Defines the status for the task. Acceptable values are \"filed\",\"in_progress\",\"done\",\"wontdo\"",
		)
		print_flag_helper(
			"-t,--tags",
			"Defines the tags for the task. Multiple tags can be defined by chaining together -t arguments multiple times",
		)
	},
	handler = proc(f: Add_Flags) -> Cmd_Error {
		wd := os.getwd(context.allocator) or_return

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
			priority    = f.priority,
			name        = name,
			scope       = scope,
			author      = cfg.username,
			tags        = f.tags,
			description = inp,
		}

		project.add_project_task(&p, &t) or_return

		fmt.printfln("Task %s created", task.get_print_id(t))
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

			switch (data_type) {
			case task.TaskStatus:
				parsed, ok := task.parse_task_status(unparsed_value)
				if !ok {
					return fmt.tprintf("unrecognized TaskStatus '%s'", unparsed_value), true, nil
				}
				ptr := cast(^task.TaskStatus)data
				ptr^ = parsed
				return "", true, nil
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
