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

struct CliSocket {
    fd: i64 = -1,
}

fn dispose(s: CliSocket&) {
    if s.fd > 0 {
        net::close(s.fd);
        s.fd = -1;
    }
}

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
          make:command <domain.action>       Generate a CQRS @Command + @CommandHandler (write side)
          make:query <domain.action>         Generate a CQRS @Query + @QueryHandler (read side)
          make:model <Name> <table>          Generate an ORM @Table model in kboot_models
          make:controller <name>             Generate a thin CQRS HTTP Controller in kboot_routes
          make:listener <event> <fn_name>    Generate an async DDD @EventListener in kboot_listeners
          make:migration <version> <name>    Generate a versioned SQL migration module
          make:job <queue> <fn_name>         Generate a durable @Job worker module
          make:workflow <domain.flow>        Generate a durable checkpointed @WorkflowDef module
          doctor                             Check KBoot, K compiler & kpm readiness
          version                            Print KBoot CLI version
          help                               Show this help
        """);
}

checkfree fn cli_is_valid_ident(s: const u8[:]) -> bool {
    guard s.len > 0 && s.len <= 63 else { return false; }
    let c0 = s[0];
    guard (c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z') || c0 == '_' else { return false; }
    for i in 0..s.len {
        let c = s[i];
        if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_') {
            return false;
        }
    }
    return true;
}

checkfree fn cli_is_safe_str_arg(s: const u8[:]) -> bool {
    guard s.len > 0 && s.len <= 127 else { return false; }
    for i in 0..s.len {
        let c = s[i];
        if c < 32 || c == 127 || c == '"' || c == '\\' { return false; }
    }
    return true;
}

checkfree fn cli_is_valid_version_id(s: const u8[:]) -> bool {
    guard s.len > 0 && s.len <= 32 else { return false; }
    for i in 0..s.len {
        let c = s[i];
        if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_') {
            return false;
        }
    }
    return true;
}

fn gen_aggregate_code(context: const u8[:], name: const u8[:], out: u8[>..]&) {
    if !cli_is_valid_ident(context) || !cli_is_valid_ident(name) { return; }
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
        "    let _ = events.record(\"", context, ".created\", \"", name, "\", meta, ctx, \"{}\");\n",
        "    return ", name, " { meta: meta, title: kboot_ddd::clip(title, 127) }, kboot_ddd::ok_err();\n",
        "}\n");
}

checkfree fn cli_is_valid_logical_name(s: const u8[:]) -> bool {
    guard s.len > 0 && s.len <= 95 else { return false; }
    let c0 = s[0];
    guard (c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z') || c0 == '_' else { return false; }
    for i in 0..s.len {
        let c = s[i];
        if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '.' || c == '-') {
            return false;
        }
    }
    return true;
}

fn cli_to_snake(s: const u8[:], out: u8[>..]&) {
    out.clear();
    for i in 0..s.len {
        let c = s[i];
        if c >= 'A' && c <= 'Z' {
            if i > 0 && out.len > 0 && out[out.len - 1] != '_' {
                let prev = s[i - 1];
                if (prev >= 'a' && prev <= 'z') || (prev >= '0' && prev <= '9') {
                    out.push('_');
                }
            }
            out.push(c + 32);
        } else if c == '.' || c == '-' {
            if out.len > 0 && out[out.len - 1] != '_' { out.push('_'); }
        } else {
            out.push(c);
        }
    }
}

fn cli_to_dotted_lower(s: const u8[:], out: u8[>..]&) {
    out.clear();
    for i in 0..s.len {
        let c = s[i];
        if c >= 'A' && c <= 'Z' {
            if i > 0 && out.len > 0 && out[out.len - 1] != '_' && out[out.len - 1] != '.' && out[out.len - 1] != '-' {
                let prev = s[i - 1];
                if (prev >= 'a' && prev <= 'z') || (prev >= '0' && prev <= '9') {
                    out.push('_');
                }
            }
            out.push(c + 32);
        } else {
            out.push(c);
        }
    }
}

fn cli_to_pascal(s: const u8[:], out: u8[>..]&) {
    out.clear();
    var cap_next = true;
    for i in 0..s.len {
        let c = s[i];
        if c == '_' || c == '.' || c == '-' {
            cap_next = true;
        } else if cap_next {
            out.push(if c >= 'a' && c <= 'z' { c - 32 } else { c });
            cap_next = false;
        } else {
            out.push(c);
        }
    }
}

fn gen_command_code(name: const u8[:], out: u8[>..]&) {
    if !cli_is_valid_logical_name(name) { return; }
    var logical: u8[>..] = [];
    cli_to_dotted_lower(name, logical);
    var pascal: u8[>..] = [];
    cli_to_pascal(name, pascal);
    format(out,
        "// CQRS Write Side: ", pascal[..], "Cmd + @CommandHandler(\"", logical[..], "\") (Application Layer)\n",
        "import std;\n",
        "import kboot.prelude;\n",
        "import kboot_ddd;\n",
        "import kboot_orm;\n\n",
        "@Command(\"", logical[..], "\")\n",
        "struct ", pascal[..], "Cmd {\n",
        "    @Required\n",
        "    title: u8[..127] = \"\",\n",
        "}\n\n",
        "struct ", pascal[..], "Result {\n",
        "    id: u8[..63] = \"\",\n",
        "    title: u8[..127] = \"\",\n",
        "}\n\n",
        "@CommandHandler(\"", logical[..], "\")\n",
        "async fn kboot_commands::execute<Ctx>(ctx: const Ctx&, cmd: ", pascal[..], "Cmd) -> ", pascal[..], "Result, DomainError {\n",
        "    using var tx = kboot_orm::tx_guard_begin(ctx.db);\n",
        "    if !tx.active { return ", pascal[..], "Result { .. }, kboot_ddd::err_infra(\"tx_begin\", \"failed starting tx\"); }\n",
        "    let eid = kboot_ddd::entity_id_new(\"ent\");\n",
        "    let cerr = kboot_orm::tx_guard_commit(tx);\n",
        "    if !cerr.is_ok() { return ", pascal[..], "Result { .. }, cerr; }\n",
        "    return ", pascal[..], "Result { id: eid.raw, title: cmd.title }, kboot_ddd::ok_err();\n",
        "}\n");
}

fn gen_query_code(name: const u8[:], out: u8[>..]&) {
    if !cli_is_valid_logical_name(name) { return; }
    var logical: u8[>..] = [];
    cli_to_dotted_lower(name, logical);
    var pascal: u8[>..] = [];
    cli_to_pascal(name, pascal);
    format(out,
        "// CQRS Read Side: ", pascal[..], "Query + @QueryHandler(\"", logical[..], "\") (Application Layer)\n",
        "import std;\n",
        "import kboot.prelude;\n",
        "import kboot_ddd;\n\n",
        "@Query(\"", logical[..], "\")\n",
        "struct ", pascal[..], "Query {\n",
        "    page: i64 = 1,\n",
        "    per_page: i64 = 20,\n",
        "}\n\n",
        "@QueryHandler(\"", logical[..], "\")\n",
        "async fn kboot_queries::ask<Ctx>(ctx: const Ctx&, q: ", pascal[..], "Query) -> u8[>..], DomainError {\n",
        "    let _ = ctx; let _ = q;\n",
        "    var out: u8[>..] = [];\n",
        "    out.append(\"{\\\"data\\\":[]}\");\n",
        "    return out, kboot_ddd::ok_err();\n",
        "}\n");
}

fn gen_controller_code(name: const u8[:], route_prefix: const u8[:], out: u8[>..]&) {
    if !cli_is_valid_ident(name) || !cli_is_safe_str_arg(route_prefix) || route_prefix[0] != '/' { return; }
    var ns: u8[>..] = [];
    cli_to_snake(name, ns);
    var pascal: u8[>..] = [];
    cli_to_pascal(name, pascal);
    format(out,
        "// Thin CQRS HTTP Controller: ", pascal[..], " (Interface Layer — zero DB/ORM access!)\n",
        "namespace ", ns[..], ";\n\n",
        "import std;\n",
        "import kboot_ddd;\n",
        "import kboot_http;\n",
        "import kboot_validation;\n\n",
        "@kboot_ddd::Command(\"", ns[..], ".create\")\n",
        "struct Create", pascal[..], "Cmd {\n",
        "    @kboot_validation::Required\n",
        "    title: u8[..127] = \"\",\n",
        "}\n\n",
        "@kboot_ddd::Query(\"", ns[..], ".list\")\n",
        "struct List", pascal[..], "Query {\n",
        "    page: i64 = 1,\n",
        "}\n\n",
        "@kboot_http::Get(\"", route_prefix, "\")\n",
        "@kboot_http::OpenApi(\"List ", pascal[..], "\", \"", pascal[..], "\")\n",
        "async fn kboot_routes::list_", ns[..], "<Ctx>(ctx: const Ctx&, req: kboot_http::Request&, resp: kboot_http::Response&) {\n",
        "    let q = List", pascal[..], "Query { page: req.query_int(\"page\", 1) };\n",
        "    let body, err = await kboot_ddd::dispatch_query<u8[>..]>(ctx, q);\n",
        "    if !err.is_ok() { let _ = resp.error(err); return; }\n",
        "    let _ = resp.json(200, body[..]);\n",
        "}\n\n",
        "@kboot_http::Post(\"", route_prefix, "\")\n",
        "@kboot_http::RequireRole(\"member\")\n",
        "@kboot_http::Throttle(60, 60000)\n",
        "@kboot_http::OpenApi(\"Create ", pascal[..], "\", \"", pascal[..], "\")\n",
        "async fn kboot_routes::create_", ns[..], "<Ctx>(ctx: const Ctx&, req: kboot_http::Request&, resp: kboot_http::Response&) {\n",
        "    var cmd = Create", pascal[..], "Cmd { .. };\n",
        "    if !kboot_http::bind_and_validate(req, resp, cmd) { return; }\n",
        "    let res, err = await kboot_ddd::dispatch_command<Create", pascal[..], "Cmd>(ctx, cmd);\n",
        "    if !err.is_ok() { let _ = resp.error(err); return; }\n",
        "    let _ = resp.json_struct(201, res);\n",
        "}\n");
}

fn gen_model_code(name: const u8[:], table: const u8[:], out: u8[>..]&) {
    if !cli_is_valid_ident(name) || !cli_is_valid_ident(table) { return; }
    var pascal: u8[>..] = [];
    cli_to_pascal(name, pascal);
    var tbl: u8[>..] = [];
    cli_to_snake(table, tbl);
    format(out,
        "// Declarative ORM Model: ", pascal[..], " (auto-migrated via namespace kboot_models)\n",
        "import kboot.prelude;\n\n",
        "@Table(\"", tbl[..], "\")\n",
        "struct kboot_models::", pascal[..], " {\n",
        "    @PrimaryKey @Column(\"id\", \"TEXT\", false)\n",
        "    id: u8[..63] = \"\",\n\n",
        "    @Column(\"name\", \"TEXT\", false)\n",
        "    name: u8[..127] = \"\",\n\n",
        "    @Column(\"created_at_ms\", \"INTEGER\", false)\n",
        "    created_at_ms: i64 = 0,\n",
        "}\n");
}

fn gen_listener_code(event_name: const u8[:], name: const u8[:], out: u8[>..]&) {
    if !cli_is_safe_str_arg(event_name) || !cli_is_valid_ident(name) { return; }
    var ev: u8[>..] = [];
    cli_to_dotted_lower(event_name, ev);
    var fn_name: u8[>..] = [];
    cli_to_snake(name, fn_name);
    format(out,
        "// Declarative DDD Event Listener: ", fn_name[..], " (auto-discovered via namespace kboot_listeners)\n",
        "import kboot.prelude;\n",
        "import kboot_ddd;\n\n",
        "@EventListener(\"", ev[..], "\")\n",
        "async fn kboot_listeners::", fn_name[..], "<Ctx>(ctx: const Ctx&, rec: kboot_ddd::DomainEventRecord, payload_json: const u8[:]) {\n",
        "    let _ = ctx; let _ = rec; let _ = payload_json;\n",
        "}\n");
}

fn gen_migration_code(version: const u8[:], name: const u8[:], out: u8[>..]&) {
    if !cli_is_valid_version_id(version) || !cli_is_valid_ident(name) { return; }
    var fn_name: u8[>..] = [];
    cli_to_snake(name, fn_name);
    format(out,
        "// KBoot Migration ", version, ": ", fn_name[..], "\n",
        "import kboot_orm;\n",
        "import kboot_ddd;\n\n",
        "fn migrate_", version, "(db: const kboot_orm::Db&) -> bool, kboot_ddd::DomainError {\n",
        "    return kboot_orm::run_migration(db, \"", version, "\", \"", fn_name[..], "\", \"\"\"\n",
        "        -- Write SQL DDL here\n",
        "        \"\"\");\n",
        "}\n");
}

fn gen_job_code(queue: const u8[:], name: const u8[:], out: u8[>..]&) {
    if !cli_is_safe_str_arg(queue) || !cli_is_valid_ident(name) { return; }
    var q: u8[>..] = [];
    cli_to_dotted_lower(queue, q);
    var fn_name: u8[>..] = [];
    cli_to_snake(name, fn_name);
    format(out,
        "// KBoot Durable Job: ", fn_name[..], " (auto-discovered via namespace kboot_jobs)\n",
        "import std;\n",
        "import kboot_ddd;\n",
        "import kboot_orm;\n",
        "import kboot_queue;\n\n",
        "@kboot_queue::Job(\"", q[..], "\", 3)\n",
        "async fn kboot_jobs::", fn_name[..], "<Ctx>(db: kboot_orm::Db, ctx: const Ctx&, job_id: const u8[:], payload: const u8[:]) -> bool {\n",
        "    let _ = db; let _ = ctx; let _ = job_id;\n",
        "    return payload.len > 0;\n",
        "}\n");
}

fn gen_workflow_code(name: const u8[:], out: u8[>..]&) {
    if !cli_is_valid_logical_name(name) { return; }
    var wf_id: u8[>..] = [];
    cli_to_dotted_lower(name, wf_id);
    var fn_name: u8[>..] = [];
    cli_to_snake(name, fn_name);
    format(out,
        "// KBoot Durable Workflow: ", wf_id[..], " (auto-discovered via namespace kboot_workflows)\n",
        "import std;\n",
        "import kboot_ddd;\n",
        "import kboot_orm;\n",
        "import kboot_workflow;\n\n",
        "@kboot_workflow::WorkflowDef(\"", wf_id[..], "\", 1)\n",
        "async fn kboot_workflows::", fn_name[..], "<Ctx>(db: kboot_orm::Db, ctx: const Ctx&, workflow_id: const u8[:]) -> bool {\n",
        "    let _ = ctx;\n",
        "    let wf = kboot_workflow::wf_handle(db, workflow_id);\n",
        "    var step1_out: u8[>..] = [];\n",
        "    let ok1 = wf.step(\"step_1\", step1_out) { res =>\n",
        "        res.append(\"{\\\"done\\\":true}\");\n",
        "        true\n",
        "    };\n",
        "    if !ok1 { return false; }\n",
        "    var sig_payload: u8[>..] = [];\n",
        "    if !(await kboot_workflow::wf_wait_signal_async(db, workflow_id, \"approval\", 25, 5000, sig_payload)) {\n",
        "        return false;\n",
        "    }\n",
        "    let _ = wf.complete(sig_payload[..]);\n",
        "    return true;\n",
        "}\n");
}

fn run_doctor(out: u8[>..]&) -> bool {
    using var db = kboot_orm::db_open_using(":memory:");
    if db.handle == 0 {
        out.append("[FAIL] sqlite3 driver: failed opening in-memory database\n");
        return false;
    }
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
    if !is_valid_service_name(app_name) {
        format(out, "ERROR: invalid app name `", app_name, "` (must match [A-Za-z0-9_-], max 63 bytes, not starting with '-')\n");
        return false;
    }
    let _ = make_dir(dir);
    let _ = make_dir(str(dir, "/domain"));
    let _ = make_dir(str(dir, "/application"));
    let _ = make_dir(str(dir, "/infrastructure"));
    let _ = make_dir(str(dir, "/interfaces"));
    let _ = make_dir(str(dir, "/tests"));

    var kcl_text: u8[>..] = [];
    format(kcl_text,
        "package {\n    name = \"", app_name, "\"\n    version = \"0.1.0\"\n    license = \"MIT\"\n    edition = \"2026\"\n}\n",
        "toolchain { version = \">=0.8.3\" }\n",
        "dependencies {}\n",
        "build { entry = \"main.k\" output = \"build\" }\n",
        "test { directory = \"tests\" }\n");
    if !write_file(str(dir, "/k.kcl"), kcl_text[..]) { return false; }

    var agg_code: u8[>..] = [];
    gen_aggregate_code("core", "Workspace", agg_code);
    if !write_file(str(dir, "/domain/workspace.k"), agg_code[..]) { return false; }

    var ctrl_code: u8[>..] = [];
    gen_controller_code("workspaces", "/v1/workspaces", ctrl_code);
    if !write_file(str(dir, "/interfaces/workspaces.k"), ctrl_code[..]) { return false; }

    var cqrs_code: u8[>..] = [];
    format(cqrs_code,
        "// Application Layer — CQRS Command & Query Handlers (owns transactions & persistence)\n",
        "import std;\n",
        "import kboot_ddd;\n",
        "import kboot_orm;\n",
        "import interfaces.workspaces;\n\n",
        "@kboot_ddd::CommandHandler(\"workspaces.create\")\n",
        "async fn kboot_commands::execute<Ctx>(ctx: const Ctx&, cmd: workspaces::CreateWorkspacesCmd) -> workspaces::CreateWorkspacesCmd, kboot_ddd::DomainError {\n",
        "    using var tx = kboot_orm::tx_guard_begin(ctx.db);\n",
        "    if !tx.active { return cmd, kboot_ddd::err_infra(\"tx_begin\", \"failed starting tx\"); }\n",
        "    let cerr = kboot_orm::tx_guard_commit(tx);\n",
        "    if !cerr.is_ok() { return cmd, cerr; }\n",
        "    return cmd, kboot_ddd::ok_err();\n",
        "}\n\n",
        "@kboot_ddd::QueryHandler(\"workspaces.list\")\n",
        "async fn kboot_queries::ask<Ctx>(ctx: const Ctx&, q: workspaces::ListWorkspacesQuery) -> u8[>..], kboot_ddd::DomainError {\n",
        "    let _ = ctx; let _ = q;\n",
        "    var out: u8[>..] = [];\n",
        "    out.append(\"{\\\"data\\\":[]}\");\n",
        "    return out, kboot_ddd::ok_err();\n",
        "}\n");
    if !write_file(str(dir, "/application/workspaces_cqrs.k"), cqrs_code[..]) { return false; }

    var main_code: u8[>..] = [];
    format(main_code,
        "// ", app_name, " — KBoot Declarative Decorator Application Entry Point\n",
        "import std;\n",
        "import kboot;\n",
        "import kboot_config;\n",
        "import kboot_http;\n",
        "import kboot_orm;\n",
        "import application.workspaces_cqrs;\n",
        "import interfaces.workspaces;\n\n",
        "struct AppCtx { db: kboot_orm::Db }\n\n",
        "@kboot_http::AuthGuard\n",
        "async fn kboot_middleware::allow_dev(ctx: const AppCtx&, req: kboot_http::Request&, resp: kboot_http::Response&, role: const u8[:]) -> bool {\n",
        "    let _ = ctx; let _ = req; let _ = resp; let _ = role;\n",
        "    return true;\n",
        "}\n\n",
        "fn main() {\n",
        "    var cfg = kboot_config::Config { .. };\n",
        "    let _ = cfg.load_dotenv_file(\".env\", false);\n",
        "    var app = kboot::configure(\"", app_name, "\", \"0.1.0\");\n",
        "    let _ = app.apply_config(cfg);\n",
        "    using var db = kboot_orm::db_open_using(app.db_path[..]);\n",
        "    if db.handle == 0 { exit(1); }\n",
        "    let _ = kboot::bootstrap_app(db);\n",
        "    let ctx = AppCtx { db: db };\n",
        "    exit(kboot::serve_app(app, db, ctx).join());\n",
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
    if idx >= t.len || t.len - idx > 11 { return fallback; }
    while idx < t.len {
        let ch = t[idx];
        if ch < '0' || ch > '9' { return fallback; }
        v = v * 10 + (ch - '0');
        if (!neg && v > 2147483647) || (neg && v > 2147483648) { return fallback; }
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

fn resolve_if_rel(out: u8[>..]&) -> bool {
    if out.len == 0 { return false; }
    if out[0] == '/' { return true; }
    var base: u8[>..] = [];
    if !cwd(base) || base.len == 0 { return true; }
    var abs: u8[>..] = [];
    format(abs, base[..], "/", out[..]);
    out.clear();
    out.append(abs[..]);
    return true;
}

fn find_k_bin(out: u8[>..]&) -> bool {
    out.clear();
    if env("K_BIN", out) && out.len > 0 && file_exists(out[..]) { return resolve_if_rel(out); }
    out.clear();
    if env("K", out) && out.len > 0 && file_exists(out[..]) { return resolve_if_rel(out); }
    out.clear();

    if find_in_path("k", out) { return resolve_if_rel(out); }
    var home: u8[>..] = [];
    if env("HOME", home) && home.len > 0 {
        let lh = str(home[..], "/.local/bin/k");
        if file_exists(lh) { out.append(lh); return resolve_if_rel(out); }
    }
    return false;
}

fn find_kpm_bin(out: u8[>..]&) -> bool {
    out.clear();
    if env("KPM_BIN", out) && out.len > 0 && file_exists(out[..]) { return resolve_if_rel(out); }
    out.clear();
    var rdir: u8[>..] = [];
    if resource_dir(rdir) {
        let c0 = str(rdir[..], "kpm-prefix/bin/kpm");
        if file_exists(c0) { out.append(c0); return resolve_if_rel(out); }
        let c1 = str(rdir[..], "kpm");
        if file_exists(c1) { out.append(c1); return resolve_if_rel(out); }
    }
    if find_in_path("kpm", out) { return resolve_if_rel(out); }
    if file_exists("build/kpm-prefix/bin/kpm") { out.append("build/kpm-prefix/bin/kpm"); return resolve_if_rel(out); }
    if file_exists("../build/kpm-prefix/bin/kpm") { out.append("../build/kpm-prefix/bin/kpm"); return resolve_if_rel(out); }
    if file_exists("../../build/kpm-prefix/bin/kpm") { out.append("../../build/kpm-prefix/bin/kpm"); return resolve_if_rel(out); }
    var home: u8[>..] = [];
    if env("HOME", home) && home.len > 0 {
        let lh = str(home[..], "/.local/bin/kpm");
        if file_exists(lh) { out.append(lh); return resolve_if_rel(out); }
    }
    return false;
}

fn cli_has_nul_or_cr(s: const u8[:]) -> bool {
    for c in s { if c == 0 || c == '\r' || c == '\n' { return true; } }
    return false;
}

fn is_valid_host(h: const u8[:]) -> bool {
    if h.len == 0 || h.len > 63 { return false; }
    for hc in h { if hc <= 32 || hc == 127 || hc == '"' || hc == '\'' { return false; } }
    return true;
}

// Strip any embedded NUL bytes inside argv_push so untrusted values can never split into extra CLI flags!
fn argv_push(argv: u8[>..]&, s: const u8[:]) {
    for c in s {
        if c != 0 { argv.push(c); }
    }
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
fn is_valid_service_name(name: const u8[:]) -> bool {
    if name.len == 0 || name.len > 63 || name[0] == '-' { return false; }
    for c in name {
        let ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                 (c >= '0' && c <= '9') || c == '_' || c == '-';
        if !ok { return false; }
    }
    return true;
}

fn strip_inline_comment_unquoted(s: const u8[:]) -> const u8[:] {
    let t = trim(s);
    var quote: u8 = 0;
    var i: i64 = 0;
    while i < t.len {
        let c = t[i];
        if quote != 0 {
            if c == '\\' && i + 1 < t.len {
                i += 2;
                continue;
            }
            if c == quote { quote = 0; }
            i += 1;
            continue;
        }
        if c == '"' || c == '\'' {
            quote = c;
            i += 1;
            continue;
        }
        if c == '#' { return trim(t[..i]); }
        if c == '/' && i + 1 < t.len && t[i + 1] == '/' { return trim(t[..i]); }
        i += 1;
    }
    return t;
}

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
                if !is_valid_service_name(sname) { return false; }
                for si in specs.len {
                    if specs[si].name[..] == sname { return false; }
                }
                cur = DevServiceSpec { name: kboot_ddd::clip(sname, 63), .. };
                env_buf.clear();
                in_svc = true;
            }
            continue;
        }

        if strip_inline_comment_unquoted(line) == "}" {
            if cur.entry.len == 0 && cur.cmd.len == 0 { return false; }
            if cur.port <= 0 || cur.port > 65535 { return false; }
            if cur.numprocs < 1 || cur.numprocs > 256 || (cur.port as i64) + cur.numprocs - 1 > 65535 {
                return false;
            }
            if env_buf.len > 511 { return false; }
            cur.env_lines = kboot_ddd::clip(env_buf[..], 511);
            specs.push(cur);
            in_svc = false;
            continue;
        }

        let eq = find(line, "=");
        if eq <= 0 { continue; }
        let k = trim(line[..eq]);
        let raw_v = strip_inline_comment_unquoted(line[eq + 1..]);
        let v = unquote_kcl(raw_v);
        if cli_has_nul_or_cr(v) { return false; }

        if k == "entry" {
            if v.len > 0 && v[0] == '-' { return false; }
            cur.entry = kboot_ddd::clip(v, 255);
        }
        else if k == "cmd" { cur.cmd = kboot_ddd::clip(v, 255); }
        else if k == "cwd" { cur.cwd = kboot_ddd::clip(v, 255); }
        else if k == "depends" {
            if v.len > 0 && !is_valid_service_name(v) { return false; }
            cur.depends = kboot_ddd::clip(v, 63);
        }
        else if k == "host" {
            if !is_valid_host(v) { return false; }
            cur.host = kboot_ddd::clip(v, 63);
        }
        else if k == "port" {
            let pv = parse_i32_dec(v, -1);
            if pv <= 0 || pv > 65535 { return false; }
            cur.port = pv;
        }
        else if k == "numprocs" || k == "workers" {
            let n = parse_i32_dec(v, -1);
            if n < 1 || n > 256 { return false; }
            cur.numprocs = n;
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
            if cli_has_nul_or_cr(v) { continue; }
            if k == "name" && name_out.len == 0 && v.len > 0 && is_valid_service_name(v) { name_out.append(v); }
            if k == "entry" && entry_out.len == 0 && v.len > 0 && v[0] != '-' { entry_out.append(v); }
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

    while qpos < queue.len && visited_dirs < 4096 {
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
            let kind = stat_kind(full[..], false);
            if kind == 3 { continue; } // Skip symlinks to prevent traversal cycles
            if kind == 2 {
                if !is_ignored_dir(name) {
                    queue.append(full[..]);
                    queue.push('\n');
                }
            } else if kind == 1 && is_watched_file(name) {
                fnv1a_mix(h, full[..]);
                fnv1a_mix_i64(h, stat_size(full[..], false));
                fnv1a_mix_i64(h, stat_mtime(full[..], false));
                count += 1;
            }
        }
    }
    if qpos < queue.len {
        write_stderr("[kboot dev] WARN: watch directory limit (4096) reached; some subdirectories not watched.\n");
    }
    return h, count;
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

    if opts.entry_override.len > 0 && (opts.entry_override[0] == '-' || cli_has_nul_or_cr(opts.entry_override[..])) {
        write_stderr("[kboot dev] ERROR: invalid --entry value\n");
        return false;
    }
    if opts.host_override.len > 0 && !is_valid_host(opts.host_override[..]) {
        write_stderr("[kboot dev] ERROR: invalid --host value\n");
        return false;
    }
    if opts.port_override != 0 && (opts.port_override < 1 || opts.port_override > 65535) {
        write_stderr("[kboot dev] ERROR: --port must be in 1..65535\n");
        return false;
    }
    if opts.workers_override != 0 && (opts.workers_override < 1 || opts.workers_override > 256) {
        write_stderr("[kboot dev] ERROR: --workers must be in 1..256\n");
        return false;
    }
    if opts.proxy_port != 0 && (opts.proxy_port < 1 || opts.proxy_port > 65535) {
        write_stderr("[kboot dev] ERROR: --proxy port must be in 1..65535\n");
        return false;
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
            if (specs[0].port as i64) + specs[0].numprocs - 1 > 65535 {
                write_stderr("[kboot dev] ERROR: port + workers exceeds 65535\n");
                return false;
            }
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
    let eff_port = if opts.port_override > 0 { opts.port_override } else { 8000 };
    let eff_workers = if opts.workers_override > 0 { opts.workers_override } else { 1 };
    if (eff_port as i64) + eff_workers - 1 > 65535 {
        write_stderr("[kboot dev] ERROR: port + workers exceeds 65535\n");
        return false;
    }
    let svc = DevServiceSpec {
        name: kboot_ddd::clip(dname[..], 63),
        entry: if opts.entry_override.len > 0 { opts.entry_override } else { kboot_ddd::clip(dentry[..], 255) },
        host: if opts.host_override.len > 0 { opts.host_override } else { "127.0.0.1" },
        port: eff_port,
        numprocs: eff_workers,
        ..
    };
    specs.push(svc);
    return true;
}

fn resolve_abs_project_dir(rel_dir: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if realpath(rel_dir, out) { return true; }
    if rel_dir.len > 0 && rel_dir != "." { return false; }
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
    var rel = svc.cwd[..];
    while starts_with(rel, "./") { rel = rel[2..]; }
    while rel.len > 1 && rel[rel.len - 1] == '/' { rel = rel[..rel.len - 1]; }
    if rel.len > 0 && rel != "." {
        if rel[0] == '/' { out.append(rel); }
        else { format(out, abs_proj, "/", rel); }
    } else {
        out.append(abs_proj);
    }
}

fn service_entry_abs(abs_proj: const u8[:], svc: const DevServiceSpec&, out: u8[>..]&) {
    out.clear();
    if svc.entry.len == 0 { return; }
    var rel = svc.entry[..];
    while starts_with(rel, "./") { rel = rel[2..]; }
    if rel.len == 0 { return; }
    var sdir: u8[>..] = [];
    service_abs_dir(abs_proj, svc, sdir);
    if rel[0] == '/' { out.append(rel); }
    else { format(out, sdir[..], "/", rel); }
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

    while qpos < queue.len && visited_dirs < 4096 {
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
            let kind = stat_kind(full[..], false);
            if kind == 3 { continue; } // Skip symlinks to prevent traversal cycles
            if kind == 2 {
                if !is_ignored_dir(name) {
                    queue.append(full[..]);
                    queue.push('\n');
                }
            } else if kind == 1 && is_watched_file(name) {
                if name == "kboot.dev.kcl" { continue; }
                count += 1;
                if !is_any_service_entry(full[..], abs_proj, specs) {
                    fnv1a_mix(h, full[..]);
                    fnv1a_mix_i64(h, stat_size(full[..], false));
                    fnv1a_mix_i64(h, stat_mtime(full[..], false));
                }
            }
        }
    }
    if qpos < queue.len {
        write_stderr("[kboot dev] WARN: watch directory limit (4096) reached; some subdirectories not watched.\n");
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
           "sh \"$tmp/install.sh\" --prefix \"$1\"");
    var argv: u8[>..] = [];
    argv_push(argv, "/bin/sh");
    argv_push(argv, "-c");
    argv_push(argv, cmd[..]);
    argv_push(argv, "_");
    argv_push(argv, prefix[..]);
    argv_finish(argv);
    return run_cmd_inherit(argv[..], "");
}

struct LogCursor {
    name: u8[..127] = "",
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
        if wname.len > 127 || !log_file_matches_filter(wname, filter) { continue; }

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
            cursors.push(LogCursor { name: kboot_ddd::clip(wname, 127), fd: fd, offset: 0 });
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
        if cursors[idx].fd == 0 || sz < cursors[idx].offset {
            // Log file rotated/truncated or prior open transiently failed: reopen cleanly from byte 0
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
    // Prune stale cursors whose log files were removed so file descriptors never leak
    var ci: i64 = 0;
    while ci < cursors.len {
        var check_p: u8[>..] = [];
        format(check_p, logs_dir, "/", cursors[ci].name[..], ".log");
        if !file_exists(check_p[..]) {
            if cursors[ci].fd != 0 { os_reader::close(cursors[ci].fd); }
            swap_remove(cursors, ci);
        } else {
            ci += 1;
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

fn proxy_csv_contains_fold(csv: const u8[:], name: const u8[:]) -> bool {
    var pos: i64 = 0;
    while pos <= csv.len {
        let comma = find(csv[pos..], ",");
        let end = if comma < 0 { csv.len } else { pos + comma };
        let tok = proxy_trim_ows(csv[pos..end]);
        if tok.len > 0 && ascii_lower_eq(tok, name) { return true; }
        if comma < 0 { break; }
        pos = end + 1;
    }
    return false;
}

// Parse HTTP/1.1 headers and strip hop-by-hop headers (Connection + listed tokens, Keep-Alive, Proxy-Connection, TE, Upgrade, Expect).
fn prepare_proxy_request(raw: const u8[:], header_end: i64, out: u8[>..]&) {
    out.clear();
    let head = raw[..header_end - 4]; // exclude final \r\n\r\n
    // First pass: collect custom header names listed in Connection: ...
    var conn_tokens: u8[>..] = [];
    var scan: i64 = 0;
    var first_scan = true;
    while scan < head.len {
        let crlf = find(head[scan..], "\r\n");
        let end = if crlf < 0 { head.len } else { scan + crlf };
        let line = head[scan..end];
        scan = if crlf < 0 { head.len } else { end + 2 };
        if first_scan { first_scan = false; continue; }
        let col = find(line, ":");
        if col > 0 && ascii_lower_eq(proxy_trim_ows(line[..col]), "connection") {
            if conn_tokens.len > 0 { conn_tokens.push(','); }
            conn_tokens.append(line[col + 1..]);
        }
    }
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
        if col > 0 {
            let hk = proxy_trim_ows(line[..col]);
            let protected = ascii_lower_eq(hk, "host") || ascii_lower_eq(hk, "content-length") || ascii_lower_eq(hk, "transfer-encoding");
            if ascii_lower_eq(hk, "connection") || ascii_lower_eq(hk, "keep-alive") ||
               ascii_lower_eq(hk, "proxy-connection") || ascii_lower_eq(hk, "te") ||
               ascii_lower_eq(hk, "upgrade") || ascii_lower_eq(hk, "expect") ||
               (!protected && conn_tokens.len > 0 && proxy_csv_contains_fold(conn_tokens[..], hk)) {
                continue;
            }
        }
        out.append(line);
        out.append("\r\n");
    }
    out.append("Connection: close\r\n\r\n");
    if raw.len > header_end {
        out.append(raw[header_end..]);
    }
}

fn proxy_hex_digit(c: u8) -> i64 {
    if c >= '0' && c <= '9' { return (c - '0') as i64; }
    if c >= 'a' && c <= 'f' { return (c - 'a' + 10) as i64; }
    if c >= 'A' && c <= 'F' { return (c - 'A' + 10) as i64; }
    return -1;
}

fn proxy_is_tchar(c: u8) -> bool {
    if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') { return true; }
    return c == '!' || c == '#' || c == '$' || c == '%' || c == '&' || c == '\'' ||
           c == '*' || c == '+' || c == '-' || c == '.' || c == '^' || c == '_' ||
           c == '`' || c == '|' || c == '~';
}

fn proxy_trim_ows(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t') { a += 1; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t') { b -= 1; }
    return s[a..b];
}

// Strict HTTP/1.1 framing extraction:
// Returns >=0 on valid Content-Length, -2 on valid `Transfer-Encoding: chunked` (no CL),
// -1 on malformed request line, duplicate Host, invalid/duplicate CL, CL+TE smuggling, non-tchar header names, or unsupported TE.
fn extract_content_length_strict(head: const u8[:]) -> i64 {
    if head.len == 0 { return -1; }
    var pos: i64 = 0;
    let first_crlf = find(head, "\r\n");
    let req_line = if first_crlf < 0 { head } else { head[..first_crlf] };
    if req_line.len < 12 { return -1; }
    for rc in req_line {
        if rc == '\r' || rc == '\n' || rc == 0 { return -1; }
    }
    let sp1 = find(req_line, " ");
    if sp1 <= 0 { return -1; }
    for mi in sp1 { if !proxy_is_tchar(req_line[mi]) { return -1; } }
    let r1 = req_line[sp1 + 1..];
    let sp2 = find(r1, " ");
    if sp2 <= 0 { return -1; }
    let ver = r1[sp2 + 1..];
    if ver != "HTTP/1.1" && ver != "HTTP/1.0" { return -1; }
    pos = if first_crlf < 0 { head.len } else { first_crlf + 2 };

    var host_cnt: i32 = 0;
    var has_cl = false;
    var has_te = false;
    var te_chunked = false;
    var cl_val: i64 = 0;
    while pos < head.len {
        let crlf = find(head[pos..], "\r\n");
        let end = if crlf < 0 { head.len } else { pos + crlf };
        let line = head[pos..end];
        pos = if crlf < 0 { head.len } else { end + 2 };
        var col: i64 = -1;
        for li in line.len {
            let lc = line[li];
            if lc == '\r' || lc == '\n' || lc == 0 { return -1; }
            if col < 0 {
                if lc == ':' { col = li; }
                else if !proxy_is_tchar(lc) { return -1; }
            }
        }
        if col <= 0 { return -1; }
        let name = line[..col];
        if ascii_lower_eq(name, "host") {
            host_cnt += 1;
            if host_cnt > 1 { return -1; }
            continue;
        }
        if ascii_lower_eq(name, "transfer-encoding") {
            if has_te { return -1; }
            has_te = true;
            te_chunked = ascii_lower_eq(proxy_trim_ows(line[col + 1..]), "chunked");
            if !te_chunked { return -1; }
            continue;
        }
        if ascii_lower_eq(name, "content-length") {
            if has_cl { return -1; }
            let v_str = proxy_trim_ows(line[col + 1..]);
            if v_str.len == 0 || v_str.len > 15 { return -1; }
            for ch in v_str { if ch < '0' || ch > '9' { return -1; } }
            let v, ok = parse_int(v_str, 10);
            if !ok || v < 0 { return -1; }
            has_cl = true;
            cl_val = v;
        }
    }
    if ver == "HTTP/1.1" && host_cnt != 1 { return -1; }
    if has_te && has_cl { return -1; }
    if has_te { return -2; }
    return cl_val;
}

// Validate & locate the end of an HTTP/1.1 chunked body (`raw` starts after `\r\n\r\n`).
// Returns >0 exact chunked wire length, 0 if incomplete, -1 if malformed, -2 if > max_bytes.
fn proxy_chunked_wire_end(raw: const u8[:], max_bytes: i64) -> i64 {
    var pos: i64 = 0;
    var total_payload: i64 = 0;
    loop {
        if pos >= raw.len { return 0; }
        let crlf = find(raw[pos..], "\r\n");
        if crlf < 0 { return if raw.len - pos > 1024 { -1 } else { 0 }; }
        let full_line = raw[pos..pos + crlf];
        for lc in full_line {
            if lc == '\r' || lc == '\n' || lc == 0 { return -1; }
        }
        if full_line.len == 0 || full_line[0] == ' ' || full_line[0] == '\t' { return -1; }
        var sz_line = full_line;
        let semi = find(sz_line, ";");
        if semi >= 0 { sz_line = sz_line[..semi]; }
        var sz_end = sz_line.len;
        while sz_end > 0 && (sz_line[sz_end - 1] == ' ' || sz_line[sz_end - 1] == '\t') { sz_end -= 1; }
        let hex_s = sz_line[..sz_end];
        if hex_s.len == 0 || hex_s.len > 15 { return -1; }
        var sz: i64 = 0;
        for ch in hex_s {
            let d = proxy_hex_digit(ch);
            if d < 0 { return -1; }
            sz = (sz << 4) | d;
        }
        pos = pos + crlf + 2;
        if sz == 0 {
            var t_cnt: i32 = 0;
            loop {
                if pos + 2 > raw.len { return 0; }
                if raw[pos] == '\r' && raw[pos + 1] == '\n' { return pos + 2; }
                t_cnt += 1;
                if t_cnt > 32 { return -1; }
                let te = find(raw[pos..], "\r\n");
                if te < 0 { return if raw.len - pos > 8192 { -1 } else { 0 }; }
                let tline = raw[pos..pos + te];
                var tcol: i64 = -1;
                for ti in tline.len {
                    let tc = tline[ti];
                    if tc == '\r' || tc == '\n' || tc == 0 { return -1; }
                    if tcol < 0 {
                        if tc == ':' { tcol = ti; }
                        else if !proxy_is_tchar(tc) { return -1; }
                    }
                }
                if tcol <= 0 { return -1; }
                pos = pos + te + 2;
            }
        }
        if sz > max_bytes - total_payload { return -2; }
        if sz > raw.len - pos || raw.len - pos - sz < 2 { return 0; }
        if raw[pos + sz] != '\r' || raw[pos + sz + 1] != '\n' { return -1; }
        total_payload += sz;
        pos = pos + sz + 2;
    }
    return -1;
}

fn extract_content_length(head: const u8[:]) -> i64 {
    let v = extract_content_length_strict(head);
    return if v > 0 { v } else { 0 };
}

// Forward one client HTTP/1.1 connection to a live worker via Round-Robin with failover.
fn proxy_serve_client(client_sock: i64, svc: const DevServiceSpec&, rr_cursor: i64&) {
    using var cs = CliSocket { fd: client_sock };
    let _ = net::set_timeout(cs.fd, 1500, 1500);

    let t0 = kboot_ddd::now_ms();
    var raw: u8[>..] = [];
    var hdr_end: i64 = -1;
    while raw.len < 65536 {
        if kboot_ddd::now_ms() - t0 > 5000 { break; }
        let n = net::read(client_sock, raw, 8192);
        if n <= 0 { break; }
        let sep = find(raw[..], "\r\n\r\n");
        if sep >= 0 { hdr_end = sep + 4; break; }
    }
    if hdr_end <= 4 {
        let _ = net::write_all(client_sock,
            "HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: 23\r\nConnection: close\r\n\r\n{\"error\":\"bad_request\"}");
        return;
    }

    let clen = extract_content_length_strict(raw[..hdr_end - 4]);
    if clen == -1 {
        let _ = net::write_all(client_sock,
            "HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: 23\r\nConnection: close\r\n\r\n{\"error\":\"bad_request\"}");
        return;
    }
    var want_total: i64 = hdr_end;
    // Reply 100 Continue if client sent Expect: 100-continue before waiting on request body
    var expect_100 = false;
    var epos: i64 = 0;
    let head_s = raw[..hdr_end - 4];
    while epos < head_s.len {
        let ecrlf = find(head_s[epos..], "\r\n");
        let eend = if ecrlf < 0 { head_s.len } else { epos + ecrlf };
        let eline = head_s[epos..eend];
        epos = if ecrlf < 0 { head_s.len } else { eend + 2 };
        let ecol = find(eline, ":");
        if ecol > 0 && ascii_lower_eq(proxy_trim_ows(eline[..ecol]), "expect") &&
           ascii_lower_eq(proxy_trim_ows(eline[ecol + 1..]), "100-continue") {
            expect_100 = true;
        }
    }
    if clen == -2 {
        if expect_100 && raw.len == hdr_end {
            let _ = net::write_all(client_sock, "HTTP/1.1 100 Continue\r\n\r\n");
        }
        // Chunked request body framing (up to 1MB)
        loop {
            let cend = proxy_chunked_wire_end(raw[hdr_end..], 1048576);
            if cend > 0 { want_total = hdr_end + cend; break; }
            if cend == -2 || raw.len > hdr_end + 1114112 {
                let _ = net::write_all(client_sock,
                    "HTTP/1.1 413 Payload Too Large\r\nContent-Type: application/json\r\nContent-Length: 29\r\nConnection: close\r\n\r\n{\"error\":\"payload_too_large\"}");
                return;
            }
            if cend == -1 {
                let _ = net::write_all(client_sock,
                    "HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: 23\r\nConnection: close\r\n\r\n{\"error\":\"bad_request\"}");
                return;
            }
            if kboot_ddd::now_ms() - t0 > 5000 {
                let _ = net::write_all(client_sock,
                    "HTTP/1.1 408 Request Timeout\r\nContent-Type: application/json\r\nContent-Length: 27\r\nConnection: close\r\n\r\n{\"error\":\"request_timeout\"}");
                return;
            }
            let n = net::read(client_sock, raw, 16384);
            if n <= 0 {
                let _ = net::write_all(client_sock,
                    "HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: 26\r\nConnection: close\r\n\r\n{\"error\":\"truncated_body\"}");
                return;
            }
        }
    } else {
        if clen > 1048576 {
            let _ = net::write_all(client_sock,
                "HTTP/1.1 413 Payload Too Large\r\nContent-Type: application/json\r\nContent-Length: 29\r\nConnection: close\r\n\r\n{\"error\":\"payload_too_large\"}");
            return;
        }
        want_total = hdr_end + clen;
        if expect_100 && raw.len < want_total {
            let _ = net::write_all(client_sock, "HTTP/1.1 100 Continue\r\n\r\n");
        }
        while raw.len < want_total {
            if kboot_ddd::now_ms() - t0 > 5000 { break; }
            let n = net::read(client_sock, raw, 16384);
            if n <= 0 { break; }
        }
        if raw.len < want_total {
            let _ = net::write_all(client_sock,
                "HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: 26\r\nConnection: close\r\n\r\n{\"error\":\"truncated_body\"}");
            return;
        }
    }

    // Only allowlist strictly safe read-only HTTP methods for post-write retries
    let safe_retry = starts_with(raw[..], "GET ") || starts_with(raw[..], "HEAD ") || starts_with(raw[..], "OPTIONS ");
    let non_idemp = !safe_retry;
    var fwd: u8[>..] = [];
    prepare_proxy_request(raw[..want_total], hdr_end, fwd);

    let host = if svc.host.len == 0 || svc.host[..] == "0.0.0.0" { "127.0.0.1" } else { svc.host[..] };
    let np = if svc.numprocs > 0 { svc.numprocs } else { 1 };
    let start_idx = (rr_cursor & 0x7FFFFFFFFFFFFFFF) % np;
    rr_cursor += 1;

    for attempt in np {
        let port = svc.port + (((start_idx + attempt) % np) as! i32);
        using var us = CliSocket { fd: net::connect_tcp(host, port, 500) };
        if us.fd <= 0 { continue; }
        let _ = net::set_timeout(us.fd, 5000, 5000);
        if !net::write_all(us.fd, fwd[..]) {
            if non_idemp { break; }
            continue;
        }
        var chunk: u8[>..] = [];
        var got_bytes: i64 = 0;
        loop {
            chunk.clear();
            let n = net::read(us.fd, chunk, 16384);
            if n <= 0 { break; }
            got_bytes += n;
            if !net::write_all(client_sock, chunk[..]) { break; }
        }
        if got_bytes > 0 { return; }
        // Request bytes were already transmitted to upstream; never replay non-idempotent mutations!
        if non_idemp { break; }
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
    return -1;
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

    // Validate depends references BEFORE shutting down the previous running kpm cluster
    for i in specs.len {
        if specs[i].depends.len > 0 {
            var dep_found = false;
            for j in specs.len {
                if specs[j].name[..] == specs[i].depends[..] && j != i { dep_found = true; break; }
            }
            if !dep_found {
                var ed: u8[>..] = [];
                format(ed, "[kboot dev] ERROR: service `", specs[i].name[..], "` depends on unknown service `", specs[i].depends[..], "`\n");
                write_stderr(ed[..]);
                return false;
            }
        }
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
        let pidx = find_proxy_service_idx(specs, opts.proxy_service[..]);
        if pidx < 0 {
            var ep: u8[>..] = [];
            format(ep, "[kboot dev] WARN: unknown --proxy-service `", opts.proxy_service[..], "`\n");
            write_stderr(ep[..]);
        } else {
            proxy_listener = net::listen_tcp("127.0.0.1", opts.proxy_port);
            if proxy_listener > 0 {
                var pm: u8[>..] = [];
                format(pm, "[kboot dev] Dev load-balancer proxy listening on http://127.0.0.1:", opts.proxy_port,
                       " -> `", specs[pidx].name[..], "` (", specs[pidx].numprocs, " worker(s), Round-Robin failover)\n");
                write_stdout(pm[..]);
            } else {
                write_stderr("[kboot dev] WARN: failed to bind --proxy port\n");
            }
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
                if served < 32 && !is_cancelled() {
                    cli = net::accept(proxy_listener, 0);
                } else {
                    cli = -1;
                }
            }
            if cli > 0 { net::close(cli); }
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
    if target.len > 0 && target != "all" && !is_valid_service_name(target) {
        write_stderr("[kboot dev] ERROR: invalid service target name.\n");
        return 2;
    }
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

// ---------------------------------------------------------------------------
// Kense OS Workspace Auditor (`kboot audit`) & KAct/KFiK Manifest Exporters
// ---------------------------------------------------------------------------

fn audit_has_import(text: const u8[:], mod_name: const u8[:]) -> bool {
    var needle1: u8[>..] = [];
    format(needle1, "import ", mod_name, ";");
    var needle2: u8[>..] = [];
    format(needle2, "import ", mod_name, " ");
    var pos: i64 = 0;
    while pos < text.len {
        let nl = find(text[pos..], "\n");
        let end = if nl < 0 { text.len } else { pos + nl };
        let line = trim(text[pos..end]);
        pos = if nl < 0 { text.len } else { end + 1 };
        if line.len == 0 || starts_with(line, "//") { continue; }
        if starts_with(line, needle1[..]) || starts_with(line, needle2[..]) {
            return true;
        }
    }
    return false;
}

// Static CQRS thin-controller check: flags any `kboot_routes::*` handler body directly touching `ctx.db` or `kboot_orm::`.
fn audit_route_touches_db(src: const u8[:]) -> bool {
    var pos: i64 = 0;
    while pos < src.len {
        let idx = find(src[pos..], "kboot_routes::");
        if idx < 0 { break; }
        let start = pos + idx;
        let ob = find(src[start..], "{");
        if ob < 0 { break; }
        var depth: i64 = 0;
        var i = start + ob;
        while i < src.len {
            let c = src[i];
            if c == '{' { depth += 1; }
            else if c == '}' {
                depth -= 1;
                if depth == 0 {
                    let body = src[start + ob..i + 1];
                    if find(body, "ctx.db") >= 0 || find(body, "kboot_orm::") >= 0 {
                        return true;
                    }
                    pos = i + 1;
                    break;
                }
            }
            i += 1;
        }
        if i >= src.len { break; }
    }
    return false;
}

fn audit_is_skipped_dir(name: const u8[:]) -> bool {
    return is_ignored_dir(name) || name == "benchmarks" || name == "docs" || name == "specs" || name == ".github";
}

fn audit_is_lowercase_logical_decorator(dec_leaf: const u8[:]) -> bool {
    return dec_leaf == "Command" || dec_leaf == "CommandHandler" || dec_leaf == "CommandHandlerSync" ||
           dec_leaf == "Query" || dec_leaf == "QueryHandler" || dec_leaf == "QueryHandlerSync" ||
           dec_leaf == "EventListener" || dec_leaf == "EventListenerSync" || dec_leaf == "DomainEventMeta" ||
           dec_leaf == "WorkflowDef" || dec_leaf == "WorkflowDefSync" ||
           dec_leaf == "HealthCheck" || dec_leaf == "HealthCheckSync" ||
           dec_leaf == "Job" || dec_leaf == "JobSync" ||
           dec_leaf == "BoundedContext" || dec_leaf == "Table" || dec_leaf == "Service";
}

// Check industry-standard naming conventions in K source:
//   - Logical decorator IDs (`@Command`, `@Query`, `@EventListener`, `@WorkflowDef`, `@HealthCheck`, `@Job`, `@Table`, `@Service`, ...) must be lowercase (`dotted.snake_case` / `snake_case` / `kebab-case`, no `A-Z`)
//   - Function leaf names must start with lowercase (`snake_case`)
//   - Struct leaf names must start with uppercase (`PascalCase`)
fn audit_check_naming(src: const u8[:], detail_out: u8[>..]&) -> bool {
    detail_out.clear();
    var pos: i64 = 0;
    while pos < src.len {
        let nl = find(src[pos..], "\n");
        let end = if nl < 0 { src.len } else { pos + nl };
        let line = trim(src[pos..end]);
        pos = if nl < 0 { src.len } else { end + 1 };
        if line.len == 0 || starts_with(line, "//") { continue; }

        if line[0] == '@' {
            let lp = find(line, "(");
            if lp > 1 && lp + 2 < line.len && line[lp + 1] == '"' {
                var name_part = line[1..lp];
                let col = find(name_part, "::");
                if col >= 0 { name_part = name_part[col + 2..]; }
                if audit_is_lowercase_logical_decorator(name_part) {
                    let rest = line[lp + 2..];
                    let q2 = find(rest, "\"");
                    if q2 > 0 {
                        let arg = rest[..q2];
                        for i in 0..arg.len {
                            if arg[i] >= 'A' && arg[i] <= 'Z' {
                                format(detail_out, "@", name_part, "(\"", arg, "\") must use lowercase dotted/snake naming");
                                return false;
                            }
                        }
                    }
                }
            }
        } else if starts_with(line, "fn ") || starts_with(line, "async fn ") {
            let after = if starts_with(line, "async fn ") { line[9..] } else { line[3..] };
            var end_id = after.len;
            let p1 = find(after, "("); if p1 >= 0 && p1 < end_id { end_id = p1; }
            let p2 = find(after, "<"); if p2 >= 0 && p2 < end_id { end_id = p2; }
            var leaf = trim(after[..end_id]);
            let col = find(leaf, "::");
            if col >= 0 { leaf = leaf[col + 2..]; }
            if leaf.len > 0 && leaf[0] >= 'A' && leaf[0] <= 'Z' {
                format(detail_out, "fn ", leaf, " must use snake_case");
                return false;
            }
        } else if starts_with(line, "struct ") || starts_with(line, "root struct ") {
            let after = if starts_with(line, "root struct ") { line[12..] } else { line[7..] };
            var end_id = after.len;
            let p1 = find(after, "{"); if p1 >= 0 && p1 < end_id { end_id = p1; }
            let p2 = find(after, "<"); if p2 >= 0 && p2 < end_id { end_id = p2; }
            let p3 = find(after, " "); if p3 >= 0 && p3 < end_id { end_id = p3; }
            var leaf = trim(after[..end_id]);
            let col = find(leaf, "::");
            if col >= 0 { leaf = leaf[col + 2..]; }
            if leaf.len > 0 && leaf[0] >= 'a' && leaf[0] <= 'z' {
                format(detail_out, "struct ", leaf, " must use PascalCase");
                return false;
            }
        }
    }
    return true;
}

// Audit a KBoot / Kense OS repository against Pure-K, zero-vendor, lockfile, and 4-Layer DDD boundaries.
fn run_audit(root_dir: const u8[:], as_json: bool, out: u8[>..]&) -> bool {
    let base = if root_dir.len > 0 { root_dir } else { "." };
    var abs_root: u8[>..] = [];
    if !resolve_abs_project_dir(base, abs_root) {
        if as_json {
            out.append("{\"ok\":false,\"error\":\"invalid root directory\"}\n");
        } else {
            out.append("[kboot audit] ERROR: directory not found\n");
        }
        return false;
    }

    var queue: u8[..511][>..<] = [];
    queue.push(kboot_ddd::clip(abs_root[..], 511));
    var violations: u8[..255][>..<] = [];
    var files_scanned: i64 = 0;
    var k_files_scanned: i64 = 0;

    // Check top-level lockfile discipline
    var top_kcl: u8[>..] = [];
    format(top_kcl, abs_root[..], "/k.kcl");
    if file_exists(top_kcl[..]) {
        var top_lock: u8[>..] = [];
        format(top_lock, abs_root[..], "/k.lock");
        if !file_exists(top_lock[..]) {
            violations.push(kboot_ddd::clip("missing k.lock beside k.kcl (run `k lock`)", 255));
        }
        var kcl_txt: u8[>..] = [];
        if read_file(top_kcl[..], kcl_txt) {
            if find(kcl_txt[..], "\"vendor/") >= 0 || find(kcl_txt[..], "./vendor/") >= 0 {
                violations.push(kboot_ddd::clip("k.kcl references forbidden vendor/ path", 255));
            }
        }
    }

    var qi: i64 = 0;
    var entries: u8[>..] = [];
    while qi < queue.len && qi < 512 {
        let dir = queue[qi][..];
        qi += 1;
        entries.clear();
        if !list_dir(dir, entries) { continue; }
        var pos: i64 = 0;
        while pos < entries.len {
            let nl = find(entries[pos..], "\n");
            let end = if nl < 0 { entries.len } else { pos + nl };
            let name = entries[pos..end];
            pos = if nl < 0 { entries.len } else { end + 1 };
            if name.len == 0 || name == "." || name == ".." { continue; }
            var full: u8[>..] = [];
            format(full, dir, "/", name);
            let kind = stat_kind(full[..], false);
            if kind == 3 { continue; } // skip symlinks
            if kind == 2 {
                if name == "vendor" {
                    var msg: u8[>..] = [];
                    format(msg, "forbidden vendor/ directory: ", full[..]);
                    violations.push(kboot_ddd::clip(msg[..], 255));
                    continue;
                }
                if !audit_is_skipped_dir(name) && queue.len < 512 {
                    queue.push(kboot_ddd::clip(full[..], 511));
                }
                continue;
            }
            files_scanned += 1;
            let in_src_or_pkg = find(full[..], "/packages/") >= 0 || find(full[..], "/src/") >= 0;
            if in_src_or_pkg && (ends_with(name, ".c") || ends_with(name, ".h") || ends_with(name, ".cpp")) {
                var msg: u8[>..] = [];
                format(msg, "non-pure-K C/C++ source found: ", full[..]);
                violations.push(kboot_ddd::clip(msg[..], 255));
                continue;
            }
            if name == "k.kcl" {
                var ktxt: u8[>..] = [];
                if read_file(full[..], ktxt) &&
                   (find(ktxt[..], "\"vendor/") >= 0 || find(ktxt[..], "./vendor/") >= 0) {
                    var msg: u8[>..] = [];
                    format(msg, "k.kcl contains forbidden vendor/ dependency: ", full[..]);
                    violations.push(kboot_ddd::clip(msg[..], 255));
                }
                continue;
            }
            if ends_with(name, ".k") {
                k_files_scanned += 1;
                let in_domain = find(full[..], "/domain/") >= 0;
                let in_app = find(full[..], "/application/") >= 0;
                let in_iface = find(full[..], "/interfaces/") >= 0;
                let is_test_or_pkg = find(full[..], "/tests/") >= 0 || find(full[..], "/packages/") >= 0;
                if in_domain || in_app || in_iface || !is_test_or_pkg {
                    var src: u8[>..] = [];
                    if read_file(full[..], src) {
                        if in_domain {
                            if audit_has_import(src[..], "kboot_http") ||
                               audit_has_import(src[..], "kboot_orm") ||
                               audit_has_import(src[..], "kboot_realtime") ||
                               audit_has_import(src[..], "net") {
                                var msg: u8[>..] = [];
                                format(msg, "DDD domain/ layer imports forbidden I/O module: ", full[..]);
                                violations.push(kboot_ddd::clip(msg[..], 255));
                            }
                        } else if in_app {
                            if audit_has_import(src[..], "kboot_http") {
                                var msg: u8[>..] = [];
                                format(msg, "DDD application/ layer imports forbidden kboot_http: ", full[..]);
                                violations.push(kboot_ddd::clip(msg[..], 255));
                            }
                        } else if in_iface {
                            if audit_has_import(src[..], "kboot_orm") {
                                var msg: u8[>..] = [];
                                format(msg, "CQRS interfaces/ layer imports forbidden kboot_orm (use dispatch_command/dispatch_query): ", full[..]);
                                violations.push(kboot_ddd::clip(msg[..], 255));
                            }
                        }
                        if !is_test_or_pkg {
                            if audit_route_touches_db(src[..]) {
                                var msg: u8[>..] = [];
                                format(msg, "CQRS violation: kboot_routes::* directly accesses DB/ORM (dispatch @Command/@Query instead): ", full[..]);
                                violations.push(kboot_ddd::clip(msg[..], 255));
                            }
                            if find(src[..], "await yield_now();") >= 0 {
                                var msg: u8[>..] = [];
                                format(msg, "async hygiene violation: remove unnecessary await yield_now(); in ", full[..]);
                                violations.push(kboot_ddd::clip(msg[..], 255));
                            }
                            var naming_err: u8[>..] = [];
                            if !audit_check_naming(src[..], naming_err) {
                                var msg: u8[>..] = [];
                                format(msg, "naming violation (", naming_err[..], ") in ", full[..]);
                                violations.push(kboot_ddd::clip(msg[..], 255));
                            }
                        }
                    }
                }
            }
        }
    }

    let ok = violations.len == 0;
    if as_json {
        out.append("{\"ok\":");
        out.append(if ok { "true" } else { "false" });
        out.append(",\"files_scanned\":"); format(out, files_scanned);
        out.append(",\"k_files_scanned\":"); format(out, k_files_scanned);
        out.append(",\"violations\":[");
        for i in violations.len {
            if i > 0 { out.push(','); }
            json::format_string(out, violations[i][..]);
        }
        out.append("]}\n");
    } else {
        if ok {
            format(out, "[kboot audit] PASS: ", k_files_scanned, " K files scanned (", files_scanned,
                   " total), 0 violations (Pure-K, zero-vendor, lockfile & 4-Layer DDD clean)\n");
        } else {
            format(out, "[kboot audit] FAIL: ", violations.len, " violation(s) found:\n");
            for i in violations.len {
                format(out, "  - ", violations[i][..], "\n");
            }
        }
    }
    return ok;
}

// Generate a Kense OS `kact.kcl` local_resource snippet for a KBoot service.
fn gen_kact_snippet(service_name: const u8[:], entry: const u8[:], port: i32, out: u8[>..]&) -> bool {
    if !kboot_ddd::tenant_id_valid(service_name) || port < 1 || port > 65535 { return false; }
    let eff_entry = if entry.len > 0 { entry } else { "main.k" };
    format(out,
        "local_resource \"", service_name, "\" {\n",
        "    cmd = \"k build ", eff_entry, " --locked --offline -O2 -o build/", service_name, "\"\n",
        "    serve_cmd = \"exec ./build/", service_name, " --port ", port, "\"\n",
        "    readiness_url = \"http://127.0.0.1:", port, "/health\"\n",
        "    deps = [\"", eff_entry, "\", \"k.kcl\", \"k.lock\"]\n",
        "    labels = [\"kboot\", \"backend\"]\n",
        "}\n"
    );
    return true;
}

// Generate a Kense OS `kfik` edge gateway ACL route snippet for a KBoot service.
fn gen_kfik_acl(service_name: const u8[:], prefix: const u8[:], port: i32, out: u8[>..]&) -> bool {
    if !kboot_ddd::tenant_id_valid(service_name) || prefix.len == 0 || prefix[0] != '/' || port < 1 || port > 65535 {
        return false;
    }
    format(out,
        "http_router \"", service_name, "\" {\n",
        "    rule = \"PathPrefix(`", prefix, "`)\"\n",
        "    entrypoints = [\"web\"]\n",
        "    service = \"", service_name, "\"\n",
        "}\n\n",
        "http_service \"", service_name, "\" {\n",
        "    servers = [\"http://127.0.0.1:", port, "\"]\n",
        "    health_check = \"/health\"\n",
        "}\n"
    );
    return true;
}

// Run versioned SQL migrations from `migrations_dir` against a SQLite/PostgreSQL DB with SHA-256 drift checks.
fn run_db_migrate(db_url: const u8[:], migrations_dir: const u8[:], dry_run: bool, out: u8[>..]&) -> bool {
    if db_url.len == 0 || migrations_dir.len == 0 {
        out.append("[kboot db:migrate] ERROR: --db and --dir are required\n");
        return false;
    }
    using var db = kboot_orm::db_open_using(db_url);
    if db.handle == 0 {
        out.append("[kboot db:migrate] ERROR opening DB\n");
        return false;
    }
    var applied: i64 = 0; var skipped: i64 = 0;
    let ok, err = kboot_orm::run_migration_dir(db, migrations_dir, dry_run, applied, skipped, out);
    if !ok || kboot_ddd::is_err(err) {
        format(out, "[kboot db:migrate] FAILED: ", err.message[..], "\n");
        return false;
    }
    format(out, "[kboot db:migrate] ", if dry_run { "DRY-RUN OK" } else { "OK" },
           ": ", applied, if dry_run { " pending, " } else { " applied, " }, skipped, " up-to-date\n");
    return true;
}

// Print JSON ledger of applied schema migrations for a database.
fn run_db_status(db_url: const u8[:], out: u8[>..]&) -> bool {
    if db_url.len == 0 {
        out.append("[kboot db:status] ERROR: --db is required\n");
        return false;
    }
    using var db = kboot_orm::db_open_using(db_url);
    if db.handle == 0 {
        out.append("[kboot db:status] ERROR opening DB\n");
        return false;
    }
    let _ = kboot_orm::init_framework_tables(db);
    var arr: u8[>..] = [];
    let cnt, err = kboot_orm::list_migrations_json(db, arr);
    if kboot_ddd::is_err(err) {
        format(out, "[kboot db:status] FAILED: ", err.message[..], "\n");
        return false;
    }
    format(out, "{\"applied_count\":", cnt, ",\"migrations\":", arr[..], "}\n");
    return true;
}

// Seal a Receipt Journal checkpoint and output its tamper-evident root SHA-256 JSON manifest.
fn run_db_seal(db_url: const u8[:], stream: const u8[:], checkpoint_id: const u8[:], out: u8[>..]&) -> bool {
    if db_url.len == 0 || stream.len == 0 || checkpoint_id.len == 0 {
        out.append("[kboot db:seal] ERROR: --db, --stream and --checkpoint are required\n");
        return false;
    }
    using var db = kboot_orm::db_open_using(db_url);
    if db.handle == 0 { out.append("[kboot db:seal] ERROR opening DB\n"); return false; }
    let _ = kboot_orm::init_journal_tables(db);
    var cnt: i64 = 0; var root_h: u8[>..] = [];
    let es = kboot_orm::journal_seal_checkpoint(db, stream, checkpoint_id, cnt, root_h);
    if kboot_ddd::is_err(es) { format(out, "[kboot db:seal] FAILED: ", es.message[..], "\n"); return false; }
    out.append("{\"checkpoint_id\":"); json::format_string(out, checkpoint_id);
    out.append(",\"stream\":"); json::format_string(out, stream);
    out.append(",\"receipt_count\":"); format(out, cnt);
    out.append(",\"root_hash\":"); json::format_string(out, root_h[..]);
    out.append("}\n");
    return true;
}

// Audit all child repositories in a multi-repo Kense workspace for banned `vendor/kboot-*` copies.
fn run_workspace_audit(root_dir: const u8[:], as_json: bool, out: u8[>..]&) -> bool {
    var abs_root: u8[>..] = [];
    if !resolve_abs_project_dir(root_dir, abs_root) {
        out.append("[kboot audit --workspace] ERROR: invalid root directory\n");
        return false;
    }
    var entries: u8[>..] = [];
    if !list_dir(abs_root[..], entries) { return false; }
    var scanned: i64 = 0;
    var violations: u8[..255][>..<] = [];
    var pos: i64 = 0;
    while pos < entries.len {
        let nl = find(entries[pos..], "\n");
        let end = if nl < 0 { entries.len } else { pos + nl };
        let name = trim(entries[pos..end]);
        if name.len > 0 && name[0] != '.' {
            var kcl_p: u8[>..] = [];
            format(kcl_p, abs_root[..], "/", name, "/k.kcl");
            if file_exists(kcl_p[..]) {
                scanned += 1;
                var txt: u8[>..] = [];
                if read_file(kcl_p[..], txt) {
                    if find(txt[..], "vendor/kboot") >= 0 {
                        var msg: u8[>..] = [];
                        format(msg, name, "/k.kcl: banned vendor/kboot dependency copy");
                        violations.push(kboot_ddd::clip(msg[..], 255));
                    }
                }
            }
        }
        if nl < 0 { break; }
        pos = end + 1;
    }
    let ok = violations.len == 0;
    if as_json {
        out.append("{\"ok\":"); out.append(if ok { "true" } else { "false" });
        out.append(",\"repos_scanned\":"); format(out, scanned);
        out.append(",\"violations\":[");
        for i in violations.len { if i > 0 { out.push(','); } json::format_string(out, violations[i][..]); }
        out.append("]}\n");
    } else if ok {
        format(out, "[kboot audit --workspace] PASS: ", scanned, " repo(s) scanned, 0 vendor/kboot violations\n");
    } else {
        format(out, "[kboot audit --workspace] FAIL: ", violations.len, " violation(s) across ", scanned, " repo(s):\n");
        for i in violations.len { format(out, "  - ", violations[i][..], "\n"); }
    }
    return ok;
}
