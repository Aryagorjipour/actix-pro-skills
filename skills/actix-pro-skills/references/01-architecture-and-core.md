# 01 — Architecture, Core Lifecycle & Graceful Shutdown

## ELI10 Mental Model (Use When Teaching)
- **`HttpServer`** = restaurant building accepting connections at `host:port`.
- **Worker Threads** = waiters (default: **1 per CPU core**), each running an isolated single-threaded async event loop (`actix-rt` on Tokio).
- **`App`** = the menu & route tree; `HttpServer::new(move || ...)` is a **factory closure** called once **per worker**.
- **`web::Data<AppState>`** = shared `Arc` clipboard so all workers share config, DB handles, counters, and shutdown tokens.
- **`web::block`** = back-kitchen helper thread pool for CPU-heavy or blocking calls so waiters never freeze.

```mermaid
flowchart TD
    Clients["Clients (HTTP/1.1, HTTP/2, WS, SSE)"] --> Srv["HttpServer"]
    Shared["Created OUTSIDE closure: web::Data<AppState>, RateLimiter, Session Key, CancellationToken"]
    Srv --> W1["Worker 1 (Event Loop)"]
    Srv --> WN["Worker N (1 per CPU core)"]
    Shared -.->|"Arc::clone"| A1["App 1"]
    Shared -.->|"Arc::clone"| AN["App N"]
    W1 --> A1
    WN --> AN
    A1 --> Pool["Blocking Thread Pool (web::block)"]
    AN --> Pool
```

## Split `lib.rs` and `main.rs` (Testability Pattern)
Always keep app assembly in `src/lib.rs` so `tests/*.rs` launches the exact same middleware and routes without binding a TCP port:
- `pub fn configure_app(cfg: &mut web::ServiceConfig)` — registers `JsonConfig`, `QueryConfig`, `PathConfig`, `PayloadConfig`, `MultipartFormConfig`, and `routes::configure_routes`.
- `#[macro_export] macro_rules! create_app!($state, $rate_limiter, $session_key)` — builds `App::new()` with `$crate::...` hygiene so callers in `src/main.rs` and `tests/api_tests.rs` need zero internal middleware crate imports.

```rust
#[macro_export]
macro_rules! create_app {
    ($state:expr, $rate_limiter:expr, $session_key:expr) => {{
        let state_data = $state;
        let enable_compression = state_data.config.enable_compression;
        let cookie_secure = state_data.config.cookie_secure;

        ::actix_web::App::new()
            .app_data(state_data)
            .configure($crate::configure_app)
            .wrap($crate::build_session_middleware($session_key, cookie_secure))
            .wrap(::actix_web::middleware::Condition::new(
                enable_compression,
                ::actix_web::middleware::Compress::default(),
            ))
            .wrap($crate::build_error_handlers())
            .wrap($rate_limiter)
            .wrap($crate::build_default_headers())
            .wrap($crate::build_cors())
            .wrap(::actix_web::middleware::from_fn(
                $crate::middleware::request_timing_middleware,
            ))
            .wrap(::tracing_actix_web::TracingLogger::<
                $crate::middleware::CustomRootSpanBuilder,
            >::new())
            .wrap(::actix_web::middleware::NormalizePath::new(
                ::actix_web::middleware::TrailingSlash::Trim,
            ))
    }};
}
```

## Critical Rule: Shared State Outside `HttpServer::new`
Instantiate these **once** before `HttpServer::new(move || ...)`:
1. `Database::connect(&config.database).await`
2. `CancellationToken::new()`
3. `RateLimiter::new(max_requests, window)`
4. `Key::generate()` (or load a persistent 64-byte secret from env/secrets manager in production!)
5. `web::Data::new(AppState::new(config, database, shutdown_token.clone()))`

Creating them **inside** the closure gives every worker a separate copy — breaking shared rate limits, sessions, and shutdown coordination.

## Graceful Shutdown for HTTP + WebSockets + SSE
Long-lived connections (WebSockets, SSE) do not finish naturally when `SIGTERM` arrives. Call `.disable_signals()` on `HttpServer` so your listener notifies `CancellationToken` **before** calling `server_handle.stop(true).await`, and flush `TelemetryGuard::shutdown()` **after** `server.await`:

```mermaid
sequenceDiagram
    participant OS as OS (Ctrl+C / SIGTERM)
    participant Main as Signal Listener
    participant Token as CancellationToken
    participant Live as WS / SSE Tasks
    participant Srv as HttpServer Handle
    participant OTel as TelemetryGuard

    OS->>Main: SIGINT / SIGTERM
    Main->>Token: token.cancel()
    Token-->>Live: Close(Away) / SSE "shutdown"
    Main->>Srv: stop(true).await
    Srv-->>Main: Drained (up to SHUTDOWN_TIMEOUT_SECS)
    Main->>OTel: shutdown() (flush final spans/metrics/logs)
```

Also set `.keep_alive(Duration::from_secs(75))`, `.client_request_timeout(Duration::from_secs(10))`, and `.shutdown_timeout(config.shutdown_timeout_secs)`.

## Never Block Async Workers (`web::block`)
Offload synchronous CPU loops, blocking DB drivers (Diesel/rusqlite), and blocking file opens (`NamedFile::open`) onto the dedicated thread pool:

```rust
let result = web::block(move || count_primes_up_to(limit))
    .await
    .map_err(|err| AppError::Internal(format!("Blocking pool error: {err}")))?;
```

Notice the double `Result` when the closure itself returns `Result`: outer error = pool failure (`BlockingError`), inner error = your domain/IO error.
