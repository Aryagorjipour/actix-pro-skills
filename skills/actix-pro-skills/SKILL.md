---
name: actix-pro-skills
description: >-
  Teaches, scaffolds, implements, refactors, debugs, and ships production Rust
  Actix Web 4 applications end-to-end. Use when the user asks to build or
  review an Actix Web API, routes, guards, extractors, custom responders,
  centralized errors, onion middleware (from_fn or Transform/Service), rate
  limiting, CORS, encrypted sessions, multipart uploads, static files, chunked
  streaming, Server-Sent Events (actix-sse), WebSockets (actix-ws), opaque
  database abstractions (Turso/libSQL, SQLx, Diesel), full OpenTelemetry
  (traces, metrics, logs to an OTel Collector and Grafana LGTM dashboard),
  distroless Docker packaging, socket-free integration tests, or easy-to-follow
  ELI10 explanations with Mermaid diagrams.
license: MIT
compatibility: Rust 1.85+ (edition 2024), Cargo, and optionally Docker / Docker Compose
metadata:
  author: Aryagorjipour
  version: "1.0.1"
  framework: actix-web-4
  homepage: https://github.com/Aryagorjipour/actix-pro-skills
---

# Actix Pro Skills

Use this skill to **teach**, **architect**, **implement**, **debug**, and **ship** production-grade **Actix Web 4** (Rust edition 2024) services using battle-tested patterns verified against live Cargo builds, clippy, integration tests, Turso/libSQL, OpenTelemetry Collector, Grafana LGTM, and hardened distroless Docker containers.

---

## Choose Your Operating Mode

1. **Implement / Scaffold Mode** — Building a new Actix Web app or adding a feature:
   - Start from [Cargo.toml.template](./assets/Cargo.toml.template).
   - Follow the modular layout below (`lib.rs` + `main.rs` split).
   - Read only the relevant `references/*.md` files before writing code.
   - Run [verify_actix_project.sh](./scripts/verify_actix_project.sh) before finishing.

2. **Refactor / Debug Mode** — Fixing compile errors, runtime bugs, or observability/Docker issues:
   - Check the **Quick Diagnostic Table** below first.
   - Read the matching reference file for exact crate versions and trait signatures.

3. **Teach Mode (ELI10)** — Explaining concepts clearly to learners or teams:
   - Use everyday analogies first, then show the minimal idiomatic Rust code and a Mermaid diagram:
     - `HttpServer` & Workers -> Pizza restaurant with one waiter per CPU core
     - Middleware -> Onion layers (last `.wrap()` is the outer coat hit FIRST!)
     - `web::Data<AppState>` -> Shared clipboard (`Arc`) every waiter reads safely
     - `web::block` -> Back-kitchen helper pool so waiters never freeze
     - Opaque DB layer -> Universal TV remote (app never knows the TV brand)
     - Chunked / SSE / WebSocket -> Book aloud / one-way radio / two-way walkie-talkie

---

## Canonical Project Layout

```text
my-actix-app/
├── Cargo.toml                 # Edition 2024 + release profile (lto, strip, panic=abort)
├── .env.example               # Safe defaults for local dev (never commit .env)
├── .dockerignore              # Deny-all whitelist (*)
├── Dockerfile                 # Multi-stage rust builder -> distroless nonroot runtime
├── docker-compose.yml         # Hardened app + DB + OTel Collector Core + Grafana LGTM
├── observability/
│   ├── otel-collector-config.yaml
│   └── grafana/
│       ├── provisioning/dashboards/dashboards.yaml
│       └── dashboards/actix-overview.json
├── src/
│   ├── main.rs                # --healthcheck probe, OTel init, DB connect, graceful shutdown
│   ├── lib.rs                 # configure_app + create_app! macro + middleware onion
│   ├── config.rs              # Env config + AppConfig::for_testing() (zero env mutation)
│   ├── telemetry.rs           # OTel traces + metrics + logs + TelemetryGuard shutdown
│   ├── db/
│   │   ├── mod.rs             # PUBLIC opaque traits (Database, Repository, HealthCheck)
│   │   └── turso.rs           # PRIVATE backend module (no `pub` — zero driver leakage!)
│   ├── error.rs               # thiserror AppError + ResponseError + extractor configs
│   ├── responders.rs          # Custom ApiResponse<T> Responder envelope
│   ├── state.rs               # AppState (Arc traits, AtomicU64 metrics, CancellationToken)
│   ├── extractors.rs          # Custom FromRequest extractors (RequestId, ApiClient)
│   ├── middleware/
│   │   ├── mod.rs             # CustomRootSpanBuilder + generic json_error_handler
│   │   ├── request_timing.rs  # from_fn: X-Request-Id, X-Trace-Id, latency & HTTP metrics
│   │   └── rate_limit.rs      # Transform + Service: shared 429 limiter (EitherBody)
│   └── routes/                # Focused domain/feature modules + JSON 404 fallback
└── tests/
    └── api_tests.rs           # Socket-free actix_web::test suite using :memory: DB
```

---

## Non-Negotiable Golden Rules

1. **Always split `lib.rs` and `main.rs`**: Put `configure_app` and `create_app!` (with `$crate::` hygiene) in `src/lib.rs` so `tests/` launches the exact same middleware and routes with zero open TCP ports.
2. **Create shared objects OUTSIDE `HttpServer::new(...)`**: Instantiate `AppState`, `RateLimiter`, session `Key`, `Database`, and `CancellationToken` before the factory closure; otherwise each worker gets an isolated copy.
3. **Never block async worker threads**: Offload CPU loops, sync DB drivers, and `NamedFile::open(...)` calls using `web::block(move || ...).await`.
4. **Keep the database layer strictly opaque**: Expose only trait objects and generic errors from `src/db/mod.rs`. Keep the concrete driver inside a **private** submodule (`mod turso;`) so routes, middleware, `AppState`, and tests cannot import driver types.
5. **Respect middleware onion order**: The **last** `.wrap(...)` written in code runs **first** on incoming requests. Place `NormalizePath` outermost, `TracingLogger` outside `request_timing_middleware` (so `X-Trace-Id` reads an active span), and `SessionMiddleware` innermost.
6. **Centralize errors everywhere**: Pair `thiserror` + `ResponseError` with custom `JsonConfig`/`QueryConfig`/`PathConfig` handlers, `ErrorHandlers` (for `405` on `web::resource`), and `.default_service` (for JSON `404`). Mask internal details on `5xx` responses; log full details only to server logs/OTel.
7. **Rust 2024 test safety**: Never call `std::env::set_var` in tests (`unsafe` in edition 2024). Use `AppConfig::for_testing()` and isolated `:memory:` databases.
8. **Prevent OpenTelemetry feedback loops and lost data**: Filter `opentelemetry*`, `hyper*`, `reqwest*`, `h2*`, `rustls*`, `tonic*` out of both the OTel log bridge and trace layer, attach an `EnvFilter` to the trace layer, use `reqwest-blocking-client` with `PeriodicReader`, and flush `TelemetryGuard::shutdown()` **after** `server.await`.
9. **Ship distroless, tiny, and hardened**: Use a deny-all `.dockerignore`, `[profile.release]` (`lto = "thin"`, `strip = "symbols"`, `panic = "abort"`), a built-in pure-`std` `--healthcheck` flag, `gcr.io/distroless/cc-debian12:nonroot`, `read_only: true`, `tmpfs: /tmp`, `cap_drop: [ALL]`, `no-new-privileges:true`, and localhost port bindings in Compose.

---

## Quick Diagnostic Table (Common Traps)

| Symptom | Root Cause | Fix |
| :--- | :--- | :--- |
| `ErrorHandlers<BoxBody>` mismatch in `create_app!` | `Condition<Compress>` changes body to `EitherBody<...>` | Make `build_error_handlers<B: 'static>() -> ErrorHandlers<B>` generic |
| Wrong HTTP method returns `404` instead of `405` | `#[get(...)]` falls through to `default_service` | Use `web::resource("/path").route(web::get().to(...))` |
| `NamedFile::open_async` not found | Removed/absent in `actix-files 0.7` | Wrap `NamedFile::open(path)` inside `web::block` |
| `libsql` feature `rustls` missing | `libsql 0.10` bundles TLS under `tls` | Use `features = ["core", "remote", "tls"]` |
| `PeriodicReader` fails or stalls with async HTTP client | `PeriodicReader` spawns a sync thread | Use `reqwest-blocking-client` + `reqwest-rustls` in `opentelemetry-otlp` |
| `tracing-subscriber` `Layered` trait error | `Filtered<fmt::Layer, _, Registry>` binds `S = Registry` | Attach `.with(stdout_layer)` **first** right after `registry()` |
| Huge `db.query` spans with `droppedEventsCount` | `otel_trace_layer` lacks an `EnvFilter` | Add `EnvFilter` (`info,actix_web=info`) to `otel_trace_layer` |
| `otelcol` rejects `sending_queue.batch` config | `max_size` (256) < default `min_size` (8192) | Set explicit `min_size: 64` and `max_size: 512` |
| `libsql-server` container unhealthy (`curl not found`) | Image lacks `curl`/`wget` (has `bash`) | Use `bash` `/dev/tcp/127.0.0.1/8080` probe |
| Distroless `libsql-ffi` build fails in Docker | `bindgen` needs `libclang` | Install `clang` + `libclang-dev` + `cmake` in **builder** stage only |
| `actix-session` drops cookies locally over HTTP | `cookie_secure` defaults to `true` | Make configurable: `false` locally/tests, `true` in HTTPS production |
| Tests / routes lose shared state across workers | State/limiter/key created inside `HttpServer::new` | Construct once outside closure and `.clone()` in |

---

## Progressive Disclosure Map (Read On Demand)

Read only the file(s) needed for the current task:

- **Architecture, workers, `create_app!`, `web::block`, graceful shutdown & diagrams:** [references/01-architecture-and-core.md](./references/01-architecture-and-core.md)
- **Routing, guards, `url_for`, `Either`, extractors, multipart, `NamedFile`, custom `Responder`, errors:** [references/02-routing-extractors-errors.md](./references/02-routing-extractors-errors.md)
- **Onion middleware order, `from_fn`, `Transform`+`Service`, rate limiter, CORS, sessions, security checklist:** [references/03-middleware-and-security.md](./references/03-middleware-and-security.md)
- **HTTP/1.1, HTTP/2+TLS (`rustls`), Chunked streaming, SSE (`actix-sse`), WebSockets (`actix-ws`), cookies:** [references/04-protocols-and-realtime.md](./references/04-protocols-and-realtime.md)
- **Opaque DB abstraction (`src/db/mod.rs` + private `turso.rs`), `libsql 0.10`, migrations, DB spans, swapping to SQLx/Diesel:** [references/05-opaque-database-turso.md](./references/05-opaque-database-turso.md)
- **Full OpenTelemetry 0.33 (traces, metrics, logs), Core Collector config, Grafana LGTM & dashboard metric names:** [references/06-otel-and-observability.md](./references/06-otel-and-observability.md)
- **Deny-all `.dockerignore`, distroless `Dockerfile`, hardened `docker-compose.yml`, `--healthcheck`, socket-free tests:** [references/07-docker-shipping-and-testing.md](./references/07-docker-shipping-and-testing.md)

### Bundled Templates (`assets/`)
- [assets/Cargo.toml.template](./assets/Cargo.toml.template)
- [assets/Dockerfile.template](./assets/Dockerfile.template)
- [assets/dockerignore.template](./assets/dockerignore.template)
- [assets/docker-compose.yml.template](./assets/docker-compose.yml.template)
- [assets/otel-collector-config.yaml.template](./assets/otel-collector-config.yaml.template)
- [assets/grafana-actix-overview.json](./assets/grafana-actix-overview.json)

---

## Verification Workflow

After implementing or editing an Actix Web project, run:

```bash
bash ./scripts/verify_actix_project.sh /path/to/project
```

The script checks formatting (`cargo fmt --check`), strict lints (`cargo clippy --all-targets -- -D warnings`), all tests (`cargo test`), flags unsafe `std::env::set_var` calls in tests, flags direct `libsql` crate usage outside `src/db/`, deny-all `.dockerignore`, and Compose validity (`docker compose config -q` when present). For Dockerized apps with observability, also perform the live end-to-end checks in [references/07-docker-shipping-and-testing.md](./references/07-docker-shipping-and-testing.md).
