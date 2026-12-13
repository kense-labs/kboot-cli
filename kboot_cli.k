// KBoot CLI — Developer tooling, DDD generators, and kpm dev server for KBoot applications.
// Provides code generators for Bounded Contexts, Aggregates, Controllers, and Migrations,
// plus CLI command dispatch (`new`, `make:aggregate`, `make:controller`, `make:migration`, `doctor`).

namespace kboot_cli;

import std;
import os;
import net;
import kboot_ddd;
import kboot_config;
import kboot_orm;

fn render_help(out: u8[>..]&) {
    out.append("""
        KBoot CLI (100% Pure-K Enterprise DDD Framework)

        Usage:
          kboot <command> [arguments]

        Commands:
          dev [options]                      Run built-in kpm multi-process dev server with hot reload
            --entry <file>                     Entry .k file (default: from k.kcl or main.k)
            --port <N>                         Base HTTP port (default: 8000)
            --host <addr>                      Bind host (default: 127.0.0.1)
            --workers <N>                      Worker process replicas under kpm (default: 1)
            --proxy <port>                     Built-in Round-Robin dev load balancer port
            --proxy-service <name>             Target service for --proxy (default: first service)
            --config <file>                    Multi-service topology file (default: kboot.dev.kcl)
            --logs                             Stream live multiplexed worker logs in foreground
            --no-watch                         Disable file watcher / hot reload
            --once                             Start cluster in background via kpm and exit
          dev:ps                             Show running kpm dev cluster workers
          dev:status [--json]                Show kpm supervisor daemon metrics & health
          dev:logs [target] [--tail N] [-f]  Show or follow (-f/--follow) live kpm worker logs
          dev:restart [target]               Rebuild & gracefully restart dev service(s) via kpm
          dev:stop                           Gracefully shut down the kpm dev cluster
          dev:install-kpm [--prefix DIR]     Build/install kpm supervisor (local sibling or release)
          new <app_name>                     Scaffold a new KBoot DDD project (with kboot.dev.kcl)
          make:aggregate <context> <Name>    Generate a DDD Aggregate Root + Domain Events
          make:model <Name> <table>          Generate an ORM @Table model in kboot_models
          make:controller <Name>             Generate a declarative HTTP Controller in kboot_routes
          make:listener <event> <Name>       Generate a DDD @EventListener in kboot_listeners
          make:migration <version> <name>    Generate a versioned SQL migration module
          make:job <queue> <Name>            Generate a durable @Job worker module
          make:workflow <Name>               Generate a durable checkpointed @WorkflowDef module
          doctor                             Check KBoot, K compiler & kpm readiness
          version                            Print KBoot CLI version
          help                               Show this help
        """);
}

fn gen_aggregate_code(context: const u8[:], name: const u8[:], out: u8[>..]&) {
    format(out,
        "// DDD Aggregate Root: ", name, " (Bounded Context: ", context, ")\n",
        "namespace ", context, ";\n\n",
        "import std;\n",
        "import kboot_ddd;\n\n",
        "@kboot_ddd::Aggregate(\"", name, "\", \"", context, "\")\n",
        "struct ", name, " {\n",
        "    meta: kboot_ddd::AggregateMeta,\n",
        "    title: u8[..127] = \"\",\n",
        "}\n\n",
        "fn create_", context, "(title: const u8[:], ctx: const kboot_ddd::CorrelationContext&, events: kboot_ddd::EventCollector&) -> ", name, ", kboot_ddd::DomainError {\n",
        "    if trim(title).len == 0 {\n",
        "        return ", name, " { meta: kboot_ddd::AggregateMeta { .. }, title: \"\" }, kboot_ddd::err_validation(\"title\", \"title is required\");\n",
        "    }\n",
        "    let meta = kboot_ddd::aggregate_create(\"", context, "\");\n",
        "    let _ = kboot_ddd::collector_record(events, \"", context, ".created\", \"", name, "\", meta, ctx, \"{}\");\n",
        "    return ", name, " { meta: meta, title: kboot_ddd::clip(title, 127) }, kboot_ddd::ok_err();\n",
        "}\n");
}

fn gen_controller_code(name: const u8[:], route_prefix: const u8[:], out: u8[>..]&) {
    format(out,
        "// Declarative HTTP Controller: ", name, " (auto-discovered via namespace kboot_routes)\n",
        "namespace ", name, ";\n\n",
        "import std;\n",
        "import kboot_http;\n",
        "import kboot_validation;\n\n",
        "struct Create", name, "Input {\n",
        "    @kboot_validation::Required\n",
        "    title: u8[..127] = \"\",\n",
        "}\n\n",
        "@kboot_http::Get(\"", route_prefix, "\")\n",
        "@kboot_http::OpenApi(\"List ", name, "\", \"", name, "\")\n",
        "fn kboot_routes::list_", name, "<Ctx>(ctx: Ctx&, req: kboot_http::Request&, resp: kboot_http::Response&) {\n",
        "    let _ = ctx; let _ = req;\n",
        "    kboot_http::resp_json(resp, 200, \"{\\\"data\\\":[]}\");\n",
        "}\n\n",
        "@kboot_http::Post(\"", route_prefix, "\")\n",
        "@kboot_http::RequireRole(\"member\")\n",
        "@kboot_http::Throttle(60, 60000)\n",
        "@kboot_http::OpenApi(\"Create ", name, "\", \"", name, "\")\n",
        "fn kboot_routes::create_", name, "<Ctx>(ctx: Ctx&, req: kboot_http::Request&, resp: kboot_http::Response&) {\n",
        "    let _ = ctx;\n",
        "    var input = Create", name, "Input { .. };\n",
        "    if !kboot_http::bind_and_validate(req, resp, input) { return; }\n",
        "    kboot_http::resp_json_struct(resp, 201, input);\n",
        "}\n");
}

fn gen_model_code(name: const u8[:], table: const u8[:], out: u8[>..]&) {
    format(out,
        "// Declarative ORM Model: ", name, " (auto-migrated via namespace kboot_models)\n",
        "import kboot.prelude;\n\n",
        "@Table(\"", table, "\")\n",
        "struct kboot_models::", name, " {\n",
        "    @PrimaryKey @Column(\"id\", \"TEXT\", false)\n",
        "    id: u8[..63] = \"\",\n\n",
        "    @Column(\"name\", \"TEXT\", false)\n",
        "    name: u8[..127] = \"\",\n\n",
        "    @Column(\"created_at_ms\", \"INTEGER\", false)\n",
        "    created_at_ms: i64 = 0,\n",
        "}\n");
}

fn gen_listener_code(event_name: const u8[:], name: const u8[:], out: u8[>..]&) {
    format(out,
        "// Declarative DDD Event Listener: ", name, " (auto-discovered via namespace kboot_listeners)\n",
        "import kboot.prelude;\n",
        "import kboot_ddd;\n\n",
        "@EventListener(\"", event_name, "\")\n",
        "fn kboot_listeners::", name, "<Ctx>(ctx: Ctx&, rec: const kboot_ddd::DomainEventRecord&, payload_json: const u8[:]) {\n",
        "    let _ = ctx; let _ = rec; let _ = payload_json;\n",
        "}\n");
}

fn gen_migration_code(version: const u8[:], name: const u8[:], out: u8[>..]&) {
    format(out,
        "// KBoot Migration ", version, ": ", name, "\n",
        "import kboot_orm;\n",
        "import kboot_ddd;\n\n",
        "fn migrate_", version, "(db: const kboot_orm::Db&) -> bool, kboot_ddd::DomainError {\n",
        "    return kboot_orm::run_migration(db, \"", version, "\", \"", name, "\", \"\"\"\n",
        "        -- Write SQL DDL here\n",
        "        \"\"\");\n",
        "}\n");
}

fn gen_job_code(queue: const u8[:], name: const u8[:], out: u8[>..]&) {
    format(out,
        "// KBoot Durable Job: ", name, " (auto-discovered via namespace kboot_jobs)\n",
        "import std;\n",
        "import kboot_ddd;\n",
        "import kboot_orm;\n",
        "import kboot_queue;\n\n",
        "@kboot_queue::Job(\"", queue, "\", 3)\n",
        "fn kboot_jobs::", name, "<Ctx>(db: const kboot_orm::Db&, ctx: Ctx&, job: kboot_queue::ClaimedJob, payload: const u8[:]) -> kboot_ddd::DomainError {\n",
        "    let _ = db; let _ = ctx; let _ = job;\n",
        "    if payload.len == 0 {\n",
        "        return kboot_ddd::err_validation(\"payload\", \"empty payload\");\n",
        "    }\n",
        "    return kboot_ddd::ok_err();\n",
        "}\n");
}

fn gen_workflow_code(name: const u8[:], out: u8[>..]&) {
    format(out,
        "// KBoot Durable Workflow: ", name, " (auto-discovered via namespace kboot_workflows)\n",
        "import std;\n",
        "import kboot_ddd;\n",
        "import kboot_orm;\n",
        "import kboot_workflow;\n\n",
        "@kboot_workflow::WorkflowDef(\"", name, "\", 1)\n",
        "fn kboot_workflows::", name, "<Ctx>(db: const kboot_orm::Db&, ctx: Ctx&, workflow_id: const u8[:]) -> bool {\n",
        "    let _ = ctx;\n",
        "    var step1_out: u8[>..] = [];\n",
        "    let ok1 = kboot_workflow::wf_step(db, workflow_id, \"step_1\", step1_out) { res =>\n",
        "        res.append(\"{\\\"done\\\":true}\");\n",
        "        true\n",
        "    };\n",
        "    if !ok1 { return false; }\n",
        "    var sig_payload: u8[>..] = [];\n",
        "    if !kboot_workflow::wf_wait_signal(db, workflow_id, \"approval\", sig_payload) {\n",
        "        return false;\n",
        "    }\n",
        "    let _ = kboot_workflow::wf_complete(db, workflow_id, sig_payload[..]);\n",
        "    return true;\n",
        "}\n");
}

fn run_doctor(out: u8[>..]&) -> bool {
    var db, err = kboot_orm::db_open_sqlite(":memory:");
    if kboot_ddd::is_err(err) {
        format(out, "[FAIL] sqlite3 driver: ", err.message[..], "\n");
        return false;
    }
    defer kboot_orm::db_close(db);
    let e2 = kboot_orm::init_framework_tables(db);
    if kboot_ddd::is_err(e2) {
        format(out, "[FAIL] framework tables: ", e2.message[..], "\n");
        return false;
    }
    out.append("[  ok] kboot_ddd kernel\n");
    out.append("[  ok] kboot_orm native SQLite3 WAL + outbox tables\n");
    var kbin: u8[>..] = [];
    if find_k_bin(kbin) {
        format(out, "[  ok] k compiler (", kbin[..], ")\n");
    } else {
        out.append("[WARN] k compiler not found in K_BIN or PATH\n");
    }
    var kpmbin: u8[>..] = [];
    if find_kpm_bin(kpmbin) {
        format(out, "[  ok] kpm dev supervisor (", kpmbin[..], ")\n");
    } else {
        out.append("[WARN] kpm supervisor not found in KPM_BIN or PATH (install kense-labs/kpm)\n");
    }
    out.append("[  ok] kboot_cli ready\n");
    return true;
}

fn scaffold_project(dir: const u8[:], app_name: const u8[:], out: u8[>..]&) -> bool {
    let _ = make_dir(dir);
    let _ = make_dir(str(dir, "/domain"));
    let _ = make_dir(str(dir, "/application"));
    let _ = make_dir(str(dir, "/infrastructure"));
    let _ = make_dir(str(dir, "/interfaces"));
    let _ = make_dir(str(dir, "/tests"));

    var kcl_text: u8[>..] = [];
    format(kcl_text,
        "package {\n    name = \"", app_name, "\"\n    version = \"0.1.0\"\n    license = \"MIT\"\n    edition = \"2026\"\n}\n",
        "toolchain { version = \">=0.4.0\" }\n",
        "dependencies {}\n",
        "build { entry = \"main.k\" output = \"build\" }\n",
        "test { directory = \"tests\" }\n");
    if !write_file(str(dir, "/k.kcl"), kcl_text[..]) { return false; }

    var agg_code: u8[>..] = [];
    gen_aggregate_code("core", "Workspace", agg_code);
    if !write_file(str(dir, "/domain/workspace.k"), agg_code[..]) { return false; }

    var ctrl_code: u8[>..] = [];
    gen_controller_code("workspaces_controller", "/v1/workspaces", ctrl_code);
    if !write_file(str(dir, "/interfaces/workspaces_controller.k"), ctrl_code[..]) { return false; }

    var main_code: u8[>..] = [];
    format(main_code,
        "// ", app_name, " — KBoot v0.4.0 Declarative Decorator Application Entry Point\n",
        "import std;\n",
        "import kboot;\n",
        "import kboot_config;\n",
        "import kboot_http;\n",
        "import kboot_orm;\n",
        "import interfaces.workspaces_controller;\n\n",
        "struct AppCtx { db: kboot_orm::Db }\n\n",
        "fn main() {\n",
        "    var app = kboot::configure(\"", app_name, "\", \"0.1.0\");\n",
        "    var db, _ = kboot_orm::db_open_sqlite(app.db_path[..]);\n",
        "    defer kboot_orm::db_close(db);\n",
        "    let _ = kboot::bootstrap_app(db);\n",
        "    var ctx = AppCtx { db: db };\n",
        "    var rl = kboot_http::RateLimiter { .. };\n",
        "    var metrics = kboot_config::Metrics { .. };\n",
        "    let rc = kboot::serve_app(app, db, ctx, rl, metrics, 10000) { c, req, resp, role =>\n",
        "        let _ = c; let _ = req; let _ = resp; let _ = role;\n",
        "        true\n",
        "    };\n",
        "    exit(rc);\n",
        "}\n");
    if !write_file(str(dir, "/main.k"), main_code[..]) { return false; }

    var dev_kcl: u8[>..] = [];
    format(dev_kcl,
        "// KBoot built-in kpm dev server topology (`kboot dev`)\n",
        "service \"", app_name, "\" {\n",
        "    entry = \"main.k\"\n",
        "    port = 8000\n",
        "    numprocs = 1\n",
        "    env = \"DATABASE_PATH=.kboot/dev.db\"\n",
        "}\n");
    if !write_file(str(dir, "/kboot.dev.kcl"), dev_kcl[..]) { return false; }

    format(out, "Scaffolded KBoot DDD project `", app_name, "` in ", dir, "\n");
    return true;
}

// ---------------------------------------------------------------------------
// Built-In kpm-Powered Development Server (`kboot dev`, `dev:ps`, `dev:logs`,
// `dev:restart`, `dev:stop`)
// ---------------------------------------------------------------------------

struct DevServiceSpec {
    name: u8[..63] = "app",
    entry: u8[..255] = "",
    cmd: u8[..255] = "",
    cwd: u8[..255] = "",
    depends: u8[..63] = "",
    host: u8[..63] = "127.0.0.1",
    port: i32 = 8000,
    numprocs: i32 = 1,
    pre_start: u8[..255] = "",
    health_cmd: u8[..255] = "",
    health_every: i32 = 0,
    env_lines: u8[..511] = "",
}

struct DevOptions {
    project_dir: u8[..255] = ".",
    config_path: u8[..255] = "",
    entry_override: u8[..255] = "",
    host_override: u8[..63] = "",
    port_override: i32 = 0,
    workers_override: i32 = 0,
    proxy_port: i32 = 0,
    proxy_service: u8[..63] = "",
    watch: bool = true,
    once: bool = false,
    stream_logs: bool = false,
}

fn parse_i32_dec(s: const u8[:], fallback: i32) -> i32 {
    let t = trim(s);
    if t.len == 0 { return fallback; }
    var v: i64 = 0;
    var neg = false;
    var idx: i64 = 0;
    if t[0] == '-' { neg = true; idx = 1; }
    if idx >= t.len { return fallback; }
    while idx < t.len {
        let ch = t[idx];
        if ch < '0' || ch > '9' { return fallback; }
        v = v * 10 + (ch - '0');
        idx += 1;
    }
    return (if neg { -v } else { v }) as! i32;
}

fn unquote_kcl(s: const u8[:]) -> const u8[:] {
    let t = trim(s);
    if t.len >= 2 && ((t[0] == '"' && t[t.len - 1] == '"') || (t[0] == '\'' && t[t.len - 1] == '\'')) {
        return t[1..t.len - 1];
    }
    return t;
}

fn find_in_path(bin_name: const u8[:], out: u8[>..]&) -> bool {
    var path_env: u8[>..] = [];
    if !env("PATH", path_env) { return false; }
    var pos: i64 = 0;
    while pos < path_env.len {
        let col = find(path_env[pos..], ":");
        let end = if col < 0 { path_env.len } else { pos + col };
        let dir = path_env[pos..end];
        pos = if col < 0 { path_env.len } else { end + 1 };
        if dir.len == 0 { continue; }
        var cand: u8[>..] = [];
        format(cand, dir, "/", bin_name);
        if file_exists(cand[..]) {
            out.clear();
            out.append(cand[..]);
            return true;
        }
    }
    return false;
}

fn find_k_bin(out: u8[>..]&) -> bool {
    out.clear();
    if env("K_BIN", out) && out.len > 0 && file_exists(out[..]) { return true; }
    out.clear();
    if env("K", out) && out.len > 0 && file_exists(out[..]) { return true; }
    out.clear();

    var rdir: u8[>..] = [];
    if resource_dir(rdir) {
        let c1 = str(rdir[..], "../../kcl/build/k");
        if file_exists(c1) { out.append(c1); return true; }
    }
    if find_in_path("k", out) { return true; }
    if file_exists("../kcl/build/k") { out.append("../kcl/build/k"); return true; }
    if file_exists("../../kcl/build/k") { out.append("../../kcl/build/k"); return true; }
    var home: u8[>..] = [];
    if env("HOME", home) && home.len > 0 {
        let lh = str(home[..], "/.local/bin/k");
        if file_exists(lh) { out.append(lh); return true; }
    }
    return false;
}

fn find_kpm_bin(out: u8[>..]&) -> bool {
    out.clear();
    if env("KPM_BIN", out) && out.len > 0 && file_exists(out[..]) { return true; }
    out.clear();
    var rdir: u8[>..] = [];
    if resource_dir(rdir) {
        let c0 = str(rdir[..], "kpm-prefix/bin/kpm");
        if file_exists(c0) { out.append(c0); return true; }
        let c1 = str(rdir[..], "kpm");
        if file_exists(c1) { out.append(c1); return true; }
    }
    if find_in_path("kpm", out) { return true; }
    if file_exists("build/kpm-prefix/bin/kpm") { out.append("build/kpm-prefix/bin/kpm"); return true; }
    if file_exists("../build/kpm-prefix/bin/kpm") { out.append("../build/kpm-prefix/bin/kpm"); return true; }
    if file_exists("../../build/kpm-prefix/bin/kpm") { out.append("../../build/kpm-prefix/bin/kpm"); return true; }
    var home: u8[>..] = [];
    if env("HOME", home) && home.len > 0 {
        let lh = str(home[..], "/.local/bin/kpm");
        if file_exists(lh) { out.append(lh); return true; }
    }
    return false;
}

fn argv_push(argv: u8[>..]&, s: const u8[:]) {
    argv.append(s);
    argv.push(0);
}

fn argv_finish(argv: u8[>..]&) {
    argv.push(0);
}

fn run_cmd_inherit(argv: const u8[:], cwd_path: const u8[:]) -> i32 {
    let pid = proc_spawn_ex(argv, cwd_path, "", true, "", false, false);
    if pid < 0 { return -1; }
    let code = proc_wait(pid);
    proc_close(pid);
    return code;
}

fn run_cmd_capture(argv: const u8[:], cwd_path: const u8[:], out_buf: u8[>..]&) -> i32 {
    let pid = proc_spawn_ex(argv, cwd_path, "", true, "", true, true);
    if pid < 0 { return -1; }
    loop {
        let mask = proc_poll(pid, 25);
        if (mask & 1) != 0 { let _ = proc_read_out(pid, out_buf, 65536); }
        if (mask & 2) != 0 { let _ = proc_read_err(pid, out_buf, 65536); }
        if (mask & 4) != 0 || mask < 0 { break; }
    }
    while proc_read_out(pid, out_buf, 65536) > 0 {}
    while proc_read_err(pid, out_buf, 65536) > 0 {}
    let code = proc_wait(pid);
    proc_close(pid);
    return code;
}

// Parse declarative `kboot.dev.kcl` multi-service topology blocks:
//   service "ledger" {
//       entry = "ledger_svc.k"
//       port = 19100
//       numprocs = 3
//       depends = "db"
//       env = "DATABASE_PATH=.kboot/dev.db"
//   }
fn parse_dev_config(text: const u8[:], specs: DevServiceSpec[>..<]&) -> bool {
    specs.clear();
    var in_svc = false;
    var cur = DevServiceSpec { .. };
    var env_buf: u8[>..] = [];

    var pos: i64 = 0;
    while pos < text.len {
        let nl = find(text[pos..], "\n");
        let end = if nl < 0 { text.len } else { pos + nl };
        let line = trim(text[pos..end]);
        pos = if nl < 0 { text.len } else { end + 1 };

        if line.len == 0 || starts_with(line, "#") || starts_with(line, "//") { continue; }

        if !in_svc {
            if starts_with(line, "service ") {
                let q1 = find(line, "\"");
                if q1 < 0 { return false; }
                let rest = line[q1 + 1..];
                let q2 = find(rest, "\"");
                if q2 <= 0 { return false; }
                let sname = rest[..q2];
                cur = DevServiceSpec { name: kboot_ddd::clip(sname, 63), .. };
                env_buf.clear();
                in_svc = true;
            }
            continue;
        }

        if line[..] == "}" {
            cur.env_lines = kboot_ddd::clip(env_buf[..], 511);
            specs.push(cur);
            in_svc = false;
            continue;
        }

        let eq = find(line, "=");
        if eq <= 0 { continue; }
        let k = trim(line[..eq]);
        let v = unquote_kcl(line[eq + 1..]);

        if k == "entry" { cur.entry = kboot_ddd::clip(v, 255); }
        else if k == "cmd" { cur.cmd = kboot_ddd::clip(v, 255); }
        else if k == "cwd" { cur.cwd = kboot_ddd::clip(v, 255); }
        else if k == "depends" { cur.depends = kboot_ddd::clip(v, 63); }
        else if k == "host" { cur.host = kboot_ddd::clip(v, 63); }
        else if k == "port" { cur.port = parse_i32_dec(v, 8000); }
        else if k == "numprocs" || k == "workers" {
            let n = parse_i32_dec(v, 1);
            cur.numprocs = if n > 0 { n } else { 1 };
        }
        else if k == "pre_start" { cur.pre_start = kboot_ddd::clip(v, 255); }
        else if k == "health_cmd" { cur.health_cmd = kboot_ddd::clip(v, 255); }
        else if k == "health_every" { cur.health_every = parse_i32_dec(v, 0); }
        else if k == "env" {
            if env_buf.len > 0 { env_buf.push('\n'); }
            env_buf.append(v);
        }
    }
    return !in_svc && specs.len > 0;
}

// Extract default package name & entry from `k.kcl` for zero-config `kboot dev`.
fn detect_project_defaults(project_dir: const u8[:], name_out: u8[>..]&, entry_out: u8[>..]&) {
    name_out.clear();
    entry_out.clear();
    var text: u8[>..] = [];
    if read_file(str(project_dir, "/k.kcl"), text) {
        var pos: i64 = 0;
        while pos < text.len {
            let nl = find(text[pos..], "\n");
            let end = if nl < 0 { text.len } else { pos + nl };
            let line = trim(text[pos..end]);
            pos = if nl < 0 { text.len } else { end + 1 };
            let eq = find(line, "=");
            if eq <= 0 { continue; }
            let k = trim(line[..eq]);
            let v = unquote_kcl(line[eq + 1..]);
            if k == "name" && name_out.len == 0 && v.len > 0 { name_out.append(v); }
            if k == "entry" && entry_out.len == 0 && v.len > 0 { entry_out.append(v); }
        }
    }
    if name_out.len == 0 { name_out.append("app"); }
    if entry_out.len == 0 { entry_out.append("main.k"); }
}

fn fnv1a_mix(h: u64&, data: const u8[:]) {
    for i in data.len {
        h ^= data[i];
        h *= 1099511628211;
    }
}

fn fnv1a_mix_i64(h: u64&, v: i64) {
    var x = v as u64;
    for _ in 8 {
        h ^= (x & 255);
        h *= 1099511628211;
        x >>= 8;
    }
}

fn is_watched_file(name: const u8[:]) -> bool {
    return ends_with(name, ".k") || ends_with(name, ".kcl") || ends_with(name, ".sql")
        || name == ".env" || ends_with(name, ".env");
}

fn is_ignored_dir(name: const u8[:]) -> bool {
    return name == ".git" || name == ".kboot" || name == "build" || name == "node_modules"
        || name == ".k-state" || name == "target" || name == "dist";
}

// Compute a fast deterministic (hash, file_count) fingerprint of watched project sources (iterative BFS).
fn compute_watch_fingerprint(root_dir: const u8[:]) -> u64, i64 {
    var h: u64 = 0xcbf29ce484222325;
    var count: i64 = 0;
    var queue: u8[>..] = [];
    queue.append(root_dir);
    queue.push('\n');
    var qpos: i64 = 0;
    var entries: u8[>..] = [];
    var full: u8[>..] = [];
    var visited_dirs: i64 = 0;

    while qpos < queue.len && visited_dirs < 512 {
        let qnl = find(queue[qpos..], "\n");
        let qend = if qnl < 0 { queue.len } else { qpos + qnl };
        let dir = queue[qpos..qend];
        qpos = if qnl < 0 { queue.len } else { qend + 1 };
        if dir.len == 0 { continue; }
        visited_dirs += 1;

        entries.clear();
        if !list_dir(dir, entries) { continue; }
        var pos: i64 = 0;
        while pos < entries.len {
            let nl = find(entries[pos..], "\n");
            let end = if nl < 0 { entries.len } else { pos + nl };
            let name = entries[pos..end];
            pos = if nl < 0 { entries.len } else { end + 1 };
            if name.len == 0 { continue; }
            full.clear();
            format(full, dir, "/", name);
            if is_dir(full[..]) {
                if !is_ignored_dir(name) {
                    queue.append(full[..]);
                    queue.push('\n');
                }
            } else if is_watched_file(name) {
                fnv1a_mix(h, full[..]);
                fnv1a_mix_i64(h, stat_size(full[..], true));
                fnv1a_mix_i64(h, stat_mtime(full[..], true));
                count += 1;
            }
        }
    }
    return h, count;
}

fn build_dev_service(k_bin: const u8[:], svc_dir: const u8[:], entry: const u8[:],
                     out_bin: const u8[:], atomic_swap: bool) -> bool {
    var target: u8[>..] = [];
    format(target, out_bin, if atomic_swap { ".next" } else { "" });

    var argv: u8[>..] = [];
    argv_push(argv, k_bin);
    argv_push(argv, "build");
    argv_push(argv, entry);
    argv_push(argv, "-o");
    argv_push(argv, target[..]);
    argv_finish(argv);

    let rc = run_cmd_inherit(argv[..], svc_dir);
    if rc != 0 {
        if atomic_swap && file_exists(target[..]) { let _ = delete_file(target[..]); }
        return false;
    }
    if atomic_swap {
        if !rename_file(target[..], out_bin) { return false; }
    }
    return true;
}

fn kpm_simple_cmd(kpm_bin: const u8[:], kpm_root: const u8[:], subcmd: const u8[:],
                  target: const u8[:], quiet: bool) -> i32 {
    var argv: u8[>..] = [];
    argv_push(argv, kpm_bin);
    argv_push(argv, "--root");
    argv_push(argv, kpm_root);
    argv_push(argv, subcmd);
    if target.len > 0 { argv_push(argv, target); }
    argv_finish(argv);
    if quiet {
        var discard: u8[>..] = [];
        return run_cmd_capture(argv[..], "", discard);
    }
    return run_cmd_inherit(argv[..], "");
}

fn load_dev_specs(opts: const DevOptions&, abs_proj: const u8[:], specs: DevServiceSpec[>..<]&) -> bool {
    specs.clear();
    var cfg_path: u8[>..] = [];
    if opts.config_path.len > 0 {
        cfg_path.append(opts.config_path[..]);
    } else {
        format(cfg_path, abs_proj, "/kboot.dev.kcl");
    }

    if file_exists(cfg_path[..]) {
        var text: u8[>..] = [];
        if !read_file(cfg_path[..], text) || !parse_dev_config(text[..], specs) {
            write_stderr("[kboot dev] ERROR: failed to parse dev topology config\n");
            return false;
        }
        // Apply CLI overrides to single-service configs when explicitly supplied
        if specs.len == 1 {
            if opts.entry_override.len > 0 { specs[0].entry = opts.entry_override; }
            if opts.host_override.len > 0 { specs[0].host = opts.host_override; }
            if opts.port_override > 0 { specs[0].port = opts.port_override; }
            if opts.workers_override > 0 { specs[0].numprocs = opts.workers_override; }
        }
        return true;
    }

    if opts.config_path.len > 0 {
        var msg: u8[>..] = [];
        format(msg, "[kboot dev] ERROR: config file not found: ", opts.config_path[..], "\n");
        write_stderr(msg[..]);
        return false;
    }

    // Zero-config single-service fallback from k.kcl / main.k
    var dname: u8[>..] = [];
    var dentry: u8[>..] = [];
    detect_project_defaults(abs_proj, dname, dentry);
    let svc = DevServiceSpec {
        name: kboot_ddd::clip(dname[..], 63),
        entry: if opts.entry_override.len > 0 { opts.entry_override } else { kboot_ddd::clip(dentry[..], 255) },
        host: if opts.host_override.len > 0 { opts.host_override } else { "127.0.0.1" },
        port: if opts.port_override > 0 { opts.port_override } else { 8000 },
        numprocs: if opts.workers_override > 0 { opts.workers_override } else { 1 },
        ..
    };
    specs.push(svc);
    return true;
}

fn resolve_abs_project_dir(rel_dir: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if realpath(rel_dir, out) { return true; }
    return cwd(out);
}

fn register_service_in_kpm(kpm_bin: const u8[:], kpm_root: const u8[:], abs_proj: const u8[:],
                           bin_dir: const u8[:], svc: const DevServiceSpec&) -> bool {
    var svc_cwd: u8[>..] = [];
    if svc.cwd.len > 0 {
        if svc.cwd[0] == '/' { svc_cwd.append(svc.cwd[..]); }
        else { format(svc_cwd, abs_proj, "/", svc.cwd[..]); }
    } else {
        svc_cwd.append(abs_proj);
    }

    var argv: u8[>..] = [];
    argv_push(argv, kpm_bin);
    argv_push(argv, "--root");
    argv_push(argv, kpm_root);
    argv_push(argv, "add");
    argv_push(argv, "--name");
    argv_push(argv, svc.name[..]);
    argv_push(argv, "--cwd");
    argv_push(argv, svc_cwd[..]);
    argv_push(argv, "--no-autostart");
    argv_push(argv, "--startsecs");
    argv_push(argv, "0");
    argv_push(argv, "--stopsecs");
    argv_push(argv, "5");
    argv_push(argv, "--autorestart");
    argv_push(argv, "unexpected");

    var np_str: u8[>..] = [];
    format(np_str, if svc.numprocs > 0 { svc.numprocs } else { 1 });
    argv_push(argv, "--numprocs");
    argv_push(argv, np_str[..]);

    var pname: u8[>..] = [];
    format(pname, svc.name[..], "-{num}");
    argv_push(argv, "--process-name");
    argv_push(argv, pname[..]);

    if svc.depends.len > 0 {
        argv_push(argv, "--depends");
        argv_push(argv, svc.depends[..]);
    }
    if svc.pre_start.len > 0 {
        argv_push(argv, "--pre-start");
        argv_push(argv, svc.pre_start[..]);
    }
    if svc.health_cmd.len > 0 {
        argv_push(argv, "--health-cmd");
        argv_push(argv, svc.health_cmd[..]);
        if svc.health_every > 0 {
            var he: u8[>..] = [];
            format(he, svc.health_every);
            argv_push(argv, "--health-every");
            argv_push(argv, he[..]);
        }
    }

    var env_host: u8[>..] = [];
    format(env_host, "HOST=", if svc.host.len > 0 { svc.host[..] } else { "127.0.0.1" });
    argv_push(argv, "--env"); argv_push(argv, env_host[..]);

    let p = if svc.port > 0 { svc.port } else { 8000 };
    var env_port: u8[>..] = [];
    format(env_port, "PORT=", p);
    argv_push(argv, "--env"); argv_push(argv, env_port[..]);

    var env_bport: u8[>..] = [];
    format(env_bport, "BASE_PORT=", p);
    argv_push(argv, "--env"); argv_push(argv, env_bport[..]);

    // Append custom env lines from kboot.dev.kcl
    var epos: i64 = 0;
    while epos < svc.env_lines.len {
        let nl = find(svc.env_lines[epos..], "\n");
        let eend = if nl < 0 { svc.env_lines.len } else { epos + nl };
        let pair = trim(svc.env_lines[epos..eend]);
        epos = if nl < 0 { svc.env_lines.len } else { eend + 1 };
        if pair.len > 0 {
            argv_push(argv, "--env");
            argv_push(argv, pair);
        }
    }

    argv_push(argv, "--");
    if svc.entry.len > 0 {
        var bin_path: u8[>..] = [];
        format(bin_path, bin_dir, "/", svc.name[..]);
        argv_push(argv, bin_path[..]);
    } else if svc.cmd.len > 0 {
        argv_push(argv, "/bin/sh");
        argv_push(argv, "-c");
        argv_push(argv, svc.cmd[..]);
    } else {
        return false;
    }
    argv_finish(argv);

    var out: u8[>..] = [];
    let rc = run_cmd_capture(argv[..], abs_proj, out);
    if rc != 0 {
        write_stderr(out[..]);
        return false;
    }
    return true;
}

fn service_abs_dir(abs_proj: const u8[:], svc: const DevServiceSpec&, out: u8[>..]&) {
    out.clear();
    if svc.cwd.len > 0 {
        if svc.cwd[0] == '/' { out.append(svc.cwd[..]); }
        else { format(out, abs_proj, "/", svc.cwd[..]); }
    } else {
        out.append(abs_proj);
    }
}

fn service_entry_abs(abs_proj: const u8[:], svc: const DevServiceSpec&, out: u8[>..]&) {
    out.clear();
    if svc.entry.len == 0 { return; }
    var sdir: u8[>..] = [];
    service_abs_dir(abs_proj, svc, sdir);
    if svc.entry[0] == '/' { out.append(svc.entry[..]); }
    else { format(out, sdir[..], "/", svc.entry[..]); }
}

fn is_any_service_entry(full_path: const u8[:], abs_proj: const u8[:], specs: const DevServiceSpec[>..<]&) -> bool {
    var cand: u8[>..] = [];
    for i in specs.len {
        if specs[i].entry.len == 0 { continue; }
        service_entry_abs(abs_proj, specs[i], cand);
        if cand[..] == full_path { return true; }
    }
    return false;
}

// Compute (shared_hash, shared_count) excluding individual service entry files, plus
// per-service entry fingerprints so editing one service's entry file only reloads THAT service.
fn compute_scoped_fingerprints(abs_proj: const u8[:], specs: const DevServiceSpec[>..<]&,
                               entry_fps_out: u64[>..]&) -> u64, i64 {
    entry_fps_out.clear();
    for i in specs.len {
        var eh: u64 = 0xcbf29ce484222325;
        if specs[i].entry.len > 0 {
            var ep: u8[>..] = [];
            service_entry_abs(abs_proj, specs[i], ep);
            fnv1a_mix(eh, ep[..]);
            fnv1a_mix_i64(eh, stat_size(ep[..], true));
            fnv1a_mix_i64(eh, stat_mtime(ep[..], true));
        }
        entry_fps_out.push(eh);
    }

    var h: u64 = 0xcbf29ce484222325;
    var count: i64 = 0;
    var queue: u8[>..] = [];
    queue.append(abs_proj);
    queue.push('\n');
    var qpos: i64 = 0;
    var entries: u8[>..] = [];
    var full: u8[>..] = [];
    var visited_dirs: i64 = 0;

    while qpos < queue.len && visited_dirs < 512 {
        let qnl = find(queue[qpos..], "\n");
        let qend = if qnl < 0 { queue.len } else { qpos + qnl };
        let dir = queue[qpos..qend];
        qpos = if qnl < 0 { queue.len } else { qend + 1 };
        if dir.len == 0 { continue; }
        visited_dirs += 1;

        entries.clear();
        if !list_dir(dir, entries) { continue; }
        var pos: i64 = 0;
        while pos < entries.len {
            let nl = find(entries[pos..], "\n");
            let end = if nl < 0 { entries.len } else { pos + nl };
            let name = entries[pos..end];
            pos = if nl < 0 { entries.len } else { end + 1 };
            if name.len == 0 { continue; }
            full.clear();
            format(full, dir, "/", name);
            if is_dir(full[..]) {
                if !is_ignored_dir(name) {
                    queue.append(full[..]);
                    queue.push('\n');
                }
            } else if is_watched_file(name) {
                count += 1;
                if !is_any_service_entry(full[..], abs_proj, specs) {
                    fnv1a_mix(h, full[..]);
                    fnv1a_mix_i64(h, stat_size(full[..], true));
                    fnv1a_mix_i64(h, stat_mtime(full[..], true));
                }
            }
        }
    }
    return h, count;
}

// Compile selected K services in parallel using concurrent `proc_spawn_ex` children.
// `want_mask[i]` indicates whether `specs[i]` should be compiled; `ok_out[i]` records per-service result.
fn build_services_parallel(k_bin: const u8[:], abs_proj: const u8[:], bin_dir: const u8[:],
                           specs: const DevServiceSpec[>..<]&, want_mask: const bool[>..]&,
                           atomic_swap: bool, ok_out: bool[>..]&) -> bool {
    ok_out.clear();
    var pids: i64[>..] = [];
    for i in specs.len {
        ok_out.push(true);
        pids.push(-1);
    }

    // Spawn all requested compilations concurrently
    for i in specs.len {
        if !want_mask[i] || specs[i].entry.len == 0 { continue; }
        var sdir: u8[>..] = [];
        service_abs_dir(abs_proj, specs[i], sdir);
        var target: u8[>..] = [];
        format(target, bin_dir, "/", specs[i].name[..], if atomic_swap { ".next" } else { "" });

        var argv: u8[>..] = [];
        argv_push(argv, k_bin);
        argv_push(argv, "build");
        argv_push(argv, specs[i].entry[..]);
        argv_push(argv, "-o");
        argv_push(argv, target[..]);
        argv_finish(argv);

        let pid = proc_spawn_ex(argv[..], sdir[..], "", true, "", false, false);
        pids[i] = pid;
        if pid < 0 { ok_out[i] = false; }
    }

    // Wait for all compilations and perform atomic binary swaps
    var all_ok = true;
    for i in specs.len {
        if pids[i] < 0 {
            if want_mask[i] && specs[i].entry.len > 0 { all_ok = false; }
            continue;
        }
        let rc = proc_wait(pids[i]);
        proc_close(pids[i]);
        var bin_path: u8[>..] = [];
        format(bin_path, bin_dir, "/", specs[i].name[..]);
        var next_path: u8[>..] = [];
        format(next_path, bin_path[..], ".next");
        if rc != 0 {
            if atomic_swap && file_exists(next_path[..]) { let _ = delete_file(next_path[..]); }
            ok_out[i] = false;
            all_ok = false;
        } else if atomic_swap {
            if !rename_file(next_path[..], bin_path[..]) {
                ok_out[i] = false;
                all_ok = false;
            }
        }
    }
    return all_ok;
}

fn tcp_port_ready(host: const u8[:], port: i32) -> bool {
    let h = if host.len == 0 || host == "0.0.0.0" { "127.0.0.1" } else { host };
    let sock = net::connect_tcp(h, port, 120);
    if sock <= 0 { return false; }
    net::close(sock);
    return true;
}

fn wait_cluster_ready(specs: const DevServiceSpec[>..<]&, timeout_ms: i64, ready_out: bool[>..]&) {
    ready_out.clear();
    for _ in specs.len { ready_out.push(false); }
    let deadline = kboot_ddd::now_ms() + timeout_ms;
    while kboot_ddd::now_ms() < deadline {
        var pending = 0;
        for i in specs.len {
            if ready_out[i] { continue; }
            let s = specs[i];
            if s.port <= 0 { ready_out[i] = true; continue; }
            let np = if s.numprocs > 0 { s.numprocs } else { 1 };
            var all_ports = true;
            for k in np {
                if !tcp_port_ready(s.host[..], s.port + k) {
                    all_ports = false;
                    break;
                }
            }
            if all_ports { ready_out[i] = true; } else { pending += 1; }
        }
        if pending == 0 { return; }
        sleep_ms(40);
    }
}

fn print_ready_banner(specs: const DevServiceSpec[>..<]&, ready_flags: const bool[>..]&, elapsed_ms: i64) {
    var out: u8[>..] = [];
    format(out, "[kboot dev] Ready in ", elapsed_ms, " ms (kpm supervisor):\n");
    for i in specs.len {
        let s = specs[i];
        let np = if s.numprocs > 0 { s.numprocs } else { 1 };
        let h = if s.host.len > 0 { s.host[..] } else { "127.0.0.1" };
        format(out, "  -> ", s.name[..], " (", np, if np == 1 { " worker" } else { " workers" }, ")  http://", h, ":", s.port);
        if np > 1 { format(out, "..", s.port + np - 1); }
        format(out, if ready_flags[i] { "  [READY]\n" } else { "  [STARTING]\n" });
    }
    write_stdout(out[..]);
}

// Install or build `kpm` into `prefix` (defaults to `$HOME/.local`).
// Prefers a sibling `../kpm/install.sh` source checkout when available, otherwise uses the official installer.
fn install_kpm_tool(prefix_in: const u8[:]) -> i32 {
    var prefix: u8[>..] = [];
    if prefix_in.len > 0 {
        prefix.append(prefix_in);
    } else {
        var home: u8[>..] = [];
        if !env("HOME", home) || home.len == 0 {
            write_stderr("[kboot] ERROR: HOME is unset; pass --prefix <DIR>.\n");
            return 1;
        }
        format(prefix, home[..], "/.local");
    }

    var local_inst: u8[>..] = [];
    var rdir: u8[>..] = [];
    if resource_dir(rdir) {
        let cand = str(rdir[..], "../../kpm/install.sh");
        if file_exists(cand) { local_inst.append(cand); }
    }
    if local_inst.len == 0 && file_exists("../kpm/install.sh") { local_inst.append("../kpm/install.sh"); }

    var k_bin: u8[>..] = [];
    let has_k = find_k_bin(k_bin);

    if local_inst.len > 0 {
        var msg: u8[>..] = [];
        format(msg, "[kboot] Installing kpm from local checkout ", local_inst[..], " -> ", prefix[..], "\n");
        write_stdout(msg[..]);
        if has_k { let _ = setenv("KPM_K", k_bin[..]); }
        var argv: u8[>..] = [];
        argv_push(argv, "/bin/sh");
        argv_push(argv, local_inst[..]);
        argv_push(argv, "--prefix");
        argv_push(argv, prefix[..]);
        argv_finish(argv);
        return run_cmd_inherit(argv[..], "");
    }

    var cmd: u8[>..] = [];
    format(cmd, "tmp=$(mktemp -d) && trap 'rm -rf \"$tmp\"' EXIT && ",
           "curl -fsSL --proto '=https' https://raw.githubusercontent.com/kense-labs/kpm/main/install.sh -o \"$tmp/install.sh\" && ",
           "sh \"$tmp/install.sh\" --prefix ", prefix[..]);
    var argv: u8[>..] = [];
    argv_push(argv, "/bin/sh");
    argv_push(argv, "-c");
    argv_push(argv, cmd[..]);
    argv_finish(argv);
    return run_cmd_inherit(argv[..], "");
}

struct LogCursor {
    name: u8[..63] = "",
    fd: u64 = 0,
    offset: i64 = 0,
}

fn close_log_cursors(cursors: LogCursor[>..<]&) {
    for i in cursors.len {
        if cursors[i].fd != 0 {
            os_reader::close(cursors[i].fd);
            cursors[i].fd = 0;
        }
    }
    cursors.clear();
}

fn compute_file_fp(path: const u8[:]) -> u64 {
    if path.len == 0 || !file_exists(path) { return 0; }
    var h: u64 = 0xcbf29ce484222325;
    fnv1a_mix_i64(h, stat_size(path, true));
    fnv1a_mix_i64(h, stat_mtime(path, true));
    return h;
}

fn log_file_matches_filter(worker_name: const u8[:], filter: const u8[:]) -> bool {
    if filter.len == 0 || filter == "all" { return true; }
    if worker_name == filter { return true; }
    var pref: u8[>..] = [];
    format(pref, filter, "-");
    return starts_with(worker_name, pref[..]);
}

// Stream newly appended bytes from `<kpm_root>/logs/*.log` using persistent `os_reader` handles
// (O(delta) reads with zero full-file re-reads and automatic rotation recovery).
fn poll_log_stream(logs_dir: const u8[:], filter: const u8[:], cursors: LogCursor[>..<]&, seed_only: bool) {
    if !is_dir(logs_dir) { return; }
    var entries: u8[>..] = [];
    if !list_dir(logs_dir, entries) { return; }
    var pos: i64 = 0;
    while pos < entries.len {
        let nl = find(entries[pos..], "\n");
        let end = if nl < 0 { entries.len } else { pos + nl };
        let fname = entries[pos..end];
        pos = if nl < 0 { entries.len } else { end + 1 };
        if !ends_with(fname, ".log") || fname.len <= 4 { continue; }
        let wname = fname[..fname.len - 4];
        if !log_file_matches_filter(wname, filter) { continue; }

        var full: u8[>..] = [];
        format(full, logs_dir, "/", fname);
        let sz = stat_size(full[..], true);
        if sz < 0 { continue; }

        var idx: i64 = -1;
        for i in cursors.len {
            if cursors[i].name[..] == wname { idx = i; break; }
        }
        if idx < 0 {
            let fd = os_reader::open(full[..]);
            if fd == 0 { continue; }
            cursors.push(LogCursor { name: kboot_ddd::clip(wname, 63), fd: fd, offset: 0 });
            idx = cursors.len - 1;
            if seed_only {
                var sink: u8[>..] = [];
                while cursors[idx].offset < sz {
                    let rem = sz - cursors[idx].offset;
                    let want = if rem > 65536 { 65536 } else { rem };
                    sink.clear();
                    let n = os_reader::read(fd, sink, want);
                    if n <= 0 { break; }
                    cursors[idx].offset += n;
                }
                continue;
            }
        }
        if sz < cursors[idx].offset {
            // Log file rotated or truncated: reopen cleanly from byte 0
            if cursors[idx].fd != 0 { os_reader::close(cursors[idx].fd); }
            cursors[idx].fd = os_reader::open(full[..]);
            cursors[idx].offset = 0;
        }
        if cursors[idx].fd == 0 || sz <= cursors[idx].offset { continue; }

        // Read strictly `<= (sz - offset)` bytes so libc FILE* never latches `feof()`.
        var chunk: u8[>..] = [];
        var reads: i32 = 0;
        while reads < 8 && cursors[idx].offset < sz {
            let rem = sz - cursors[idx].offset;
            let want = if rem > 65536 { 65536 } else { rem };
            let n = os_reader::read(cursors[idx].fd, chunk, want);
            if n <= 0 { break; }
            cursors[idx].offset += n;
            reads += 1;
        }
        if chunk.len == 0 { continue; }

        var out: u8[>..] = [];
        var cpos: i64 = 0;
        while cpos < chunk.len {
            let lnl = find(chunk[cpos..], "\n");
            let lend = if lnl < 0 { chunk.len } else { cpos + lnl };
            let line = chunk[cpos..lend];
            cpos = if lnl < 0 { chunk.len } else { lend + 1 };
            if line.len > 0 {
                format(out, "[", wname, "] ", line, "\n");
            }
        }
        if out.len > 0 {
            write_stdout(out[..]);
            flush_stdout();
        }
    }
}

// ---------------------------------------------------------------------------
// Built-In Dev Reverse-Proxy / Round-Robin Load Balancer (`--proxy <port>`)
// ---------------------------------------------------------------------------

fn ascii_lower_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        var ca = a[i];
        var cb = b[i];
        if ca >= 'A' && ca <= 'Z' { ca += 32; }
        if cb >= 'A' && cb <= 'Z' { cb += 32; }
        if ca != cb { return false; }
    }
    return true;
}

// Parse HTTP/1.1 Content-Length and rewrite Connection header to `close` for clean proxying.
fn prepare_proxy_request(raw: const u8[:], header_end: i64, out: u8[>..]&) {
    out.clear();
    let head = raw[..header_end - 4]; // exclude final \r\n\r\n
    var pos: i64 = 0;
    var first_line = true;
    while pos < head.len {
        let crlf = find(head[pos..], "\r\n");
        let end = if crlf < 0 { head.len } else { pos + crlf };
        let line = head[pos..end];
        pos = if crlf < 0 { head.len } else { end + 2 };
        if first_line {
            out.append(line);
            out.append("\r\n");
            first_line = false;
            continue;
        }
        let col = find(line, ":");
        if col > 0 && ascii_lower_eq(trim(line[..col]), "connection") {
            continue;
        }
        out.append(line);
        out.append("\r\n");
    }
    out.append("Connection: close\r\n\r\n");
    if raw.len > header_end {
        out.append(raw[header_end..]);
    }
}

fn extract_content_length(head: const u8[:]) -> i64 {
    var pos: i64 = 0;
    while pos < head.len {
        let crlf = find(head[pos..], "\r\n");
        let end = if crlf < 0 { head.len } else { pos + crlf };
        let line = head[pos..end];
        pos = if crlf < 0 { head.len } else { end + 2 };
        let col = find(line, ":");
        if col > 0 && ascii_lower_eq(trim(line[..col]), "content-length") {
            let v = parse_i32_dec(line[col + 1..], 0);
            return if v > 0 { v } else { 0 };
        }
    }
    return 0;
}

// Forward one client HTTP/1.1 connection to a live worker via Round-Robin with failover.
fn proxy_serve_client(client_sock: i64, svc: const DevServiceSpec&, rr_cursor: i64&) {
    defer net::close(client_sock);
    let _ = net::set_timeout(client_sock, 1500, 1500);

    var raw: u8[>..] = [];
    var hdr_end: i64 = -1;
    while raw.len < 65536 {
        let n = net::read(client_sock, raw, 8192);
        if n <= 0 { break; }
        let sep = find(raw[..], "\r\n\r\n");
        if sep >= 0 { hdr_end = sep + 4; break; }
    }
    if hdr_end < 0 { return; }

    let clen = extract_content_length(raw[..hdr_end - 4]);
    let want_total = hdr_end + clen;
    while raw.len < want_total && raw.len < 1048576 {
        let n = net::read(client_sock, raw, 16384);
        if n <= 0 { break; }
    }

    var fwd: u8[>..] = [];
    prepare_proxy_request(raw[..], hdr_end, fwd);

    let host = if svc.host.len == 0 || svc.host[..] == "0.0.0.0" { "127.0.0.1" } else { svc.host[..] };
    let np = if svc.numprocs > 0 { svc.numprocs } else { 1 };
    let start_idx = rr_cursor % np;
    rr_cursor += 1;

    for attempt in np {
        let port = svc.port + (((start_idx + attempt) % np) as! i32);
        let up = net::connect_tcp(host, port, 500);
        if up <= 0 { continue; }
        defer net::close(up);
        let _ = net::set_timeout(up, 5000, 5000);
        if !net::write_all(up, fwd[..]) { continue; }
        var chunk: u8[>..] = [];
        loop {
            chunk.clear();
            let n = net::read(up, chunk, 16384);
            if n <= 0 { break; }
            if !net::write_all(client_sock, chunk[..]) { break; }
        }
        return;
    }

    let _ = net::write_all(client_sock,
        "HTTP/1.1 502 Bad Gateway\r\nContent-Type: application/json\r\nContent-Length: 29\r\nConnection: close\r\n\r\n{\"error\":\"upstream_starting\"}");
}

fn find_proxy_service_idx(specs: const DevServiceSpec[>..<]&, target_name: const u8[:]) -> i64 {
    if specs.len == 0 { return -1; }
    if target_name.len == 0 { return 0; }
    for i in specs.len {
        if specs[i].name[..] == target_name { return i; }
    }
    return 0;
}

fn apply_kpm_topology(k_bin: const u8[:], kpm_bin: const u8[:], abs_proj: const u8[:],
                      bin_dir: const u8[:], kpm_root: const u8[:],
                      specs: const DevServiceSpec[>..<]&, t_start: i64) -> bool {
    var need_k = false;
    for i in specs.len {
        if specs[i].entry.len > 0 { need_k = true; break; }
    }

    // Lock project deps once before parallel builds
    if need_k && file_exists(str(abs_proj, "/k.kcl")) {
        var lock_argv: u8[>..] = [];
        argv_push(lock_argv, k_bin);
        argv_push(lock_argv, "lock");
        argv_finish(lock_argv);
        var lock_out: u8[>..] = [];
        let _ = run_cmd_capture(lock_argv[..], abs_proj, lock_out);
    }

    var banner: u8[>..] = [];
    format(banner, "[kboot dev] Building ", specs.len, " service(s) in parallel for kpm supervision...\n");
    write_stdout(banner[..]);

    var want_all: bool[>..] = [];
    for i in specs.len { want_all.push(specs[i].entry.len > 0); }
    var build_ok: bool[>..] = [];
    if !build_services_parallel(k_bin, abs_proj, bin_dir, specs, want_all, true, build_ok) {
        write_stderr("[kboot dev] ERROR: build failed.\n");
        return false;
    }

    // Cleanly stop any previous kpm dev daemon in this project and reset topology
    let _ = kpm_simple_cmd(kpm_bin, kpm_root, "shutdown", "", true);
    var kpm_cfg: u8[>..] = [];
    format(kpm_cfg, kpm_root, "/kpm.kcl");
    if !write_file(kpm_cfg[..], "server { port = 0 }\n") {
        write_stderr("[kboot dev] ERROR: failed writing .kboot/kpm/kpm.kcl\n");
        return false;
    }

    for i in specs.len {
        if !register_service_in_kpm(kpm_bin, kpm_root, abs_proj, bin_dir, specs[i]) {
            var em2: u8[>..] = [];
            format(em2, "[kboot dev] ERROR: failed registering `", specs[i].name[..], "` in kpm\n");
            write_stderr(em2[..]);
            return false;
        }
    }

    if kpm_simple_cmd(kpm_bin, kpm_root, "check", "", true) != 0 {
        write_stderr("[kboot dev] ERROR: `kpm check` failed on generated topology.\n");
        return false;
    }
    if kpm_simple_cmd(kpm_bin, kpm_root, "start", "all", true) != 0 {
        write_stderr("[kboot dev] ERROR: `kpm start all` failed.\n");
        let _ = kpm_simple_cmd(kpm_bin, kpm_root, "shutdown", "", true);
        return false;
    }

    var ready_flags: bool[>..] = [];
    wait_cluster_ready(specs, 4000, ready_flags);
    print_ready_banner(specs, ready_flags, kboot_ddd::now_ms() - t_start);
    let _ = kpm_simple_cmd(kpm_bin, kpm_root, "list", "", false);
    return true;
}

// Launch the built-in kpm-supervised development server with parallel builds, readiness probing,
// live kboot.dev.kcl topology hot-reload, multiplexed log streaming, and per-service selective hot-reload.
fn run_dev_server(opts: const DevOptions&) -> i32 {
    let t_start = kboot_ddd::now_ms();
    var k_bin: u8[>..] = [];
    var kpm_bin: u8[>..] = [];
    if !find_kpm_bin(kpm_bin) {
        write_stderr("[kboot dev] ERROR: `kpm` supervisor not found. Run `kboot dev:install-kpm` or set KPM_BIN.\n");
        return 1;
    }

    var abs_proj: u8[>..] = [];
    if !resolve_abs_project_dir(opts.project_dir[..], abs_proj) {
        write_stderr("[kboot dev] ERROR: cannot resolve project directory.\n");
        return 1;
    }

    var specs: DevServiceSpec[>..<] = [];
    if !load_dev_specs(opts, abs_proj[..], specs) { return 1; }

    var need_k = false;
    for i in specs.len {
        if specs[i].entry.len > 0 { need_k = true; break; }
    }
    if need_k && !find_k_bin(k_bin) {
        write_stderr("[kboot dev] ERROR: `k` compiler not found in PATH or K_BIN.\n");
        return 1;
    }

    var state_dir: u8[>..] = [];
    format(state_dir, abs_proj[..], "/.kboot");
    var bin_dir: u8[>..] = [];
    format(bin_dir, state_dir[..], "/bin");
    var kpm_root: u8[>..] = [];
    format(kpm_root, state_dir[..], "/kpm");
    var logs_dir: u8[>..] = [];
    format(logs_dir, kpm_root[..], "/logs");
    let _ = make_dir(state_dir[..]);
    let _ = make_dir(bin_dir[..]);
    let _ = make_dir(kpm_root[..]);

    if !apply_kpm_topology(k_bin[..], kpm_bin[..], abs_proj[..], bin_dir[..], kpm_root[..], specs, t_start) {
        return 1;
    }

    if opts.once {
        write_stdout("[kboot dev] Background mode (--once). Manage with: kboot dev:ps | dev:status | dev:logs | dev:restart | dev:stop\n");
        return 0;
    }

    var cfg_path: u8[>..] = [];
    if opts.config_path.len > 0 { cfg_path.append(opts.config_path[..]); }
    else { format(cfg_path, abs_proj[..], "/kboot.dev.kcl"); }
    var last_cfg_fp = compute_file_fp(cfg_path[..]);

    install_cancel_handlers();
    var log_cursors: LogCursor[>..<] = [];
    defer close_log_cursors(log_cursors);
    if opts.stream_logs {
        poll_log_stream(logs_dir[..], "all", log_cursors, false);
    }

    var proxy_listener: i64 = -1;
    var proxy_rr: i64 = 0;
    if opts.proxy_port > 0 {
        proxy_listener = net::listen_tcp("127.0.0.1", opts.proxy_port);
        if proxy_listener > 0 {
            let pidx = find_proxy_service_idx(specs, opts.proxy_service[..]);
            var pm: u8[>..] = [];
            format(pm, "[kboot dev] Dev load-balancer proxy listening on http://127.0.0.1:", opts.proxy_port,
                   " -> `", specs[pidx].name[..], "` (", specs[pidx].numprocs, " worker(s), Round-Robin failover)\n");
            write_stdout(pm[..]);
        } else {
            write_stderr("[kboot dev] WARN: failed to bind --proxy port\n");
        }
    }
    defer { if proxy_listener > 0 { net::close(proxy_listener); } };

    var last_entry_fps: u64[>..] = [];
    var last_shared, last_cnt = compute_scoped_fingerprints(abs_proj[..], specs, last_entry_fps);
    if opts.watch {
        var wm: u8[>..] = [];
        format(wm, "[kboot dev] Watching ", last_cnt, " source file(s) (per-service selective hot reload + live topology reload; Ctrl-C to stop)...\n");
        write_stdout(wm[..]);
    } else {
        write_stdout("[kboot dev] Running under kpm supervision (watch disabled; Ctrl-C to stop)...\n");
    }

    var last_poll_ms = kboot_ddd::now_ms();
    while !is_cancelled() {
        if proxy_listener > 0 {
            var cli = net::accept(proxy_listener, 40);
            var served: i32 = 0;
            while cli > 0 && served < 32 && !is_cancelled() {
                let pidx = find_proxy_service_idx(specs, opts.proxy_service[..]);
                if pidx >= 0 {
                    proxy_serve_client(cli, specs[pidx], proxy_rr);
                } else {
                    net::close(cli);
                }
                served += 1;
                cli = net::accept(proxy_listener, 0);
            }
            let now_p = kboot_ddd::now_ms();
            if now_p - last_poll_ms < 200 { continue; }
            last_poll_ms = now_p;
        } else {
            sleep_ms(200);
        }
        if is_cancelled() { break; }

        if opts.stream_logs {
            poll_log_stream(logs_dir[..], "all", log_cursors, false);
        }
        if !opts.watch { continue; }

        // 1. Live `kboot.dev.kcl` topology hot-reload (scale numprocs, ports, env, or services without restart!)
        let cur_cfg_fp = compute_file_fp(cfg_path[..]);
        if cur_cfg_fp != last_cfg_fp && cur_cfg_fp != 0 {
            sleep_ms(120);
            if is_cancelled() { break; }
            last_cfg_fp = compute_file_fp(cfg_path[..]);
            var new_specs: DevServiceSpec[>..<] = [];
            if !load_dev_specs(opts, abs_proj[..], new_specs) {
                write_stderr("[kboot dev] Invalid topology config — keeping previous kpm cluster alive.\n");
            } else {
                write_stdout("[kboot dev] Topology config changed -> re-applying kpm cluster...\n");
                let t_topo = kboot_ddd::now_ms();
                var new_need_k = false;
                for i in new_specs.len {
                    if new_specs[i].entry.len > 0 { new_need_k = true; break; }
                }
                if new_need_k && k_bin.len == 0 { let _ = find_k_bin(k_bin); }
                if apply_kpm_topology(k_bin[..], kpm_bin[..], abs_proj[..], bin_dir[..], kpm_root[..], new_specs, t_topo) {
                    specs.clear();
                    for i in new_specs.len { specs.push(new_specs[i]); }
                    need_k = new_need_k;
                    close_log_cursors(log_cursors);
                    last_shared, last_cnt = compute_scoped_fingerprints(abs_proj[..], specs, last_entry_fps);
                } else {
                    write_stderr("[kboot dev] Topology reload failed.\n");
                }
            }
            continue;
        }

        if !need_k { continue; }

        // 2. Per-service selective incremental hot-reload
        var cur_entry_fps: u64[>..] = [];
        var cur_shared, cur_cnt = compute_scoped_fingerprints(abs_proj[..], specs, cur_entry_fps);
        var shared_changed = (cur_shared != last_shared) || (cur_cnt != last_cnt);
        var any_entry_changed = false;
        for i in specs.len {
            if cur_entry_fps[i] != last_entry_fps[i] { any_entry_changed = true; break; }
        }
        if !shared_changed && !any_entry_changed { continue; }

        // 120ms debounce to coalesce multi-file editor saves
        sleep_ms(120);
        if is_cancelled() { break; }
        cur_shared, cur_cnt = compute_scoped_fingerprints(abs_proj[..], specs, cur_entry_fps);
        shared_changed = (cur_shared != last_shared) || (cur_cnt != last_cnt);

        var want: bool[>..] = [];
        for i in specs.len {
            let dirty = specs[i].entry.len > 0 && (shared_changed || cur_entry_fps[i] != last_entry_fps[i]);
            want.push(dirty);
        }

        last_shared = cur_shared;
        last_cnt = cur_cnt;
        last_entry_fps.clear();
        for i in cur_entry_fps.len { last_entry_fps.push(cur_entry_fps[i]); }

        let rb_start = kboot_ddd::now_ms();
        write_stdout("[kboot dev] Source change detected -> selective rebuild...\n");
        var rb_ok: bool[>..] = [];
        let _ = build_services_parallel(k_bin[..], abs_proj[..], bin_dir[..], specs, want, true, rb_ok);

        var reloaded_any = false;
        for i in specs.len {
            if !want[i] { continue; }
            if !rb_ok[i] {
                var fail_m: u8[>..] = [];
                format(fail_m, "[kboot dev] Build failed for `", specs[i].name[..], "` — keeping previous workers alive.\n");
                write_stderr(fail_m[..]);
            } else {
                var ok_m: u8[>..] = [];
                format(ok_m, "[kboot dev] Reloading `", specs[i].name[..], "` via kpm restart (",
                       kboot_ddd::now_ms() - rb_start, " ms)...\n");
                write_stdout(ok_m[..]);
                let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "restart", specs[i].name[..], true);
                reloaded_any = true;
            }
        }
        if reloaded_any {
            let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "list", "", false);
        }
    }

    write_stdout("\n[kboot dev] Shutting down kpm cluster...\n");
    let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "shutdown", "", false);
    return 0;
}

// Companion management commands: `dev:ps`, `dev:status`, `dev:logs [target] [-f]`, `dev:restart [target]`, `dev:stop`.
fn run_dev_manage(action: const u8[:], project_dir: const u8[:], target: const u8[:],
                  tail_lines: i32, as_json: bool, follow: bool) -> i32 {
    var kpm_bin: u8[>..] = [];
    if !find_kpm_bin(kpm_bin) {
        write_stderr("[kboot dev] ERROR: `kpm` supervisor not found. Run `kboot dev:install-kpm`.\n");
        return 1;
    }
    var abs_proj: u8[>..] = [];
    if !resolve_abs_project_dir(project_dir, abs_proj) { return 1; }
    var kpm_root: u8[>..] = [];
    format(kpm_root, abs_proj[..], "/.kboot/kpm");
    if !is_dir(kpm_root[..]) {
        write_stderr("[kboot dev] No active .kboot/kpm cluster in this project. Start one with `kboot dev`.\n");
        return 1;
    }

    if action == "ps" {
        return kpm_simple_cmd(kpm_bin[..], kpm_root[..], "list", "", false);
    }
    if action == "status" {
        var argv: u8[>..] = [];
        argv_push(argv, kpm_bin[..]);
        argv_push(argv, "--root");
        argv_push(argv, kpm_root[..]);
        if as_json { argv_push(argv, "--json"); }
        argv_push(argv, "status");
        argv_finish(argv);
        return run_cmd_inherit(argv[..], abs_proj[..]);
    }
    if action == "stop" {
        return kpm_simple_cmd(kpm_bin[..], kpm_root[..], "shutdown", "", false);
    }
    if action == "logs" {
        var t_str: u8[>..] = [];
        format(t_str, if tail_lines > 0 { tail_lines } else { 50 });
        var argv: u8[>..] = [];
        argv_push(argv, kpm_bin[..]);
        argv_push(argv, "--root");
        argv_push(argv, kpm_root[..]);
        argv_push(argv, "logs");
        argv_push(argv, if target.len > 0 { target } else { "all" });
        argv_push(argv, "--tail");
        argv_push(argv, t_str[..]);
        argv_finish(argv);
        let rc = run_cmd_inherit(argv[..], abs_proj[..]);
        if !follow { return rc; }

        var logs_dir: u8[>..] = [];
        format(logs_dir, kpm_root[..], "/logs");
        var cursors: LogCursor[>..<] = [];
        defer close_log_cursors(cursors);
        poll_log_stream(logs_dir[..], target, cursors, true);
        install_cancel_handlers();
        while !is_cancelled() {
            sleep_ms(150);
            if is_cancelled() { break; }
            poll_log_stream(logs_dir[..], target, cursors, false);
        }
        return 0;
    }
    if action == "restart" {
        var k_bin: u8[>..] = [];
        if find_k_bin(k_bin) {
            var opts = DevOptions { project_dir: kboot_ddd::clip(abs_proj[..], 255), .. };
            var specs: DevServiceSpec[>..<] = [];
            if load_dev_specs(opts, abs_proj[..], specs) {
                var bin_dir: u8[>..] = [];
                format(bin_dir, abs_proj[..], "/.kboot/bin");
                var want: bool[>..] = [];
                for i in specs.len {
                    let match_t = specs[i].entry.len > 0 && (target.len == 0 || target == "all" || target == specs[i].name[..]);
                    want.push(match_t);
                }
                var ok_flags: bool[>..] = [];
                if !build_services_parallel(k_bin[..], abs_proj[..], bin_dir[..], specs, want, true, ok_flags) {
                    return 1;
                }
            }
        }
        return kpm_simple_cmd(kpm_bin[..], kpm_root[..], "restart", if target.len > 0 { target } else { "all" }, false);
    }
    return 2;
}
