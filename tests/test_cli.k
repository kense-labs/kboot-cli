import std;
import kboot_cli from "..";

fn main() {
    var help: u8[>..] = [];
    kboot_cli::render_help(help);
    assert(find(help, "make:aggregate") >= 0);

    var agg: u8[>..] = [];
    kboot_cli::gen_aggregate_code("workspace", "Workspace", agg);
    assert(find(agg, "@kboot_ddd::Aggregate(\"Workspace\", \"workspace\")") >= 0);

    var ctrl: u8[>..] = [];
    kboot_cli::gen_controller_code("workspaces_ctrl", "/v1/workspaces", ctrl);
    assert(find(ctrl, "@kboot_http::Get(\"/v1/workspaces\")") >= 0);

    var mig: u8[>..] = [];
    kboot_cli::gen_migration_code("001", "create_workspaces", mig);
    assert(find(mig, "kboot_orm::run_migration(db, \"001\"") >= 0);

    var doc: u8[>..] = [];
    assert(kboot_cli::run_doctor(doc));
    assert(find(doc, "[  ok] kboot_orm") >= 0);

    // Dev Server topology parser (`kboot.dev.kcl`)
    let sample_kcl = """
        // Multi-service dev topology
        service "ledger" {
            entry = "ledger_svc.k"
            port = 19100
            numprocs = 3
            env = "DATABASE_PATH=.kboot/dev.db"
            env = "LOG_LEVEL=debug"
        }
        service "gateway" {
            entry = "gateway_svc.k"
            port = 19200
            numprocs = 2
            depends = "ledger"
        }
        service "web" {
            cmd = "npm run dev"
            cwd = "frontend"
            port = 5173
        }
        """;
    var specs: kboot_cli::DevServiceSpec[>..<] = [];
    assert(kboot_cli::parse_dev_config(sample_kcl, specs));
    assert(specs.len == 3);
    assert(specs[0].name[..] == "ledger" && specs[0].entry[..] == "ledger_svc.k" && specs[0].port == 19100 && specs[0].numprocs == 3);
    assert(find(specs[0].env_lines[..], "DATABASE_PATH=.kboot/dev.db") >= 0);
    assert(find(specs[0].env_lines[..], "LOG_LEVEL=debug") >= 0);
    assert(specs[1].name[..] == "gateway" && specs[1].depends[..] == "ledger" && specs[1].numprocs == 2);
    assert(specs[2].name[..] == "web" && specs[2].cmd[..] == "npm run dev" && specs[2].cwd[..] == "frontend");

    // Source watcher fingerprint determinism & per-service scoped fingerprinting
    let h1, c1 = kboot_cli::compute_watch_fingerprint(".");
    let h2, c2 = kboot_cli::compute_watch_fingerprint(".");
    assert(h1 == h2 && c1 == c2 && c1 >= 2);
    var efps: u64[>..] = [];
    let sh1, sc1 = kboot_cli::compute_scoped_fingerprints(".", specs, efps);
    assert(efps.len == 3 && sc1 >= 2 && sh1 != 0);
    assert(find(help, "dev [options]") >= 0);
    assert(find(help, "dev:status") >= 0);
    assert(find(help, "dev:install-kpm") >= 0);
    assert(kboot_cli::compute_file_fp("k.kcl") != 0);
    assert(kboot_cli::compute_file_fp("nonexistent_file_xyz.kcl") == 0);
    assert(kboot_cli::log_file_matches_filter("ledger-0", "ledger"));
    assert(kboot_cli::log_file_matches_filter("ledger-0", "all"));
    assert(!kboot_cli::log_file_matches_filter("gateway-0", "ledger"));

    // Proxy HTTP header rewriting & Content-Length extraction
    let raw_http = "POST /v1/orders HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\nContent-Length: 13\r\n\r\n{\"amount\":10}";
    let sep = find(raw_http, "\r\n\r\n");
    assert(sep > 0 && kboot_cli::extract_content_length(raw_http[..sep]) == 13);
    var fwd: u8[>..] = [];
    kboot_cli::prepare_proxy_request(raw_http, sep + 4, fwd);
    assert(find(fwd[..], "Connection: close\r\n\r\n{\"amount\":10}") >= 0);
    assert(find(fwd[..], "keep-alive") < 0);

    print("kboot_cli tests passed");
}
