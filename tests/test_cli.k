import std;
import kboot_cli from "..";

fn main() {
    var help: u8[>..] = [];
    kboot_cli::render_help(help);
    assert(find(help, "make:aggregate") >= 0);

    var agg: u8[>..] = [];
    kboot_cli::gen_aggregate_code("workspace", "Workspace", agg);
    assert(find(agg, "@kboot_ddd::Aggregate(\"Workspace\", \"workspace\")") >= 0);
    assert(find(agg, "events.record(") >= 0);

    var ctrl: u8[>..] = [];
    kboot_cli::gen_controller_code("Orders", "/v1/orders", ctrl);
    assert(find(ctrl, "namespace orders;") >= 0);
    assert(find(ctrl, "@kboot_ddd::Command(\"orders.create\")") >= 0);
    assert(find(ctrl, "@kboot_ddd::Query(\"orders.list\")") >= 0);
    assert(find(ctrl, "kboot_routes::list_orders") >= 0 && find(ctrl, "kboot_routes::create_orders") >= 0);
    assert(find(ctrl, "@kboot_http::Get(\"/v1/orders\")") >= 0);
    assert(find(ctrl, "dispatch_command<") >= 0 && find(ctrl, "dispatch_query<") >= 0);
    assert(find(ctrl, "ctx.db") < 0);
    assert(find(ctrl, "resp.json(200") >= 0 && find(ctrl, "resp.json_struct(201") >= 0);

    var cmd_gen: u8[>..] = [];
    kboot_cli::gen_command_code("orders.create", cmd_gen);
    assert(find(cmd_gen, "@Command(\"orders.create\")") >= 0 && find(cmd_gen, "@CommandHandler(\"orders.create\")") >= 0);
    assert(find(cmd_gen, "struct OrdersCreateCmd") >= 0 && find(cmd_gen, "using var tx = kboot_orm::tx_guard_begin(ctx.db)") >= 0);
    var cmd_gen2: u8[>..] = [];
    kboot_cli::gen_command_code("CreateOrder", cmd_gen2);
    assert(find(cmd_gen2, "@Command(\"create_order\")") >= 0 && find(cmd_gen2, "struct CreateOrderCmd") >= 0);
    var qry_gen: u8[>..] = [];
    kboot_cli::gen_query_code("orders.list", qry_gen);
    assert(find(qry_gen, "@Query(\"orders.list\")") >= 0 && find(qry_gen, "@QueryHandler(\"orders.list\")") >= 0);
    var lis_gen: u8[>..] = [];
    kboot_cli::gen_listener_code("invoice.paid", "OnInvoicePaid", lis_gen);
    assert(find(lis_gen, "@EventListener(\"invoice.paid\")") >= 0 && find(lis_gen, "kboot_listeners::on_invoice_paid") >= 0);

    var nerr: u8[>..] = [];
    assert(!kboot_cli::audit_check_naming("@Command(\"CreateOrder\")\nstruct CreateOrderCmd {}", nerr));
    assert(kboot_cli::audit_check_naming("@Command(\"orders.create\")\nstruct CreateOrderCmd {}\nasync fn handle_order() {}", nerr));
    assert(!kboot_cli::audit_check_naming("async fn HandleOrder() {}", nerr));
    assert(!kboot_cli::audit_check_naming("struct bad_name {}", nerr));

    var wf_gen: u8[>..] = [];
    kboot_cli::gen_workflow_code("onboard_wf", wf_gen);
    assert(find(wf_gen, "wf_handle(db, workflow_id)") >= 0 && find(wf_gen, "wf.step(") >= 0);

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

    // Security regressions: reject traversal/option-injection/duplicate service names & ambiguous CL/TE
    var bad_specs: kboot_cli::DevServiceSpec[>..<] = [];
    assert(!kboot_cli::parse_dev_config("service \"../../evil\" {\n entry = \"a.k\"\n}\n", bad_specs));
    assert(!kboot_cli::parse_dev_config("service \"--root\" {\n entry = \"a.k\"\n}\n", bad_specs));
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n port = 8080\n}\nservice \"api\" {\n port = 8081\n}\n", bad_specs));
    assert(kboot_cli::parse_dev_config("service \"api\" {\n entry = \"main.k\"\n port = 19100 # inline comment\n} // end\n", bad_specs));
    assert(bad_specs.len == 1 && bad_specs[0].port == 19100);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 10") == -1);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nContent-Length: 5") == -1);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked") == -2);
    assert(kboot_cli::proxy_chunked_wire_end("5\r\nhello\r\n0\r\n\r\n", 1024) == 15);
    assert(kboot_cli::proxy_chunked_wire_end("1000\r\nhello\r\n", 1024) == -2);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 13") == 13);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nContent-Length: 13") == -1);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.0\r\nContent-Length: 13") == 13);

    // Pass-2 regressions: quoted inline comments, entry/depends option injection, strict header whitespace & hex chunk sizes
    assert(kboot_cli::parse_dev_config("service \"api\" {\n entry = \"main.k\" // inline comment\n env = 'URL=http://a/b'\n}\n", bad_specs));
    assert(bad_specs.len == 1 && bad_specs[0].entry[..] == "main.k" && bad_specs[0].env_lines[..] == "URL=http://a/b");
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n entry = \"--evil.k\"\n}\n", bad_specs));
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n depends = \"../bad\"\n}\n", bad_specs));
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nContent-Length : 5") == -1);
    assert(kboot_cli::proxy_chunked_wire_end("+5\r\nhello\r\n0\r\n\r\n", 1024) == -1);
    assert(kboot_cli::proxy_chunked_wire_end("-0\r\n\r\n", 1024) == -1);
    assert(kboot_cli::proxy_chunked_wire_end(" 5\r\nhello\r\n0\r\n\r\n", 1024) == -1);

    // Pass-3 regressions: scaffold app_name validation, port/numprocs/host bounds, strict duplicate CL & trailer validation
    var sc_out: u8[>..] = [];
    assert(!kboot_cli::scaffold_project("/tmp/kboot_bad_scaffold", "../evil", sc_out));
    assert(!kboot_cli::scaffold_project("/tmp/kboot_bad_scaffold", "app\"inject", sc_out));
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n port = 70000\n}\n", bad_specs));
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n port = 4294975296\n}\n", bad_specs));
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n port = 19100\n numprocs = 300\n}\n", bad_specs));
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n host = \"127.0.0.1 bad\"\n port = 19100\n}\n", bad_specs));
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n host = \"127.0.0.1\nbad\"\n port = 19100\n}\n", bad_specs));
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 5") == -1);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nX-Bad\x0bName: 1\r\nContent-Length: 5") == -1);
    assert(kboot_cli::proxy_chunked_wire_end("0\r\nX-A: b\nPOST /admin HTTP/1.1\r\n\r\n", 1024) == -1);
    assert(kboot_cli::proxy_chunked_wire_end("0\r\nX-Valid: ok\r\n\r\n", 1024) == 18);

    // Pass-4 regressions: NUL argv injection rejected, empty service block rejected, generator code-injection blocked,
    // duplicate Host / bad request line rejected, hop-by-hop headers stripped, nonexistent --dir fails
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n entry = \"main.k\"\n env = \"A=1\x00--pre-start\"\n}\n", bad_specs));
    assert(!kboot_cli::parse_dev_config("service \"api\" {\n port = 19100\n}\n", bad_specs));
    var bad_gen: u8[>..] = [];
    kboot_cli::gen_migration_code("001", "x\", \"\"); pwn(); //", bad_gen);
    assert(bad_gen.len == 0);
    kboot_cli::gen_model_code("Foo", "t\"); fn pwn(){}", bad_gen);
    assert(bad_gen.len == 0);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nHost: a\r\nHost: b\r\nContent-Length: 5") == -1);
    assert(kboot_cli::extract_content_length_strict("BADLINE\r\nContent-Length: 5") == -1);
    var hop_fwd: u8[>..] = [];
    let hop_req = "GET /ws HTTP/1.1\r\nHost: a\r\nConnection: Upgrade, X-Hop\r\nUpgrade: websocket\r\nX-Hop: leak\r\nKeep-Alive: timeout=5\r\nExpect: 100-continue\r\nX-Safe: ok\r\n\r\n";
    kboot_cli::prepare_proxy_request(hop_req, hop_req.len, hop_fwd);
    assert(find(hop_fwd[..], "Upgrade:") < 0 && find(hop_fwd[..], "X-Hop:") < 0 && find(hop_fwd[..], "Keep-Alive:") < 0 && find(hop_fwd[..], "Expect:") < 0 && find(hop_fwd[..], "X-Safe: ok") >= 0);
    var bad_dir: u8[>..] = [];
    assert(!kboot_cli::resolve_abs_project_dir("/nonexistent_kboot_dir_xyz_999", bad_dir));

    // Final push >=95%: load_dev_specs validation branches + parse_dev_config escaped quotes
    assert(kboot_cli::parse_dev_config("service \"esc\" {\n cmd = \"echo \\\"hi\\\"\"\n}\n", bad_specs));
    var lo_specs: kboot_cli::DevServiceSpec[>..<] = [];
    var o1 = kboot_cli::DevOptions { entry_override: "a\nb.k", .. };
    assert(!kboot_cli::load_dev_specs(o1, ".", lo_specs));
    var o2 = kboot_cli::DevOptions { host_override: "bad host", .. };
    assert(!kboot_cli::load_dev_specs(o2, ".", lo_specs));
    var o3 = kboot_cli::DevOptions { port_override: 70000, .. };
    assert(!kboot_cli::load_dev_specs(o3, ".", lo_specs));
    var o4 = kboot_cli::DevOptions { workers_override: 300, .. };
    assert(!kboot_cli::load_dev_specs(o4, ".", lo_specs));
    var o5 = kboot_cli::DevOptions { proxy_port: 70000, .. };
    assert(!kboot_cli::load_dev_specs(o5, ".", lo_specs));
    var o6 = kboot_cli::DevOptions { config_path: "/nonexistent_kboot_dev_999.kcl", .. };
    assert(!kboot_cli::load_dev_specs(o6, ".", lo_specs));
    assert(write_file("/tmp/kboot_bad_topo_test.kcl", "service \"../bad\" { cmd = \"true\" }\n"));
    var o7 = kboot_cli::DevOptions { config_path: "/tmp/kboot_bad_topo_test.kcl", .. };
    assert(!kboot_cli::load_dev_specs(o7, ".", lo_specs));
    let _ = delete_file("/tmp/kboot_bad_topo_test.kcl");
    assert(write_file("/tmp/kboot_ovf_topo_test.kcl", "service \"ovf\" { cmd = \"true\"\n port = 65535\n numprocs = 2 }\n"));
    var o8 = kboot_cli::DevOptions { config_path: "/tmp/kboot_ovf_topo_test.kcl", .. };
    assert(!kboot_cli::load_dev_specs(o8, ".", lo_specs));
    let _ = delete_file("/tmp/kboot_ovf_topo_test.kcl");
    var abs_d: u8[>..] = [];
    let abs_svc = kboot_cli::DevServiceSpec { cwd: "/tmp/kboot_abs_dir", .. };
    kboot_cli::service_abs_dir("/proj", abs_svc, abs_d);
    assert(abs_d[..] == "/tmp/kboot_abs_dir");

    // Pass-5 regressions: Connection header cannot strip Host/Content-Length/Transfer-Encoding; unknown proxy service returns -1
    var smug_fwd: u8[>..] = [];
    let smug_req = "POST /api HTTP/1.1\r\nHost: srv\r\nConnection: Host, Content-Length, Transfer-Encoding, X-Drop\r\nContent-Length: 4\r\nX-Drop: 1\r\n\r\nbody";
    let smug_sep = find(smug_req, "\r\n\r\n");
    kboot_cli::prepare_proxy_request(smug_req, smug_sep + 4, smug_fwd);
    assert(find(smug_fwd[..], "Host: srv") >= 0 && find(smug_fwd[..], "Content-Length: 4") >= 0 && find(smug_fwd[..], "X-Drop:") < 0);
    assert(kboot_cli::find_proxy_service_idx(bad_specs, "does_not_exist") == -1);

    var kact_s: u8[>..] = [];
    assert(kboot_cli::gen_kact_snippet("orders", "main.k", 8080, kact_s));
    assert(find(kact_s, "local_resource \"orders\"") >= 0 && find(kact_s, ":8080/health") >= 0);
    var kfik_s: u8[>..] = [];
    assert(kboot_cli::gen_kfik_acl("orders", "/v1/orders", 8080, kfik_s));
    assert(find(kfik_s, "PathPrefix(`/v1/orders`)") >= 0);
    var aud_out: u8[>..] = [];
    assert(kboot_cli::run_audit(".", true, aud_out));
    assert(find(aud_out, "\"ok\":true") >= 0);
    assert(kboot_cli::audit_route_touches_db("async fn kboot_routes::bad(ctx: const Ctx&) { let _ = kboot_orm::tx_guard_begin(ctx.db); }"));
    assert(!kboot_cli::audit_route_touches_db("async fn kboot_routes::good(ctx: const Ctx&) { let _ = await kboot_ddd::dispatch_command<i64>(ctx, cmd); }"));

    // db:migrate & db:status CLI engine E2E
    let mdir = "/tmp/kboot_cli_mig_test_dir";
    let mdb = "/tmp/kboot_cli_mig_test.db";
    let _ = delete_file(mdb);
    let _ = make_dir(mdir);
    assert(write_file("/tmp/kboot_cli_mig_test_dir/V001__init.sql", "CREATE TABLE cli_t1 (id INT);"));
    assert(write_file("/tmp/kboot_cli_mig_test_dir/V002__more.sql", "CREATE TABLE cli_t2 (id INT);"));
    var mout: u8[>..] = [];
    assert(kboot_cli::run_db_migrate(mdb, mdir, true, mout) && find(mout[..], "DRY-RUN OK") >= 0);
    mout.clear();
    assert(kboot_cli::run_db_migrate(mdb, mdir, false, mout) && find(mout[..], "2 applied") >= 0);
    mout.clear();
    assert(kboot_cli::run_db_status(mdb, mout) && find(mout[..], "\"applied_count\":2") >= 0);
    let _ = delete_file("/tmp/kboot_cli_mig_test_dir/V001__init.sql");
    let _ = delete_file("/tmp/kboot_cli_mig_test_dir/V002__more.sql");
    let _ = delete_file(mdb);

    // P1/P4: db:seal & workspace audit CLI checks
    var sout: u8[>..] = [];
    let sdb = "/tmp/kboot_cli_seal_test.db";
    let _ = delete_file(sdb);
    assert(kboot_cli::run_db_seal(sdb, "kbill", "ckpt0", sout) && find(sout[..], "\"root_hash\"") >= 0);
    let _ = delete_file(sdb);
    let wdir = "/tmp/kboot_ws_audit_test";
    let _ = make_dir(wdir);
    let _ = make_dir("/tmp/kboot_ws_audit_test/bad_svc");
    assert(write_file("/tmp/kboot_ws_audit_test/bad_svc/k.kcl", "dependencies { kboot_ddd = { path = \"vendor/kboot-ddd\" } }\n"));
    var wout: u8[>..] = [];
    assert(!kboot_cli::run_workspace_audit(wdir, true, wout) && find(wout[..], "vendor/kboot") >= 0);
    let _ = delete_file("/tmp/kboot_ws_audit_test/bad_svc/k.kcl");

    print("kboot_cli tests passed");
}
