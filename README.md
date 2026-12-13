# kboot-cli

Developer CLI, DDD code generator, and built-in `kpm`-powered development server for [**KBoot**](https://github.com/kense-labs/kboot) — the 100% Pure-K full-stack web and microservices framework for the [K programming language](https://github.com/kense-labs/klang).

## Core Capabilities

- **Module**: `kboot_cli` (`kboot_cli.k`, standalone executable `main.k`).
- **Built-In `kpm` Development Server**: `kboot dev` (selective hot reload, multi-worker processes, multi-service `kboot.dev.kcl` cluster orchestration, built-in Round-Robin dev proxy), plus `dev:ps`, `dev:status`, `dev:logs`, `dev:restart`, `dev:stop`, and `dev:install-kpm`.
- **Scaffolding & Diagnostics**: `new`, `make:aggregate`, `make:controller`, `make:migration`, `make:job`, `make:workflow`, `doctor`, and `version`.

## Development & Testing

Mounted as a Git submodule at `packages/kboot-cli` inside [`kense-labs/kboot`](https://github.com/kense-labs/kboot):

```bash
git clone --recursive https://github.com/kense-labs/kboot.git
cd kboot/packages/kboot-cli
k test --locked
```

## License

MIT © Kense Labs
