// KBoot CLI — Artisan-style developer tooling for KBoot DDD applications.
// Provides code generators for Bounded Contexts, Aggregates, Controllers, and Migrations,
// plus CLI command dispatch (`new`, `make:aggregate`, `make:controller`, `make:migration`, `doctor`).

namespace kboot_cli;

import std;
import os;
import kboot_ddd;
import kboot_config;
import kboot_orm;

fn render_help(out: u8[>..]&) {
    out.append("""
        KBoot CLI (Laravel-inspired DDD Framework for K)

        Usage:
          kboot <command> [arguments]

        Commands:
          dev [options]                      Run built-in kpm multi-process dev server with hot reload
            --entry <file>                     Entry .k file (default: from k.kcl or main.k)
            --port <N>                         Base HTTP port (default: 8000)
            --host <addr>                      Bind host (default: 127.0.0.1)
            --workers <N>                      Worker process replicas under kpm (default: 1)
            --config <file>                    Multi-service topology file (default: kboot.dev.kcl)
            --no-watch                         Disable file watcher / hot reload
            --once                             Start cluster in background via kpm and exit
          dev:ps                             Show running kpm dev cluster workers
          dev:logs [target]                  Show recent kpm worker logs (default: first service / all)
          dev:restart [target]               Rebuild & gracefully restart dev service(s) via kpm
          dev:stop                           Gracefully shut down the kpm dev cluster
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
    watch: bool = true,
    once: bool = false,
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

// Launch the built-in kpm-supervised development server with optional hot-reload file watching.
fn run_dev_server(opts: const DevOptions&) -> i32 {
    var k_bin: u8[>..] = [];
    var kpm_bin: u8[>..] = [];
    if !find_kpm_bin(kpm_bin) {
        write_stderr("[kboot dev] ERROR: `kpm` supervisor not found. Install https://github.com/kense-labs/kpm or set KPM_BIN.\n");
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
    let _ = make_dir(state_dir[..]);
    let _ = make_dir(bin_dir[..]);
    let _ = make_dir(kpm_root[..]);

    // Cleanly stop any previous kpm dev daemon in this project and reset topology
    let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "shutdown", "", true);
    var kpm_cfg: u8[>..] = [];
    format(kpm_cfg, kpm_root[..], "/kpm.kcl");
    if !write_file(kpm_cfg[..], "server { port = 0 }\n") {
        write_stderr("[kboot dev] ERROR: failed writing .kboot/kpm/kpm.kcl\n");
        return 1;
    }

    // Lock & build all K-based services
    if need_k && file_exists(str(abs_proj[..], "/k.kcl")) {
        var lock_argv: u8[>..] = [];
        argv_push(lock_argv, k_bin[..]);
        argv_push(lock_argv, "lock");
        argv_finish(lock_argv);
        var lock_out: u8[>..] = [];
        let _ = run_cmd_capture(lock_argv[..], abs_proj[..], lock_out);
    }

    var banner: u8[>..] = [];
    format(banner, "[kboot dev] Building ", specs.len, " service(s) for kpm supervision...\n");
    write_stdout(banner[..]);

    for i in specs.len {
        let s = specs[i];
        if s.entry.len > 0 {
            var sdir: u8[>..] = [];
            if s.cwd.len > 0 { format(sdir, abs_proj[..], "/", s.cwd[..]); }
            else { sdir.append(abs_proj[..]); }
            var bin_path: u8[>..] = [];
            format(bin_path, bin_dir[..], "/", s.name[..]);
            if !build_dev_service(k_bin[..], sdir[..], s.entry[..], bin_path[..], false) {
                var em: u8[>..] = [];
                format(em, "[kboot dev] ERROR: initial build failed for service `", s.name[..], "`\n");
                write_stderr(em[..]);
                return 1;
            }
        }
        if !register_service_in_kpm(kpm_bin[..], kpm_root[..], abs_proj[..], bin_dir[..], s) {
            var em2: u8[>..] = [];
            format(em2, "[kboot dev] ERROR: failed registering `", s.name[..], "` in kpm\n");
            write_stderr(em2[..]);
            return 1;
        }
    }

    if kpm_simple_cmd(kpm_bin[..], kpm_root[..], "check", "", true) != 0 {
        write_stderr("[kboot dev] ERROR: `kpm check` failed on generated topology.\n");
        return 1;
    }
    if kpm_simple_cmd(kpm_bin[..], kpm_root[..], "start", "all", false) != 0 {
        write_stderr("[kboot dev] ERROR: `kpm start all` failed.\n");
        let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "shutdown", "", true);
        return 1;
    }

    write_stdout("[kboot dev] kpm cluster running:\n");
    let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "list", "", false);

    if opts.once {
        write_stdout("[kboot dev] Background mode (--once). Manage with: kboot dev:ps | kboot dev:logs | kboot dev:restart | kboot dev:stop\n");
        return 0;
    }

    install_cancel_handlers();
    var last_hash, last_cnt = compute_watch_fingerprint(abs_proj[..]);
    if opts.watch {
        var wm: u8[>..] = [];
        format(wm, "[kboot dev] Watching ", last_cnt, " source file(s) for hot reload (Ctrl-C to stop)...\n");
        write_stdout(wm[..]);
    } else {
        write_stdout("[kboot dev] Running under kpm supervision (watch disabled; Ctrl-C to stop)...\n");
    }

    while !is_cancelled() {
        sleep_ms(350);
        if is_cancelled() { break; }
        if !opts.watch || !need_k { continue; }

        let cur_hash, cur_cnt = compute_watch_fingerprint(abs_proj[..]);
        if cur_hash != last_hash || cur_cnt != last_cnt {
            last_hash = cur_hash;
            last_cnt = cur_cnt;
            write_stdout("[kboot dev] Source change detected -> rebuilding...\n");
            var all_ok = true;
            for i in specs.len {
                let s = specs[i];
                if s.entry.len == 0 { continue; }
                var sdir: u8[>..] = [];
                if s.cwd.len > 0 { format(sdir, abs_proj[..], "/", s.cwd[..]); }
                else { sdir.append(abs_proj[..]); }
                var bin_path: u8[>..] = [];
                format(bin_path, bin_dir[..], "/", s.name[..]);
                if !build_dev_service(k_bin[..], sdir[..], s.entry[..], bin_path[..], true) {
                    all_ok = false;
                    var fail_m: u8[>..] = [];
                    format(fail_m, "[kboot dev] Build failed for `", s.name[..], "` — keeping previous workers alive.\n");
                    write_stderr(fail_m[..]);
                } else {
                    var ok_m: u8[>..] = [];
                    format(ok_m, "[kboot dev] Reloading `", s.name[..], "` via kpm restart...\n");
                    write_stdout(ok_m[..]);
                    let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "restart", s.name[..], false);
                }
            }
            if all_ok {
                let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "list", "", false);
            }
        }
    }

    write_stdout("\n[kboot dev] Shutting down kpm cluster...\n");
    let _ = kpm_simple_cmd(kpm_bin[..], kpm_root[..], "shutdown", "", false);
    return 0;
}

// Companion management commands: `dev:ps`, `dev:logs [target]`, `dev:restart [target]`, `dev:stop`.
fn run_dev_manage(action: const u8[:], project_dir: const u8[:], target: const u8[:]) -> i32 {
    var kpm_bin: u8[>..] = [];
    if !find_kpm_bin(kpm_bin) {
        write_stderr("[kboot dev] ERROR: `kpm` supervisor not found.\n");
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
    if action == "stop" {
        return kpm_simple_cmd(kpm_bin[..], kpm_root[..], "shutdown", "", false);
    }
    if action == "logs" {
        var argv: u8[>..] = [];
        argv_push(argv, kpm_bin[..]);
        argv_push(argv, "--root");
        argv_push(argv, kpm_root[..]);
        argv_push(argv, "logs");
        argv_push(argv, if target.len > 0 { target } else { "all" });
        argv_push(argv, "--tail");
        argv_push(argv, "50");
        argv_finish(argv);
        return run_cmd_inherit(argv[..], abs_proj[..]);
    }
    if action == "restart" {
        // Rebuild K services before restarting if compiler & specs exist
        var k_bin: u8[>..] = [];
        if find_k_bin(k_bin) {
            var opts = DevOptions { project_dir: kboot_ddd::clip(abs_proj[..], 255), .. };
            var specs: DevServiceSpec[>..<] = [];
            if load_dev_specs(opts, abs_proj[..], specs) {
                var bin_dir: u8[>..] = [];
                format(bin_dir, abs_proj[..], "/.kboot/bin");
                for i in specs.len {
                    let s = specs[i];
                    if s.entry.len == 0 { continue; }
                    if target.len > 0 && target != "all" && target != s.name[..] { continue; }
                    var sdir: u8[>..] = [];
                    if s.cwd.len > 0 { format(sdir, abs_proj[..], "/", s.cwd[..]); }
                    else { sdir.append(abs_proj[..]); }
                    var bin_path: u8[>..] = [];
                    format(bin_path, bin_dir[..], "/", s.name[..]);
                    if !build_dev_service(k_bin[..], sdir[..], s.entry[..], bin_path[..], true) {
                        return 1;
                    }
                }
            }
        }
        return kpm_simple_cmd(kpm_bin[..], kpm_root[..], "restart", if target.len > 0 { target } else { "all" }, false);
    }
    return 2;
}
