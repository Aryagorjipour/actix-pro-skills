# 07 — Tiny Distroless Docker Shipping, Hardened Compose & Testing

## 1. Deny-All `.dockerignore`
Use a strict whitelist so build context stays tiny (<150 KB) and `.env`, `.git`, `target/`, `data/`, `*.db`, tests, and docs never leak into the image:
```dockerignore
*
!Cargo.toml
!Cargo.lock
!src/**
!static/**
!README.md
```

## 2. Release Binary Tuning (`Cargo.toml`)
```toml
[profile.release]
lto = "thin"
codegen-units = 1
strip = "symbols"
panic = "abort"
```

## 3. Shell-Free `--healthcheck` in `src/main.rs`
Distroless images have no `curl`, `wget`, or shell. Intercept `--healthcheck` at the top of `fn main()` before starting Tokio/Actix and probe `127.0.0.1:{PORT}/health` using pure `std::net::TcpStream::connect_timeout`:
```rust
fn main() -> std::io::Result<()> {
    if std::env::args().nth(1).as_deref() == Some("--healthcheck") {
        let port = std::env::var("PORT")
            .ok()
            .and_then(|v| v.parse::<u16>().ok())
            .unwrap_or(8080);
        if run_healthcheck(port) {
            return Ok(());
        }
        std::process::exit(1);
    }
    actix_web::rt::System::new().block_on(run_server())
}
```

## 4. Multi-Stage Distroless `Dockerfile` (217 MB -> 64.9 MB)
- **Builder (`rust:1-slim-bookworm`)**:
  - Install `build-essential clang cmake libclang-dev pkg-config ca-certificates` (`libsql-ffi` uses `bindgen` -> needs `libclang-dev`!).
  - Use BuildKit cache mounts (`--mount=type=cache,target=/usr/local/cargo/registry` and `.../git`) with a dummy `Cargo.toml`/`Cargo.lock` build layer for fast cached rebuilds.
- **Runtime (`gcr.io/distroless/cc-debian12:nonroot`)**:
  - Use **`cc-debian12`**, NOT `static-debian12` (glibc dynamically linked Rust binaries need `libc`/`libgcc_s`/`libm`!).
  - Copy binary, `static/`, and `README.md` with `--chown=nonroot:nonroot`.
  - Use JSON exec form: `HEALTHCHECK ... CMD ["/app/actix-hello-world", "--healthcheck"]` and `ENTRYPOINT ["/app/actix-hello-world"]`.
  - Never use shell form in `ENTRYPOINT`/`CMD` — distroless has no `/bin/sh`.

## 5. Hardened `docker-compose.yml` Checklist
- Shared `x-logging` YAML anchor (`json-file`, `max-size: "10m"`, `max-file: "3"`).
- Dedicated bridge network (`app_net`).
- Bind host ports to `127.0.0.1:` with env overrides (`${APP_PORT:-8080}:8080`).
- Disable anonymous Grafana admin access (`GF_AUTH_ANONYMOUS_ENABLED: "false"`), require env-provided secrets (`API_KEY`, `GRAFANA_ADMIN_PASSWORD`) with `:?` syntax, and keep `restart: "no"` in local templates (users may opt into a restart policy only on their own production host).
- App & Collector hardening: `read_only: true`, `cap_drop: [ALL]`, `security_opt: [no-new-privileges:true]`, `mem_limit`, `cpus`, plus `init: true`, `stop_grace_period: 20s`, and `tmpfs: [/tmp:rw,noexec,nosuid,size=64m]` (required for `actix-multipart` `TempFile`!).
- **`libsql-server` healthcheck trap**: `ghcr.io/tursodatabase/libsql-server:latest` has **no `curl`/`wget`**, only `bash`! Use:
  ```yaml
  test:
    [
      "CMD", "bash", "-c",
      "exec 3<>/dev/tcp/127.0.0.1/8080 && printf 'GET /health HTTP/1.1\\r\\nHost: localhost\\r\\nConnection: close\\r\\n\\r\\n' >&3 && grep -q '200 OK' <&3",
    ]
  ```

## 6. Socket-Free Integration Testing (`tests/api_tests.rs`)
- Use `#[actix_web::test]`, `test::init_service(create_app!(state, limiter, key)).await`, `test::TestRequest`, `test::call_service`, `test::read_body_json`.
- Build an isolated `AppConfig::for_testing()` (never call `std::env::set_var` — `unsafe` in Rust 2024!), `Database::connect` with `":memory:"`, and fresh `RateLimiter` per test.
- Cover: `/health` (and `/health/` `NormalizePath`), `X-Request-Id`/`X-Response-Time-Ms`/security/rate-limit headers, VIP guard, `url_for`, `Either`, cookies, JSON `404` & `405` (on `web::resource`), `400`/`401`/`404`/`409`/`500` masking, malformed JSON, `Path`/`Query`/`Json`/`Form`/`Bytes`/custom auth/encrypted `Session` persistence, full Tasks CRUD + validation, multipart upload + static/README files, Chunked/SSE/blocking primes, and `429` rate limit enforcement.

## 7. Live Docker End-to-End Verification Steps
Ask the user for confirmation before starting containers, and pass required secrets (`API_KEY`, `GRAFANA_ADMIN_PASSWORD`) via `.env`.
1. `docker compose up --build` (foreground — stop cleanly with `Ctrl+C` or `docker compose down`).
2. In another shell, `docker compose ps` -> verify `app`, `turso`, `dashboard` are `healthy` and `otel-collector` is `Up` (not restarting!).
3. `curl -i http://127.0.0.1:8080/health` -> verify `200 OK`, `"database": "ok"`, and `x-trace-id`.
4. `POST` task -> `docker compose restart app` -> `GET` task (proves Turso volume persistence!) -> `PUT` -> `DELETE`.
5. `POST /api/v1/files/upload` (proves `read_only: true` + `/tmp` `tmpfs` works for `TempFile`!).
6. Check `docker logs --tail 25 actix-otel-collector` shows `Traces`, `Metrics`, and `Logs` exported with zero errors.
7. Check Grafana (`http://127.0.0.1:3000/api/health` -> `200`, and log in with `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` to check `/api/dashboards/uid/actix-web-overview`), Prometheus PromQL (`http_server_request_count_total`, `db_client_operation_count_total`), Tempo (`/api/search?q={name="db.query"}` -> 2-span traces), and Loki (`{service_name="actix-hello-world"}`).
