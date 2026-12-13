# kboot-cli

Part of [**KBoot**](https://github.com/kense-labs/kboot) — the full-stack DDD web framework for the [K programming language](https://github.com/kense-labs/klang) (inspired by Laravel for Rust).

## Overview

- **Module**: `kboot_cli` (`kboot_cli.k`)
- **Description**: Artisan-style CLI & DDD code generator executable (`new`, `make:aggregate`, `make:controller`, `make:migration`, `make:job`, `make:workflow`, `doctor`, `version`).

## Development & Testing

This repository is mounted as a Git submodule at `packages/kboot-cli` inside [`kense-labs/kboot`](https://github.com/kense-labs/kboot):

```bash
git clone --recursive https://github.com/kense-labs/kboot.git
cd kboot/packages/kboot-cli
k test --locked
```

## License

MIT © Kense Labs
