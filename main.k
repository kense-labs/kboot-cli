// Standalone KBoot Developer CLI Executable (`k build packages/kboot-cli/main.k -o build/kboot`).
import std;
import os;
import kboot_ddd;
import kboot_cli from ".";
import kcli;

@kcli::Command("dev", "Start multi-process hot-reloading kpm dev server")
struct DevCmd {
    @kcli::Flag("entry", "Override entrypoint .k file")
    entry: u8[..255] = "",

    @kcli::Flag("config", "Path to kboot.dev.kcl topology file")
    config: u8[..255] = "",

    @kcli::Flag("dir", "Project directory")
    dir: u8[..255] = "",

    @kcli::Flag("host", "Override bind host")
    host: u8[..63] = "",

    @kcli::Flag("port", "Override port (1..65535)")
    port: i32 = 0,

    @kcli::Flag("workers", "Override worker count (1..256)")
    @kcli::FlagAlias("numprocs")
    workers: i32 = 0,

    @kcli::Flag("proxy", "Built-in Round-Robin proxy port (1..65535)")
    proxy: i32 = 0,

    @kcli::Flag("proxy-service", "Service name routed by proxy")
    proxy_service: u8[..63] = "",

    @kcli::Flag("logs", "Stream worker logs to stdout")
    logs: bool = false,

    @kcli::Flag("no-watch", "Disable source file watching")
    no_watch: bool = false,

    @kcli::Flag("once", "Build, start, and exit once ready")
    once: bool = false,
}

@kcli::Command("dev:install-kpm", "Build/install kpm supervisor (local sibling or release)")
struct DevInstallKpmCmd {
    @kcli::Flag("prefix", "Installation prefix directory")
    prefix: u8[..255] = "",
}

struct DevManageArgs {
    @kcli::Flag("dir", "Project directory")
    dir: u8[..255] = ".",

    @kcli::Flag("tail", "Number of log lines to show")
    tail: i32 = 50,

    @kcli::Flag("json", "Emit JSON output")
    as_json: bool = false,

    @kcli::Flag("follow", "Follow log output")
    @kcli::Short('f')
    follow: bool = false,

    @kcli::Positional("target", "Optional service target filter")
    target: u8[..127] = "",
}

@kcli::Command("new", "Scaffold a new KBoot project")
struct NewCmd {
    @kcli::Positional("name", "Application name")
    @kcli::Required()
    name: u8[..127] = "",

    @kcli::Positional("dir", "Target directory (defaults to name)")
    dir: u8[..255] = "",
}

@kcli::Command("make:aggregate", "Generate a DDD Aggregate Root + Domain Events")
struct MakeAggregateCmd {
    @kcli::Positional("context", "Bounded context name")
    @kcli::Required()
    context: u8[..127] = "",

    @kcli::Positional("name", "Aggregate root name")
    @kcli::Required()
    name: u8[..127] = "",
}

@kcli::Command("make:model", "Generate an ORM Model")
struct MakeModelCmd {
    @kcli::Positional("name", "Model name")
    @kcli::Required()
    name: u8[..127] = "",

    @kcli::Positional("table", "Table name")
    @kcli::Required()
    table: u8[..127] = "",
}

@kcli::Command("make:listener", "Generate a Domain Event Listener")
struct MakeListenerCmd {
    @kcli::Positional("event", "Event name")
    @kcli::Required()
    event: u8[..127] = "",

    @kcli::Positional("name", "Listener name")
    @kcli::Required()
    name: u8[..127] = "",
}

@kcli::Command("make:controller", "Generate an HTTP Controller")
struct MakeControllerCmd {
    @kcli::Positional("name", "Controller name")
    @kcli::Required()
    name: u8[..127] = "",

    @kcli::Positional("prefix", "Route prefix (defaults to /v1/<name>)")
    prefix: u8[..127] = "",
}

@kcli::Command("make:migration", "Generate a Database Migration")
struct MakeMigrationCmd {
    @kcli::Positional("version", "Migration version")
    @kcli::Required()
    version: u8[..127] = "",

    @kcli::Positional("name", "Migration name")
    @kcli::Required()
    name: u8[..127] = "",
}

@kcli::Command("make:job", "Generate a Queue Job")
struct MakeJobCmd {
    @kcli::Positional("queue", "Queue name")
    @kcli::Required()
    queue: u8[..127] = "",

    @kcli::Positional("name", "Job name")
    @kcli::Required()
    name: u8[..127] = "",
}

@kcli::Command("make:workflow", "Generate a Durable Workflow")
struct MakeWorkflowCmd {
    @kcli::Positional("name", "Workflow name")
    @kcli::Required()
    name: u8[..127] = "",
}

@kcli::Command("audit", "Audit Pure-K, zero-vendor, lockfile, and 4-Layer DDD boundaries")
struct AuditCmd {
    @kcli::Flag("dir", "Project or workspace directory to audit")
    dir: u8[..255] = ".",

    @kcli::Flag("json", "Emit machine-readable JSON audit report")
    as_json: bool = false,

    @kcli::Flag("workspace", "Audit all child repos under --dir for banned vendor/kboot copies")
    workspace: bool = false,
}

@kcli::Command("export:kact", "Generate a Kense OS kact.kcl service snippet")
struct ExportKactCmd {
    @kcli::Positional("service", "Service name")
    @kcli::Required()
    service: u8[..63] = "",

    @kcli::Positional("port", "HTTP listen port (1..65535)")
    @kcli::Required()
    port: i32 = 8080,

    @kcli::Flag("entry", "Entrypoint .k file")
    entry: u8[..127] = "main.k",
}

@kcli::Command("export:kfik", "Generate a Kense OS kfik gateway ACL snippet")
struct ExportKfikCmd {
    @kcli::Positional("service", "Service name")
    @kcli::Required()
    service: u8[..63] = "",

    @kcli::Positional("prefix", "HTTP route prefix (e.g. /v1/orders)")
    @kcli::Required()
    prefix: u8[..127] = "",

    @kcli::Positional("port", "Upstream service port (1..65535)")
    @kcli::Required()
    port: i32 = 8080,
}

@kcli::Command("db:migrate", "Apply SHA-256 drift-verified SQL migrations from a directory")
struct DbMigrateCmd {
    @kcli::Flag("db", "Database path or URL (sqlite path or postgres://...)")
    @kcli::Required()
    db: u8[..255] = "",

    @kcli::Flag("dir", "Directory containing V001__name.sql migration files")
    dir: u8[..255] = "migrations",

    @kcli::Flag("dry-run", "Verify checksums and list pending migrations without modifying schema")
    dry_run: bool = false,
}

@kcli::Command("db:status", "Inspect applied schema migration ledger as JSON")
struct DbStatusCmd {
    @kcli::Flag("db", "Database path or URL (sqlite path or postgres://...)")
    @kcli::Required()
    db: u8[..255] = "",
}

@kcli::Command("db:seal", "Seal a Receipt Journal checkpoint and print its SHA-256 root manifest")
struct DbSealCmd {
    @kcli::Flag("db", "Database path or URL")
    @kcli::Required()
    db: u8[..255] = "",

    @kcli::Flag("stream", "Receipt journal stream name")
    @kcli::Required()
    stream: u8[..63] = "",

    @kcli::Flag("checkpoint", "Checkpoint identifier")
    @kcli::Required()
    checkpoint: u8[..63] = "",
}

fn handle_dev(app: const kcli::AppSpec&, inv: kcli::Invocation&) -> i32 {
    var cli = DevCmd { .. };
    if !kcli::bind_struct(app, inv, cli) {
        write_stderr("[kboot dev] ERROR: invalid arguments\n");
        return 2;
    }
    let port_idx = kcli::find_flag_by_name(app, inv.command, "port");
    if kcli::resolved_present(inv, port_idx) && (cli.port < 1 || cli.port > 65535) {
        write_stderr("[kboot dev] ERROR: --port must be an integer in 1..65535\n");
        return 2;
    }
    let workers_idx = kcli::find_flag_by_name(app, inv.command, "workers");
    if kcli::resolved_present(inv, workers_idx) && (cli.workers < 1 || cli.workers > 256) {
        write_stderr("[kboot dev] ERROR: --workers must be an integer in 1..256\n");
        return 2;
    }
    let proxy_idx = kcli::find_flag_by_name(app, inv.command, "proxy");
    if kcli::resolved_present(inv, proxy_idx) && (cli.proxy < 1 || cli.proxy > 65535) {
        write_stderr("[kboot dev] ERROR: --proxy must be an integer port in 1..65535\n");
        return 2;
    }
    if cli.host.len > 0 && !kboot_cli::is_valid_host(cli.host[..]) {
        write_stderr("[kboot dev] ERROR: invalid --host value\n");
        return 2;
    }
    var opts = kboot_cli::DevOptions { .. };
    if cli.entry.len > 0 { opts.entry_override = kboot_ddd::clip(cli.entry[..], 255); }
    if cli.config.len > 0 { opts.config_path = kboot_ddd::clip(cli.config[..], 255); }
    if cli.dir.len > 0 { opts.project_dir = kboot_ddd::clip(cli.dir[..], 255); }
    if cli.host.len > 0 { opts.host_override = kboot_ddd::clip(cli.host[..], 63); }
    if kcli::resolved_present(inv, port_idx) { opts.port_override = cli.port; }
    if kcli::resolved_present(inv, workers_idx) { opts.workers_override = cli.workers; }
    if kcli::resolved_present(inv, proxy_idx) { opts.proxy_port = cli.proxy; }
    if cli.proxy_service.len > 0 { opts.proxy_service = kboot_ddd::clip(cli.proxy_service[..], 63); }
    if cli.logs { opts.stream_logs = true; }
    if cli.no_watch { opts.watch = false; }
    if cli.once { opts.once = true; }
    return kboot_cli::run_dev_server(opts);
}

fn handle_dev_manage(app: const kcli::AppSpec&, inv: kcli::Invocation&, act: const u8[:]) -> i32 {
    var cli = DevManageArgs { .. };
    if !kcli::bind_struct(app, inv, cli) {
        write_stderr("[kboot] ERROR: invalid arguments\n");
        return 2;
    }
    return kboot_cli::run_dev_manage(act, cli.dir[..], cli.target[..], cli.tail, cli.as_json, cli.follow);
}

fn main() {
    var app = kcli::AppSpec { .. };
    kcli::app_init(app, "kboot", "1.0.0 (Pure-K Enterprise DDD Framework + kpm Dev Supervisor)",
                   "KBoot Enterprise DDD Developer CLI");

    let c_ver      = kcli::ensure_command_path(app, "version", "Show KBoot CLI version");
    let c_dev      = kcli::register_command<DevCmd>(app);
    let c_inst     = kcli::register_command<DevInstallKpmCmd>(app);
    let c_ps       = kcli::ensure_command_path(app, "dev:ps", "List running dev workers");
    kcli::register_fields_of<DevManageArgs>(app, c_ps, false);
    let c_status   = kcli::ensure_command_path(app, "dev:status", "Show dev cluster status");
    kcli::register_fields_of<DevManageArgs>(app, c_status, false);
    let c_stop     = kcli::ensure_command_path(app, "dev:stop", "Stop dev workers");
    kcli::register_fields_of<DevManageArgs>(app, c_stop, false);
    let c_logs     = kcli::ensure_command_path(app, "dev:logs", "Show dev worker logs");
    kcli::register_fields_of<DevManageArgs>(app, c_logs, false);
    let c_restart  = kcli::ensure_command_path(app, "dev:restart", "Restart dev workers");
    kcli::register_fields_of<DevManageArgs>(app, c_restart, false);
    let c_doctor   = kcli::ensure_command_path(app, "doctor", "Verify KBoot toolchain and packages");
    let c_new      = kcli::register_command<NewCmd>(app);
    let c_agg      = kcli::register_command<MakeAggregateCmd>(app);
    let c_model    = kcli::register_command<MakeModelCmd>(app);
    let c_listener = kcli::register_command<MakeListenerCmd>(app);
    let c_ctrl     = kcli::register_command<MakeControllerCmd>(app);
    let c_mig      = kcli::register_command<MakeMigrationCmd>(app);
    let c_job      = kcli::register_command<MakeJobCmd>(app);
    let c_wf       = kcli::register_command<MakeWorkflowCmd>(app);
    let c_audit    = kcli::register_command<AuditCmd>(app);
    let c_ekact    = kcli::register_command<ExportKactCmd>(app);
    let c_ekfik    = kcli::register_command<ExportKfikCmd>(app);
    let c_dbmig    = kcli::register_command<DbMigrateCmd>(app);
    let c_dbstat   = kcli::register_command<DbStatusCmd>(app);
    let c_dbseal   = kcli::register_command<DbSealCmd>(app);

    let argv = args();
    var ctx = kcli::Context { .. };
    kcli::ctx_init_stdio(ctx);
    let empty_cfg: kcli::ConfigEntry[0] = [];

    let rc = kcli::run_app(app, ctx, argv[1..], empty_cfg) { a, c, inv =>
        var out_rc: i32 = 0;
        var out: u8[>..] = [];
        if inv.command == 0 {
            kboot_cli::render_help(out);
            write_stdout(out[..]);
        } else if inv.command == c_ver {
            write_stdout("kboot 1.0.0 (Pure-K Enterprise DDD Framework + kpm Dev Supervisor)\n");
        } else if inv.command == c_dev {
            out_rc = handle_dev(a, inv);
        } else if inv.command == c_inst {
            var cli = DevInstallKpmCmd { .. };
            if !kcli::bind_struct(a, inv, cli) {
                write_stderr("[kboot dev:install-kpm] ERROR: invalid arguments\n");
                out_rc = 2;
            } else {
                out_rc = kboot_cli::install_kpm_tool(cli.prefix[..]);
            }
        } else if inv.command == c_ps {
            out_rc = handle_dev_manage(a, inv, "ps");
        } else if inv.command == c_status {
            out_rc = handle_dev_manage(a, inv, "status");
        } else if inv.command == c_stop {
            out_rc = handle_dev_manage(a, inv, "stop");
        } else if inv.command == c_logs {
            out_rc = handle_dev_manage(a, inv, "logs");
        } else if inv.command == c_restart {
            out_rc = handle_dev_manage(a, inv, "restart");
        } else if inv.command == c_doctor {
            let ok = kboot_cli::run_doctor(out);
            write_stdout(out[..]);
            out_rc = if ok { 0 } else { 1 };
        } else if inv.command == c_new {
            var cli = NewCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                let target_dir: const u8[:] = if cli.dir.len > 0 { cli.dir[..] } else { cli.name[..] };
                let ok = kboot_cli::scaffold_project(target_dir, cli.name[..], out);
                write_stdout(out[..]);
                out_rc = if ok { 0 } else { 1 };
            }
        } else if inv.command == c_agg {
            var cli = MakeAggregateCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                kboot_cli::gen_aggregate_code(cli.context[..], cli.name[..], out);
                if out.len == 0 { write_stderr("Invalid arguments for make:aggregate\n"); out_rc = 2; }
                else { write_stdout(out[..]); }
            }
        } else if inv.command == c_model {
            var cli = MakeModelCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                kboot_cli::gen_model_code(cli.name[..], cli.table[..], out);
                if out.len == 0 { write_stderr("Invalid arguments for make:model\n"); out_rc = 2; }
                else { write_stdout(out[..]); }
            }
        } else if inv.command == c_listener {
            var cli = MakeListenerCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                kboot_cli::gen_listener_code(cli.event[..], cli.name[..], out);
                if out.len == 0 { write_stderr("Invalid arguments for make:listener\n"); out_rc = 2; }
                else { write_stdout(out[..]); }
            }
        } else if inv.command == c_ctrl {
            var cli = MakeControllerCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                var pfx: u8[>..] = [];
                if cli.prefix.len > 0 { pfx.append(cli.prefix[..]); }
                else { format(pfx, "/v1/", cli.name[..]); }
                kboot_cli::gen_controller_code(cli.name[..], pfx[..], out);
                if out.len == 0 { write_stderr("Invalid arguments for make:controller\n"); out_rc = 2; }
                else { write_stdout(out[..]); }
            }
        } else if inv.command == c_mig {
            var cli = MakeMigrationCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                kboot_cli::gen_migration_code(cli.version[..], cli.name[..], out);
                if out.len == 0 { write_stderr("Invalid arguments for make:migration\n"); out_rc = 2; }
                else { write_stdout(out[..]); }
            }
        } else if inv.command == c_job {
            var cli = MakeJobCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                kboot_cli::gen_job_code(cli.queue[..], cli.name[..], out);
                if out.len == 0 { write_stderr("Invalid arguments for make:job\n"); out_rc = 2; }
                else { write_stdout(out[..]); }
            }
        } else if inv.command == c_wf {
            var cli = MakeWorkflowCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                kboot_cli::gen_workflow_code(cli.name[..], out);
                if out.len == 0 { write_stderr("Invalid arguments for make:workflow\n"); out_rc = 2; }
                else { write_stdout(out[..]); }
            }
        } else if inv.command == c_audit {
            var cli = AuditCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                let ok = if cli.workspace {
                    kboot_cli::run_workspace_audit(cli.dir[..], cli.as_json, out)
                } else {
                    kboot_cli::run_audit(cli.dir[..], cli.as_json, out)
                };
                write_stdout(out[..]);
                out_rc = if ok { 0 } else { 1 };
            }
        } else if inv.command == c_ekact {
            var cli = ExportKactCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else if !kboot_cli::gen_kact_snippet(cli.service[..], cli.entry[..], cli.port, out) {
                write_stderr("Invalid arguments for export:kact\n");
                out_rc = 2;
            } else {
                write_stdout(out[..]);
            }
        } else if inv.command == c_ekfik {
            var cli = ExportKfikCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else if !kboot_cli::gen_kfik_acl(cli.service[..], cli.prefix[..], cli.port, out) {
                write_stderr("Invalid arguments for export:kfik\n");
                out_rc = 2;
            } else {
                write_stdout(out[..]);
            }
        } else if inv.command == c_dbmig {
            var cli = DbMigrateCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                let ok = kboot_cli::run_db_migrate(cli.db[..], cli.dir[..], cli.dry_run, out);
                write_stdout(out[..]);
                out_rc = if ok { 0 } else { 1 };
            }
        } else if inv.command == c_dbstat {
            var cli = DbStatusCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                let ok = kboot_cli::run_db_status(cli.db[..], out);
                write_stdout(out[..]);
                out_rc = if ok { 0 } else { 1 };
            }
        } else if inv.command == c_dbseal {
            var cli = DbSealCmd { .. };
            if !kcli::bind_struct(a, inv, cli) { out_rc = 2; }
            else {
                let ok = kboot_cli::run_db_seal(cli.db[..], cli.stream[..], cli.checkpoint[..], out);
                write_stdout(out[..]);
                out_rc = if ok { 0 } else { 1 };
            }
        }
        let _ = c;
        out_rc
    };
    if rc != 0 { exit(rc); }
}
