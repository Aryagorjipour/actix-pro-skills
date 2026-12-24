# 05 — Opaque Database Abstraction (Turso / libSQL Hidden Behind Traits)

## Core Rule: Never Expose the Database Driver
Design `src/db/` like a **universal TV remote** — callers press `list`, `get`, `create`, `update`, `delete`, and `ping` without knowing whether the backend is Turso/libSQL, PostgreSQL, or SQLite!

Enforce this with **Rust module visibility**:
- `src/db/mod.rs` (**PUBLIC**):
  - `pub struct Task` (domain model)
  - `pub enum RepositoryError` (`NotFound`, `InvalidData`, `Unavailable`, `QueryFailed`) — zero vendor errors!
  - `#[async_trait] pub trait TaskRepository: Send + Sync`
  - `#[async_trait] pub trait DatabaseHealth: Send + Sync` (`async fn ping(&self) -> Result<(), RepositoryError>`)
  - `pub struct Database` (opaque struct with **private** `Arc<dyn TaskRepository>` and `Arc<dyn DatabaseHealth>` fields, exposing only `Database::connect(&DatabaseConfig)`, `.tasks()`, `.health()`)
  - **`mod turso;`** — **STRICTLY PRIVATE (NO `pub`)!**
- `src/db/turso.rs` (**PRIVATE**):
  - Holds `struct TursoStore { _db: LibSqlDatabase, conn: Connection }` (`_db` stays alive so local/in-memory DBs persist across calls!).
  - Zero `libsql` types, errors, or brand strings appear in any public signature, route, `AppState`, `/health` JSON, or test!

## Dependency Configuration (`libsql 0.10`)
```toml
async-trait = "0.1"
libsql = { version = "0.10", default-features = false, features = ["core", "remote", "tls"] }
```
**Pitfall**: `libsql 0.10` does **NOT** have a separate `rustls` feature — TLS is bundled under `tls`.

## Generic Connection Modes (`DATABASE_URL` + `DATABASE_AUTH_TOKEN`)
Inside private `turso::connect(config)`:
- `":memory:"` or `"memory"` -> `Builder::new_local(":memory:")` (used in `AppConfig::for_testing()` so tests exercise real SQL!)
- `"http://..."`, `"https://..."`, `"libsql://..."` -> `Builder::new_remote(url, token)` (used in Docker Compose with `http://turso:8080` or Turso Cloud!)
- `"file:./data/app.db"` (or plain path) -> auto-creates parent directories via `std::fs::create_dir_all`, then `Builder::new_local(file_path)`.

## Schema Migrations, Parameterized SQL & Observability
1. Run idempotent `CREATE TABLE IF NOT EXISTS ...` on startup.
2. Seed starter rows **only** when `SELECT COUNT(*) == 0`.
3. Always use parameterized queries (`params![id_str, title, done, now]`) — never string-interpolate user input!
4. Wrap every query in a helper that creates a child OpenTelemetry client span and records DB metrics:
   ```rust
   async fn instrument_op<T, F>(op_name: &'static str, fut: F) -> Result<T, RepositoryError>
   where
       F: std::future::Future<Output = Result<T, RepositoryError>>,
   {
       let span = tracing::info_span!(
           "db.query",
           otel.kind = "client",
           db.operation.name = op_name,
           db.collection.name = "tasks",
       );
       let started = Instant::now();
       let result = fut.instrument(span).await;
       let elapsed_ms = started.elapsed().as_secs_f64() * 1000.0;
       let status = if result.is_ok() { "ok" } else { "error" };
       telemetry::record_db_operation(op_name, status, elapsed_ms);
       result
   }
   ```
5. In `GET /health`, call `state.db_health.ping().await`: return `200 OK` (`"database": "ok"`) when healthy or `503 Service Unavailable` (`"database": "unavailable"`) when down.

## Swapping to Another Database Later
Because `src/state.rs` and `src/routes/*.rs` only depend on `Arc<dyn TaskRepository>` and `Arc<dyn DatabaseHealth>`:
- **PostgreSQL (`sqlx`)**: add private `mod postgres;` implementing `TaskRepository` + `DatabaseHealth` with `sqlx::PgPool` and flip `Database::connect`. Zero route or test changes!
- **Sync DB (`diesel` / `rusqlite`)**: add private `mod sqlite;` running queries inside `web::block(move || ...).await`. Zero route or test changes!
