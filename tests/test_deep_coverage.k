import std;
import net;
import kboot_cli from "..";

thread_fn cli_upstream(lfd: i64) {
    let fd = net::accept(lfd, 3000);
    if fd > 0 {
        var req: u8[>..] = [];
        let _ = net::read(fd, req, 4096);
        let _ = net::write_all(fd, "HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\npong");
        net::close(fd);
    }
    net::close(lfd);
}

thread_fn cli_close_upstream(lfd: i64) {
    let fd = net::accept(lfd, 3000);
    if fd > 0 { net::close(fd); }
    net::close(lfd);
}

fn main() {
    var out: u8[>..] = [];
    var bin: u8[>..] = [];
    assert(kboot_cli::find_k_bin(bin));
    var kpm: u8[>..] = [];
    assert(kboot_cli::find_kpm_bin(kpm));
    assert(kboot_cli::run_audit(".", false, out));
    out.clear();
    assert(!kboot_cli::run_audit("/path/that/does/not/exist", true, out));
    assert(find(out[..], "invalid root directory") >= 0);

    // Exercise the built-in proxy with a live upstream and a malformed request.
    let upstream = net::listen_tcp("127.0.0.1", 0);
    let upstream_port = net::local_port(upstream);
    let ut = thread_spawn(cli_upstream, upstream);
    let edge = net::listen_tcp("127.0.0.1", 0);
    let client = net::connect_tcp("127.0.0.1", net::local_port(edge), 1000);
    let peer = net::accept(edge, 1000);
    var svc = kboot_cli::DevServiceSpec { name: "api", host: "127.0.0.1", port: upstream_port, numprocs: 1, .. };
    var rr: i64 = 0;
    assert(net::write_all(client, "GET /health HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"));
    kboot_cli::proxy_serve_client(peer, svc, rr);
    var response: u8[>..] = [];
    let _ = net::read(client, response, 4096);
    assert(find(response[..], "pong") >= 0);
    net::close(client); net::close(edge); thread_wait(ut);

    let edge2 = net::listen_tcp("127.0.0.1", 0);
    let client2 = net::connect_tcp("127.0.0.1", net::local_port(edge2), 1000);
    let peer2 = net::accept(edge2, 1000);
    assert(net::write_all(client2, "BAD\r\n\r\n"));
    kboot_cli::proxy_serve_client(peer2, svc, rr);
    var bad: u8[>..] = [];
    let _ = net::read(client2, bad, 4096);
    assert(find(bad[..], "400 Bad Request") >= 0);
    net::close(client2); net::close(edge2);

    let edge3 = net::listen_tcp("127.0.0.1", 0);
    let client3 = net::connect_tcp("127.0.0.1", net::local_port(edge3), 1000);
    let peer3 = net::accept(edge3, 1000);
    assert(net::write_all(client3, "POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\nZZ\r\n"));
    kboot_cli::proxy_serve_client(peer3, svc, rr);
    net::close(client3); net::close(edge3);
    let edge4 = net::listen_tcp("127.0.0.1", 0);
    let client4 = net::connect_tcp("127.0.0.1", net::local_port(edge4), 1000);
    let peer4 = net::accept(edge4, 1000);
    assert(net::write_all(client4, "POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 1048577\r\n\r\n"));
    kboot_cli::proxy_serve_client(peer4, svc, rr);
    net::close(client4); net::close(edge4);
    let edge5 = net::listen_tcp("127.0.0.1", 0);
    let client5 = net::connect_tcp("127.0.0.1", net::local_port(edge5), 1000);
    let peer5 = net::accept(edge5, 1000);
    assert(net::write_all(client5, "POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 4\r\n\r\n"));
    net::close(client5);
    kboot_cli::proxy_serve_client(peer5, svc, rr);
    net::close(edge5);
    let edge6 = net::listen_tcp("127.0.0.1", 0);
    let client6 = net::connect_tcp("127.0.0.1", net::local_port(edge6), 1000);
    let peer6 = net::accept(edge6, 1000);
    net::close(client6);
    kboot_cli::proxy_serve_client(peer6, svc, rr);
    net::close(edge6);
    let edge7 = net::listen_tcp("127.0.0.1", 0);
    let client7 = net::connect_tcp("127.0.0.1", net::local_port(edge7), 1000);
    let peer7 = net::accept(edge7, 1000);
    let dead_svc = kboot_cli::DevServiceSpec { name: "dead", host: "127.0.0.1", port: 1, .. };
    assert(net::write_all(client7, "GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n"));
    kboot_cli::proxy_serve_client(peer7, dead_svc, rr);
    net::close(client7); net::close(edge7);
    let edge8 = net::listen_tcp("127.0.0.1", 0);
    let client8 = net::connect_tcp("127.0.0.1", net::local_port(edge8), 1000);
    let peer8 = net::accept(edge8, 1000);
    assert(net::write_all(client8, "POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n100001\r\n"));
    kboot_cli::proxy_serve_client(peer8, svc, rr);
    net::close(client8); net::close(edge8);
    let edge9 = net::listen_tcp("127.0.0.1", 0);
    let client9 = net::connect_tcp("127.0.0.1", net::local_port(edge9), 1000);
    let peer9 = net::accept(edge9, 1000);
    assert(net::write_all(client9, "POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n1\r\na"));
    net::close(client9);
    kboot_cli::proxy_serve_client(peer9, svc, rr);
    net::close(edge9);

    var invalid_opts = kboot_cli::DevOptions { project_dir: "/path/that/does/not/exist", .. };
    assert(kboot_cli::run_dev_server(invalid_opts) != 0);
    assert(kboot_cli::run_dev_manage("status", "/path/that/does/not/exist", "bad name", 10, false, false) == 2);
    assert(kboot_cli::run_dev_manage("status", "/path/that/does/not/exist", "", 10, false, false) != 0);

    // Generator, identifier, topology and filesystem helpers are exercised
    // through both valid and fail-closed inputs.
    assert(kboot_cli::cli_is_valid_ident("Order_1"));
    assert(!kboot_cli::cli_is_valid_ident("1-order"));
    assert(kboot_cli::cli_is_safe_str_arg("plain-value"));
    assert(!kboot_cli::cli_is_safe_str_arg("bad\nvalue"));
    assert(kboot_cli::cli_is_valid_version_id("V001_init"));
    assert(!kboot_cli::cli_is_valid_version_id("V001-init"));
    assert(kboot_cli::cli_is_valid_logical_name("billing.pay-invoice"));
    assert(!kboot_cli::cli_is_valid_logical_name("bad/name"));
    var names: u8[>..] = [];
    kboot_cli::cli_to_snake("HTTPServer-API", names); assert(names[..] == "httpserver_api");
    kboot_cli::cli_to_dotted_lower("Billing.PayInvoice", names); assert(names[..] == "billing.pay_invoice");
    kboot_cli::cli_to_pascal("billing.pay_invoice", names); assert(names[..] == "BillingPayInvoice");
    var generated: u8[>..] = [];
    kboot_cli::gen_aggregate_code("billing", "Invoice", generated); assert(find(generated[..], "@kboot_ddd::Aggregate") >= 0);
    generated.clear(); kboot_cli::gen_command_code("billing.pay_invoice", generated); assert(find(generated[..], "@Command") >= 0);
    generated.clear(); kboot_cli::gen_query_code("billing.list_invoices", generated); assert(find(generated[..], "@Query") >= 0);
    generated.clear(); kboot_cli::gen_controller_code("Invoices", "/v1/invoices", generated); assert(find(generated[..], "@kboot_http::Get") >= 0);
    generated.clear(); kboot_cli::gen_model_code("Invoice", "invoices", generated); assert(find(generated[..], "@Table") >= 0);
    generated.clear(); kboot_cli::gen_listener_code("invoice.paid", "notify", generated); assert(find(generated[..], "@EventListener") >= 0);
    generated.clear(); kboot_cli::gen_migration_code("V001", "create_invoices", generated); assert(find(generated[..], "migrate_V001") >= 0);
    generated.clear(); kboot_cli::gen_job_code("billing", "charge_card", generated); assert(find(generated[..], "@kboot_queue::Job") >= 0);
    generated.clear(); kboot_cli::gen_workflow_code("billing.payout", generated); assert(find(generated[..], "@kboot_workflow::WorkflowDef") >= 0);
    generated.clear(); kboot_cli::gen_controller_code("bad", "relative", generated); assert(generated.len == 0);

    assert(kboot_cli::parse_i32_dec("42", 0) == 42);
    assert(kboot_cli::parse_i32_dec("-12", 0) == -12);
    assert(kboot_cli::parse_i32_dec("2147483648", 7) == 7);
    assert(kboot_cli::unquote_kcl("  \"value\"  ") == "value");
    assert(kboot_cli::unquote_kcl("bare") == "bare");
    assert(kboot_cli::is_valid_host("127.0.0.1"));
    assert(!kboot_cli::is_valid_host("bad host"));
    assert(kboot_cli::is_valid_service_name("orders-1"));
    assert(!kboot_cli::is_valid_service_name("-orders"));
    assert(kboot_cli::cli_has_nul_or_cr("x\r"));
    assert(kboot_cli::strip_inline_comment_unquoted("key = \"a#b\" # comment") == "key = \"a#b\"");
    var argv: u8[>..] = []; kboot_cli::argv_push(argv, "a\0b"); kboot_cli::argv_finish(argv); assert(argv.len == 4 && argv[0] == 'a' && argv[1] == 'b');

    var specs: kboot_cli::DevServiceSpec[>..<] = [];
    let topo = "# test\nservice \"api\" {\n entry = \"main.k\"\n port = 18080\n numprocs = 2\n host = \"127.0.0.1\"\n env = \"MODE=dev\"\n}\n";
    assert(kboot_cli::parse_dev_config(topo, specs) && specs.len == 1 && specs[0].numprocs == 2);
    var bad_specs: kboot_cli::DevServiceSpec[>..<] = [];
    assert(!kboot_cli::parse_dev_config("service \"bad name\" { entry = \"x\" port = 1 }", bad_specs));
    assert(kboot_cli::find_proxy_service_idx(specs, "api") == 0);
    assert(kboot_cli::find_proxy_service_idx(specs, "missing") < 0);
    assert(kboot_cli::tcp_port_ready("127.0.0.1", -1) == false);
    assert(kboot_cli::proxy_hex_digit('f') == 15 && kboot_cli::proxy_hex_digit('Z') < 0);
    assert(kboot_cli::proxy_is_tchar('A') && !kboot_cli::proxy_is_tchar(':'));
    assert(kboot_cli::ascii_lower_eq("Host", "host"));
    assert(kboot_cli::proxy_csv_contains_fold("Keep-Alive, Upgrade", "upgrade"));
    assert(kboot_cli::proxy_trim_ows("  value\t") == "value");
    var proxy_out: u8[>..] = [];
    let proxy_raw = "GET / HTTP/1.1\r\nHost: x\r\nConnection: keep-alive, X-Drop\r\nX-Drop: yes\r\nX-Keep: ok\r\n\r\nbody";
    kboot_cli::prepare_proxy_request(proxy_raw, find(proxy_raw, "\r\n\r\n") + 4, proxy_out);
    assert(find(proxy_out[..], "X-Drop") < 0 && find(proxy_out[..], "Connection: close") >= 0);
    assert(kboot_cli::extract_content_length_strict("GET / HTTP/1.1\r\nHost: x\r\nContent-Length: 4") == 4);
    assert(kboot_cli::extract_content_length_strict("POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked") == -2);
    assert(kboot_cli::proxy_chunked_wire_end("4\r\ntest\r\n0\r\n\r\n", 32) > 0);

    var tmp: u8[>..] = [];
    assert(create_temp_dir("kboot-cli-deep-", tmp));
    defer { let _ = remove_dir_all(tmp[..]); }
    var scaffold_out: u8[>..] = [];
    assert(kboot_cli::scaffold_project(tmp[..], "DemoApp", scaffold_out));
    var pname: u8[>..] = []; var pentry: u8[>..] = [];
    kboot_cli::detect_project_defaults(tmp[..], pname, pentry);
    assert(pname[..] == "DemoApp" && pentry[..] == "main.k");
    let fp, fcount = kboot_cli::compute_watch_fingerprint(tmp[..]);
    assert(fp != 0 && fcount > 0);
    var abs_tmp: u8[>..] = []; assert(kboot_cli::resolve_abs_project_dir(tmp[..], abs_tmp));
    var loaded: kboot_cli::DevServiceSpec[>..<] = [];
    let opts = kboot_cli::DevOptions { project_dir: tmp[..], .. };
    assert(kboot_cli::load_dev_specs(opts, abs_tmp[..], loaded) && loaded.len == 1);
    var service_dir: u8[>..] = [];
    kboot_cli::service_abs_dir(abs_tmp[..], loaded[0], service_dir);
    var audit_detail: u8[>..] = [];
    assert(kboot_cli::audit_check_naming("namespace billing; @Get(\"/v1/orders\")", audit_detail));
    assert(kboot_cli::audit_has_import("import kboot_http;", "kboot_http"));
    assert(kboot_cli::audit_route_touches_db("@Get(\"/v1/x\") fn kboot_routes::x() { ctx.db.exec(); }"));
    assert(kboot_cli::gen_kact_snippet("orders", "main.k", 8080, generated));
    generated.clear(); assert(kboot_cli::gen_kfik_acl("orders", "/v1/orders", 8080, generated));

    // Real kpm-backed `kboot dev --once` lifecycle with a command service.
    var devtmp: u8[>..] = [];
    assert(create_temp_dir("kboot-cli-dev-", devtmp));
    defer { let _ = remove_dir_all(devtmp[..]); }
    let ready_lfd = net::listen_tcp("127.0.0.1", 0);
    let ready_port = net::local_port(ready_lfd);
    var dev_kcl: u8[>..] = [];
    format(dev_kcl, "service \"worker\" {\n cmd = \"exec /bin/sleep 30\"\n port = ", ready_port, "\n numprocs = 1\n host = \"127.0.0.1\"\n cwd = \".\"\n depends = \"\"\n pre_start = \"\"\n health_cmd = \"\"\n health_every = 0\n env = \"MODE=coverage\"\n}\n");
    assert(write_file(str(devtmp[..], "/kboot.dev.kcl"), dev_kcl[..]));
    let dev_opts = kboot_cli::DevOptions { project_dir: devtmp[..], once: true, watch: false, .. };
    assert(kboot_cli::run_dev_server(dev_opts) == 0);
    assert(kboot_cli::run_dev_manage("stop", devtmp[..], "", 10, false, false) == 0);
    var killer_argv: u8[>..] = [];
    kboot_cli::argv_push(killer_argv, "/bin/sh");
    kboot_cli::argv_push(killer_argv, "-c");
    kboot_cli::argv_push(killer_argv, "sleep 2; kill -INT $PPID");
    kboot_cli::argv_finish(killer_argv);
    let killer_pid = proc_spawn_ex(killer_argv[..], "", "", true, "", false, false);
    let loop_opts = kboot_cli::DevOptions { project_dir: devtmp[..], watch: false, .. };
    assert(kboot_cli::run_dev_server(loop_opts) == 0);
    if killer_pid > 0 { let _ = proc_wait(killer_pid); proc_close(killer_pid); }
    assert(kboot_cli::run_dev_manage("ps", devtmp[..], "", 10, false, false) == 0);
    assert(kboot_cli::run_dev_manage("status", devtmp[..], "", 10, true, false) == 0);
    assert(kboot_cli::run_dev_manage("logs", devtmp[..], "worker", 2, false, false) == 0);
    var simple_argv: u8[>..] = [];
    kboot_cli::argv_push(simple_argv, "/usr/bin/true"); kboot_cli::argv_push(simple_argv, "--root");
    kboot_cli::argv_push(simple_argv, devtmp[..]); kboot_cli::argv_push(simple_argv, "list"); kboot_cli::argv_finish(simple_argv);
    let _ = kboot_cli::run_cmd_capture(simple_argv[..], devtmp[..], out);
    assert(kboot_cli::kpm_simple_cmd("/usr/bin/true", devtmp[..], "check", "", true) == 0);
    assert(kboot_cli::kpm_simple_cmd("/usr/bin/true", devtmp[..], "list", "worker", false) == 0);
    var ready_specs: kboot_cli::DevServiceSpec[>..<] = [];
    ready_specs.push(kboot_cli::DevServiceSpec { host: "127.0.0.1", port: ready_port, numprocs: 1, .. });
    var ready_flags: bool[>..] = [];
    kboot_cli::wait_cluster_ready(ready_specs, 100, ready_flags);
    assert(ready_flags.len == 1 && ready_flags[0]);
    var pending_specs: kboot_cli::DevServiceSpec[>..<] = [];
    pending_specs.push(kboot_cli::DevServiceSpec { host: "127.0.0.1", port: 1, numprocs: 1, .. });
    var pending_flags: bool[>..] = [];
    kboot_cli::wait_cluster_ready(pending_specs, 1, pending_flags);
    var entry_spec = kboot_cli::DevServiceSpec { name: "entry", entry: "main.k", cwd: ".", .. };
    var entry_ok: bool[>..] = [];
    var entry_specs: kboot_cli::DevServiceSpec[>..<] = [entry_spec];
    var entry_want: bool[>..] = [true];
    assert(!kboot_cli::build_services_parallel("/usr/bin/false", devtmp[..], devtmp[..], entry_specs, entry_want, true, entry_ok));
    assert(!kboot_cli::register_service_in_kpm("/usr/bin/false", devtmp[..], devtmp[..], devtmp[..], entry_spec));
    let rich_spec = kboot_cli::DevServiceSpec { name: "rich", cmd: "/usr/bin/true", cwd: ".", depends: "db", pre_start: "/usr/bin/true", health_cmd: "/usr/bin/true", health_every: 1, host: "127.0.0.1", port: ready_port, .. };
    let _ = kboot_cli::register_service_in_kpm("/usr/bin/false", devtmp[..], devtmp[..], devtmp[..], rich_spec);
    var restart_kill: u8[>..] = [];
    format(restart_kill, "sleep 1; kill -INT $PPID");
    var restart_argv: u8[>..] = [];
    kboot_cli::argv_push(restart_argv, "/bin/sh"); kboot_cli::argv_push(restart_argv, "-c");
    kboot_cli::argv_push(restart_argv, restart_kill[..]); kboot_cli::argv_finish(restart_argv);
    let restart_pid = proc_spawn_ex(restart_argv[..], "", "", true, "", false, false);
    let _ = kboot_cli::run_dev_manage("logs", devtmp[..], "worker", 2, false, true);
    if restart_pid > 0 { let _ = proc_wait(restart_pid); proc_close(restart_pid); }
    assert(kboot_cli::run_dev_manage("restart", devtmp[..], "worker", 2, false, false) == 0);
    assert(kboot_cli::run_dev_manage("stop", devtmp[..], "", 10, false, false) == 0);
    assert(kboot_cli::run_dev_manage("unknown", devtmp[..], "worker", 2, false, false) == 2);
    var fallbacktmp: u8[>..] = [];
    assert(create_temp_dir("kboot-cli-fallback-", fallbacktmp));
    defer { let _ = remove_dir_all(fallbacktmp[..]); }
    assert(write_file(str(fallbacktmp[..], "/k.kcl"), "name = \"fallback\"\nentry = \"entry.k\"\n"));
    var fallback_specs: kboot_cli::DevServiceSpec[>..<] = [];
    assert(kboot_cli::load_dev_specs(kboot_cli::DevOptions { project_dir: fallbacktmp[..], .. }, fallbacktmp[..], fallback_specs));
    assert(fallback_specs.len == 1 && fallback_specs[0].entry[..] == "entry.k");
    var overflow_specs: kboot_cli::DevServiceSpec[>..<] = [];
    assert(!kboot_cli::load_dev_specs(kboot_cli::DevOptions { project_dir: fallbacktmp[..], port_override: 65535, workers_override: 2, .. }, fallbacktmp[..], overflow_specs));
    assert(write_file(str(fallbacktmp[..], "/kboot.dev.kcl"), "service \"overflow\" {\n cmd = \"/usr/bin/true\"\n port = 65535\n numprocs = 2\n}\n"));
    assert(kboot_cli::run_dev_server(kboot_cli::DevOptions { project_dir: fallbacktmp[..], once: true, watch: false, .. }) != 0);
    assert(kboot_cli::run_dev_server(kboot_cli::DevOptions { project_dir: fallbacktmp[..], config_path: "/missing/kboot.dev.kcl", once: true, .. }) != 0);
    var spawn_fail: bool[>..] = [];
    assert(!kboot_cli::build_services_parallel("/nonexistent-k", devtmp[..], devtmp[..], entry_specs, entry_want, true, spawn_fail));
    assert(!kboot_cli::build_services_parallel("/usr/bin/true", devtmp[..], devtmp[..], entry_specs, entry_want, true, spawn_fail));
    var closed_up = net::listen_tcp("127.0.0.1", 0);
    let closed_port = net::local_port(closed_up);
    let closed_tid = thread_spawn(cli_close_upstream, closed_up);
    let edge_close = net::listen_tcp("127.0.0.1", 0);
    let close_client = net::connect_tcp("127.0.0.1", net::local_port(edge_close), 1000);
    let close_peer = net::accept(edge_close, 1000);
    var close_svc = kboot_cli::DevServiceSpec { name: "closed", host: "127.0.0.1", port: closed_port, numprocs: 1, .. };
    assert(net::write_all(close_client, "POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 0\r\n\r\n"));
    kboot_cli::proxy_serve_client(close_peer, close_svc, rr);
    net::close(close_client); net::close(edge_close); thread_wait(closed_tid);
    let dep_tmp = str(devtmp[..], "/bad-dep");
    let _ = make_dir(dep_tmp);
    assert(write_file(str(dep_tmp, "/kboot.dev.kcl"), "service \"worker\" {\n cmd = \"/usr/bin/true\"\n port = 8000\n depends = \"missing\"\n}\n"));
    assert(kboot_cli::run_dev_server(kboot_cli::DevOptions { project_dir: dep_tmp, once: true, watch: false, .. }) != 0);
    // Failures at build, configuration and registration must abort before startup.
    assert(!kboot_cli::apply_kpm_topology("/usr/bin/false", kpm[..], devtmp[..], devtmp[..], dep_tmp, entry_specs, 0));
    var command_specs: kboot_cli::DevServiceSpec[>..<] = [rich_spec];
    command_specs[0].depends = "";
    assert(!kboot_cli::apply_kpm_topology(bin[..], "/usr/bin/false", devtmp[..], devtmp[..], str(dep_tmp, "/missing"), command_specs, 0));
    assert(!kboot_cli::apply_kpm_topology(bin[..], "/usr/bin/false", devtmp[..], devtmp[..], dep_tmp, command_specs, 0));
    assert(file_exists(str(dep_tmp, "/kpm.kcl")));
    var proxy_killer: u8[>..] = [];
    format(proxy_killer, "sleep 1; kill -INT $PPID");
    var proxy_kargv: u8[>..] = [];
    kboot_cli::argv_push(proxy_kargv, "/bin/sh"); kboot_cli::argv_push(proxy_kargv, "-c"); kboot_cli::argv_push(proxy_kargv, proxy_killer[..]); kboot_cli::argv_finish(proxy_kargv);
    let proxy_kpid = proc_spawn_ex(proxy_kargv[..], "", "", true, "", false, false);
    let _ = kboot_cli::run_dev_server(kboot_cli::DevOptions { project_dir: devtmp[..], proxy_port: ready_port + 1, proxy_service: "missing", watch: false, .. });
    if proxy_kpid > 0 { let _ = proc_wait(proxy_kpid); proc_close(proxy_kpid); }
    var proxy_kargv2: u8[>..] = [];
    kboot_cli::argv_push(proxy_kargv2, "/bin/sh"); kboot_cli::argv_push(proxy_kargv2, "-c"); kboot_cli::argv_push(proxy_kargv2, proxy_killer[..]); kboot_cli::argv_finish(proxy_kargv2);
    let proxy_kpid2 = proc_spawn_ex(proxy_kargv2[..], "", "", true, "", false, false);
    let _ = kboot_cli::run_dev_server(kboot_cli::DevOptions { project_dir: devtmp[..], proxy_port: ready_port + 2, proxy_service: "worker", watch: false, .. });
    if proxy_kpid2 > 0 { let _ = proc_wait(proxy_kpid2); proc_close(proxy_kpid2); }
    var reload_cmd: u8[>..] = [];
    format(reload_cmd, "sleep 1; echo '# reload' >> ", devtmp[..], "/kboot.dev.kcl; sleep 1; kill -INT $PPID");
    var reload_argv: u8[>..] = [];
    kboot_cli::argv_push(reload_argv, "/bin/sh");
    kboot_cli::argv_push(reload_argv, "-c");
    kboot_cli::argv_push(reload_argv, reload_cmd[..]);
    kboot_cli::argv_finish(reload_argv);
    let reload_pid = proc_spawn_ex(reload_argv[..], "", "", true, "", false, false);
    let reload_opts = kboot_cli::DevOptions { project_dir: devtmp[..], watch: true, .. };
    assert(kboot_cli::run_dev_server(reload_opts) == 0);
    if reload_pid > 0 { let _ = proc_wait(reload_pid); proc_close(reload_pid); }
    var logtmp: u8[>..] = [];
    assert(create_temp_dir("kboot-cli-logs-", logtmp));
    defer { let _ = remove_dir_all(logtmp[..]); }
    let logs_dir = str(logtmp[..], "/logs");
    assert(make_dir(logs_dir));
    let log_path = str(logs_dir, "/worker.log");
    assert(write_file(log_path, "booted\nready\n"));
    var cursors: kboot_cli::LogCursor[>..<] = [];
    kboot_cli::poll_log_stream(logs_dir, "all", cursors, true);
    assert(write_file(log_path, "booted\nready\nserved\n"));
    kboot_cli::poll_log_stream(logs_dir, "worker", cursors, false);
    assert(write_file(log_path, "x\n"));
    kboot_cli::poll_log_stream(logs_dir, "worker", cursors, false);
    let _ = delete_file(log_path);
    kboot_cli::poll_log_stream(logs_dir, "worker", cursors, false);
    kboot_cli::close_log_cursors(cursors);

    var badroot: u8[>..] = [];
    assert(create_temp_dir("kboot-cli-audit-", badroot));
    defer { let _ = remove_dir_all(badroot[..]); }
    assert(make_dir(str(badroot[..], "/vendor")));
    assert(make_dir(str(badroot[..], "/domain")));
    assert(make_dir(str(badroot[..], "/application")));
    assert(make_dir(str(badroot[..], "/interfaces")));
    assert(write_file(str(badroot[..], "/k.kcl"), "package { name = \"bad\" }\ndependencies { x = { path = \"vendor/kboot-http\" } }\n"));
    assert(write_file(str(badroot[..], "/domain/bad.k"), "import kboot_http;\nfn BadName() {}\n"));
    assert(write_file(str(badroot[..], "/application/bad.k"), "import kboot_http;\n"));
    assert(write_file(str(badroot[..], "/interfaces/bad.k"), "import kboot_orm;\n"));
    assert(write_file(str(badroot[..], "/src.c"), "int main() { return 0; }\n"));
    var bad_audit: u8[>..] = [];
    assert(!kboot_cli::run_audit(badroot[..], false, bad_audit));
    var bad_audit_json: u8[>..] = [];
    assert(!kboot_cli::run_audit(badroot[..], true, bad_audit_json));
    assert(make_dir(str(badroot[..], "/src")));
    assert(write_file(str(badroot[..], "/src/bad.c"), "int bad() { return 1; }\n"));
    assert(write_file(str(badroot[..], "/route.k"), "fn kboot_routes::bad(ctx: Ctx&) { ctx.db.exec(); await yield_now(); }\n"));
    var bad_audit_detail: u8[>..] = [];
    assert(!kboot_cli::run_audit(badroot[..], false, bad_audit_detail));
    var ws_invalid: u8[>..] = [];
    assert(!kboot_cli::run_workspace_audit("/missing-kense-workspace", false, ws_invalid));
    var ws_pass: u8[>..] = [];
    assert(kboot_cli::run_workspace_audit(devtmp[..], false, ws_pass));
    var ws_bad: u8[>..] = [];
    assert(create_temp_dir("kboot-cli-ws-bad-", ws_bad));
    defer { let _ = remove_dir_all(ws_bad[..]); }
    assert(make_dir(str(ws_bad[..], "/svc")));
    assert(write_file(str(ws_bad[..], "/svc/k.kcl"), "dependencies { x = { path = \"vendor/kboot-http\" } }\n"));
    var ws_bad_out: u8[>..] = [];
    assert(!kboot_cli::run_workspace_audit(ws_bad[..], false, ws_bad_out));

    var db_out: u8[>..] = [];
    assert(!kboot_cli::run_db_migrate("", "/missing", false, db_out));
    db_out.clear(); assert(!kboot_cli::run_db_status("", db_out));
    db_out.clear(); assert(!kboot_cli::run_db_seal("", "", "", db_out));
    var fake_home: u8[>..] = [];
    assert(create_temp_dir("kboot-cli-home-", fake_home));
    defer { let _ = remove_dir_all(fake_home[..]); }
    assert(make_dir(str(fake_home[..], "/.local"))); assert(make_dir(str(fake_home[..], "/.local/bin")));
    assert(write_file(str(fake_home[..], "/.local/bin/k"), ""));
    setenv("K_BIN", "/missing-k-bin"); setenv("K", "/missing-k"); setenv("PATH", "/missing-path"); setenv("HOME", fake_home[..]);
    var home_bin: u8[>..] = [];
    assert(kboot_cli::find_k_bin(home_bin) && ends_with(home_bin[..], "/.local/bin/k"));
    let _ = delete_file(str(fake_home[..], "/.local/bin/k"));
    var no_bin: u8[>..] = [];
    assert(!kboot_cli::find_k_bin(no_bin));
    db_out.clear(); assert(!kboot_cli::run_db_migrate("/missing-parent-kboot/db.sqlite", "/missing", false, db_out));
    db_out.clear(); assert(!kboot_cli::run_db_status("/missing-parent-kboot/db.sqlite", db_out));
    db_out.clear(); assert(!kboot_cli::run_db_seal("/missing-parent-kboot/db.sqlite", "s", "c", db_out));
    setenv("HOME", "");
    assert(kboot_cli::install_kpm_tool("") == 1);
    net::close(ready_lfd);
}
