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
          new <app_name>                     Scaffold a new KBoot DDD project
          make:aggregate <context> <Name>    Generate a DDD Aggregate Root + Domain Events
          make:model <Name> <table>          Generate an ORM @Table model in kboot_models
          make:controller <Name>             Generate a declarative HTTP Controller in kboot_routes
          make:listener <event> <Name>       Generate a DDD @EventListener in kboot_listeners
          make:migration <version> <name>    Generate a versioned SQL migration module
          make:job <queue> <Name>            Generate a durable @Job worker module
          make:workflow <Name>               Generate a durable checkpointed @WorkflowDef module
          doctor                             Check KBoot environment & SQLite driver readiness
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

    format(out, "Scaffolded KBoot DDD project `", app_name, "` in ", dir, "\n");
    return true;
}
