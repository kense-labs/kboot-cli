// Standalone KBoot Developer CLI Executable (`k build packages/kboot-cli/main.k -o build/kboot`).
import std;
import os;
import kboot_ddd;
import kboot_cli from ".";

fn main() {
    let argc = arg_count();
    var out: u8[>..] = [];
    if argc < 2 {
        kboot_cli::render_help(out);
        write_stdout(out[..]);
        return;
    }
    var cmd: u8[>..] = [];
    arg(1, cmd);

    if cmd[..] == "help" || cmd[..] == "--help" || cmd[..] == "-h" {
        kboot_cli::render_help(out);
        write_stdout(out[..]);
        return;
    }
    if cmd[..] == "version" || cmd[..] == "--version" {
        write_stdout("kboot 1.0.0 (Pure-K Enterprise DDD Framework + kpm Dev Supervisor)\n");
        return;
    }
    if cmd[..] == "dev" {
        var opts = kboot_cli::DevOptions { .. };
        var i: i64 = 2;
        while i < argc {
            var a: u8[>..] = [];
            arg(i, a);
            if a[..] == "--entry" && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                opts.entry_override = kboot_ddd::clip(v[..], 255);
                i += 2;
            } else if a[..] == "--config" && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                opts.config_path = kboot_ddd::clip(v[..], 255);
                i += 2;
            } else if a[..] == "--dir" && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                opts.project_dir = kboot_ddd::clip(v[..], 255);
                i += 2;
            } else if a[..] == "--host" && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                opts.host_override = kboot_ddd::clip(v[..], 63);
                i += 2;
            } else if a[..] == "--port" && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                opts.port_override = kboot_cli::parse_i32_dec(v[..], 8000);
                i += 2;
            } else if (a[..] == "--workers" || a[..] == "--numprocs") && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                opts.workers_override = kboot_cli::parse_i32_dec(v[..], 1);
                i += 2;
            } else if a[..] == "--proxy" && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                opts.proxy_port = kboot_cli::parse_i32_dec(v[..], 0);
                i += 2;
            } else if a[..] == "--proxy-service" && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                opts.proxy_service = kboot_ddd::clip(v[..], 63);
                i += 2;
            } else if a[..] == "--logs" {
                opts.stream_logs = true;
                i += 1;
            } else if a[..] == "--no-watch" {
                opts.watch = false;
                i += 1;
            } else if a[..] == "--once" {
                opts.once = true;
                i += 1;
            } else {
                i += 1;
            }
        }
        exit(kboot_cli::run_dev_server(opts));
    }
    if cmd[..] == "dev:install-kpm" {
        var prefix: u8[>..] = [];
        var i: i64 = 2;
        while i < argc {
            var a: u8[>..] = []; arg(i, a);
            if a[..] == "--prefix" && i + 1 < argc {
                prefix.clear(); arg(i + 1, prefix);
                i += 2;
            } else { i += 1; }
        }
        exit(kboot_cli::install_kpm_tool(prefix[..]));
    }
    if cmd[..] == "dev:ps" || cmd[..] == "dev:status" || cmd[..] == "dev:stop" || cmd[..] == "dev:logs" || cmd[..] == "dev:restart" {
        let act = cmd[4..];
        var target: u8[>..] = [];
        var dir: u8[>..] = [];
        dir.append(".");
        var tail_lines: i32 = 50;
        var as_json = false;
        var follow = false;
        var i: i64 = 2;
        while i < argc {
            var a: u8[>..] = []; arg(i, a);
            if a[..] == "--dir" && i + 1 < argc {
                dir.clear(); arg(i + 1, dir);
                i += 2;
            } else if a[..] == "--tail" && i + 1 < argc {
                var v: u8[>..] = []; arg(i + 1, v);
                tail_lines = kboot_cli::parse_i32_dec(v[..], 50);
                i += 2;
            } else if a[..] == "--json" {
                as_json = true;
                i += 1;
            } else if a[..] == "--follow" || a[..] == "-f" {
                follow = true;
                i += 1;
            } else if target.len == 0 {
                target.append(a[..]);
                i += 1;
            } else {
                i += 1;
            }
        }
        exit(kboot_cli::run_dev_manage(act, dir[..], target[..], tail_lines, as_json, follow));
    }
    if cmd[..] == "doctor" {
        let ok = kboot_cli::run_doctor(out);
        write_stdout(out[..]);
        exit(if ok { 0 } else { 1 });
    }
    if cmd[..] == "new" && argc >= 3 {
        var name: u8[>..] = []; arg(2, name);
        var dir: u8[>..] = [];
        if argc >= 4 { arg(3, dir); } else { dir.append(name[..]); }
        let ok = kboot_cli::scaffold_project(dir[..], name[..], out);
        write_stdout(out[..]);
        exit(if ok { 0 } else { 1 });
    }
    if cmd[..] == "make:aggregate" && argc >= 4 {
        var ctx: u8[>..] = []; arg(2, ctx);
        var name: u8[>..] = []; arg(3, name);
        kboot_cli::gen_aggregate_code(ctx[..], name[..], out);
        write_stdout(out[..]);
        return;
    }
    if cmd[..] == "make:model" && argc >= 4 {
        var name: u8[>..] = []; arg(2, name);
        var tbl: u8[>..] = []; arg(3, tbl);
        kboot_cli::gen_model_code(name[..], tbl[..], out);
        write_stdout(out[..]);
        return;
    }
    if cmd[..] == "make:listener" && argc >= 4 {
        var ev: u8[>..] = []; arg(2, ev);
        var name: u8[>..] = []; arg(3, name);
        kboot_cli::gen_listener_code(ev[..], name[..], out);
        write_stdout(out[..]);
        return;
    }
    if cmd[..] == "make:controller" && argc >= 3 {
        var name: u8[>..] = []; arg(2, name);
        var prefix: u8[>..] = [];
        if argc >= 4 { arg(3, prefix); } else { format(prefix, "/v1/", name[..]); }
        kboot_cli::gen_controller_code(name[..], prefix[..], out);
        write_stdout(out[..]);
        return;
    }
    if cmd[..] == "make:migration" && argc >= 4 {
        var ver: u8[>..] = []; arg(2, ver);
        var name: u8[>..] = []; arg(3, name);
        kboot_cli::gen_migration_code(ver[..], name[..], out);
        write_stdout(out[..]);
        return;
    }
    if cmd[..] == "make:job" && argc >= 4 {
        var q: u8[>..] = []; arg(2, q);
        var name: u8[>..] = []; arg(3, name);
        kboot_cli::gen_job_code(q[..], name[..], out);
        write_stdout(out[..]);
        return;
    }
    if cmd[..] == "make:workflow" && argc >= 3 {
        var name: u8[>..] = []; arg(2, name);
        kboot_cli::gen_workflow_code(name[..], out);
        write_stdout(out[..]);
        return;
    }

    format(out, "Unknown or incomplete command: ", cmd[..], "\n\n");
    kboot_cli::render_help(out);
    write_stderr(out[..]);
    exit(2);
}
