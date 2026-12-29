# actix-pro-skills

A production-tested **[skills.sh](https://www.skills.sh/)** / **[agentskills.io](https://agentskills.io)** agent skill that teaches AI coding agents how to **teach (ELI10)**, **architect**, **implement**, **debug**, and **ship** complete **Rust Actix Web 4** applications.

Distilled from a live, verified Actix Web 4 + opaque Turso/libSQL + OpenTelemetry + Grafana LGTM + hardened distroless Docker reference project.

## Install

```bash
# List available skills in this repository
npx skills add Aryagorjipour/actix-pro-skills --list

# Install into your project or global agent config
npx skills add Aryagorjipour/actix-pro-skills --skill actix-pro-skills
```

Works with agents supporting the open Agent Skills format (Antigravity, Claude Code, Cursor, Codex, GitHub Copilot, Windsurf, and more).

## What This Skill Covers

- **Core Architecture & Lifecycle:** `HttpServer`, worker-per-core event loops, `lib.rs` / `main.rs` split, `create_app!` macro hygiene, `web::Data` shared state, `web::block`, and graceful shutdown (`CancellationToken` + `ServerHandle`).
- **Routing, Extractors & Errors:** macros vs `.route()`, `web::resource` (`405` vs `404`), `guard::fn_guard`, `req.url_for`, `web::Either`, built-in extractors, `actix-multipart`, `actix-files`, custom `FromRequest` / `Responder`, and centralized `thiserror` + `ResponseError` envelopes.
- **Middleware & Security:** exact 9-layer onion order, `middleware::from_fn`, `Transform` + `Service` rate limiter, generic `ErrorHandlers<B>`, `Compress`, `NormalizePath`, `DefaultHeaders`, `Cors`, `actix-session`, and production security checklist.
- **Protocols & Real-Time:** HTTP/1.1, HTTP/2 + TLS (`rustls`), Chunked Transfer Encoding, Server-Sent Events (`actix-sse`), WebSockets (`actix-ws`) with heartbeats and graceful close, cookies vs encrypted sessions.
- **Opaque Database Abstraction:** strict visibility boundary (`src/db/mod.rs` exposes only traits + opaque `Database`; concrete **Turso / libSQL** backend stays private in `mod turso;`) with migrations, parameterized SQL, child tracing spans, DB metrics, live `/health` ping, and SQLx/Diesel swap guide.
- **Full OpenTelemetry Pipeline:** compatible `opentelemetry 0.33` + `tracing-opentelemetry 0.34` + `tracing-actix-web 0.7` (`opentelemetry_0_33`) exporting traces, metrics, and logs to a lean Core OTel Collector and provisioned Grafana LGTM dashboard.
- **Hardened Distroless Docker & Testing:** deny-all `.dockerignore`, `[profile.release]` tuning, pure-`std` `--healthcheck`, `gcr.io/distroless/cc-debian12:nonroot`, hardened `docker-compose.yml`, and socket-free `actix_web::test` suites.
- **ELI10 Teaching Mode:** clear analogies and Mermaid diagrams for onboarding beginners and teams.

## Repository Layout

```text
actix-pro-skills/
├── README.md
├── LICENSE
├── .gitignore
└── skills/
    └── actix-pro-skills/
        ├── SKILL.md
        ├── references/
        │   ├── 01-architecture-and-core.md
        │   ├── 02-routing-extractors-errors.md
        │   ├── 03-middleware-and-security.md
        │   ├── 04-protocols-and-realtime.md
        │   ├── 05-opaque-database-turso.md
        │   ├── 06-otel-and-observability.md
        │   └── 07-docker-shipping-and-testing.md
        ├── assets/
        │   ├── Cargo.toml.template
        │   ├── Dockerfile.template
        │   ├── dockerignore.template
        │   ├── docker-compose.yml.template
        │   ├── otel-collector-config.yaml.template
        │   └── grafana-actix-overview.json
        └── scripts/
            └── verify_actix_project.sh
```

## Verify a Project With the Bundled Script

```bash
bash skills/actix-pro-skills/scripts/verify_actix_project.sh /path/to/your-actix-project
```

The script is read-only/local (no network calls, no destructive edits). It checks `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, flags `std::env::set_var` in tests, flags direct `libsql` crate usage outside `src/db/`, `.dockerignore` deny-all hygiene, and `docker compose config -q`.

## License

[MIT](./LICENSE) © 2026 Aryagorjipour
