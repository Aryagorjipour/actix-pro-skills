# 02 — Routing, Extractors, Files, Custom Responders & Centralized Errors

## Routing Patterns & The `405` Gotcha
- **Attribute macros** (`#[get("/hello")]`, `#[post("")]`) — concise for handlers, **BUT** wrong HTTP methods (e.g. `DELETE /hello`) fall through to the app's `.default_service` (`404`) rather than returning `405 Method Not Allowed`.
- **`web::resource("/named/{section}/{item}").name("named_item").route(web::get().to(handler))`** — matches the path first, so wrong methods automatically produce `405 Method Not Allowed` (which `ErrorHandlers` formats as JSON!).
- **Guards (`guard::fn_guard`)** — register a guarded route before its fallback; first match wins:
  ```rust
  .route("/vip", web::get()
      .guard(guard::fn_guard(|ctx| {
          ctx.head().headers().get("x-vip-pass").is_some_and(|v| v == "golden-ticket")
      }))
      .to(vip_lounge))
  .route("/vip", web::get().to(regular_lobby))
  ```
- **Reverse URLs** — name resources with `.name("named_item")` and generate links via `req.url_for("named_item", ["toys", "lego"])` instead of hardcoding URLs.
- **Branching responses** — return `web::Either::Left(plain_text)` or `web::Either::Right(api_json)` when a handler returns two distinct `Responder` types.
- **JSON 404 fallback** — `.default_service(web::to(not_found_handler))` where `async fn not_found_handler(req: HttpRequest) -> Result<HttpResponse, AppError>` returns `Err(AppError::NotFound(...))`. (Note: `AppError` does not implement `Responder`, so return `Result<HttpResponse, AppError>`!)

## Built-in Extractors & File Handling
- `web::Path<T>`, `web::Query<T>`, `web::Json<T>`, `web::Form<T>`, `web::Bytes`
- **Multipart uploads (`actix-multipart 0.8`)**: use `#[derive(MultipartForm)]` with `Text<String>`, `Option<actix_multipart::form::bytes::Bytes>`, and `TempFile` (streams to `/tmp` and auto-deletes on drop!). Set per-field `#[multipart(limit = "...")]` and global `MultipartFormConfig::default().total_limit(...)`.
  - Remember: in hardened read-only Docker containers, mount `tmpfs: /tmp:rw,noexec,nosuid,size=64m` so `TempFile` works cleanly!
- **Static files (`actix-files 0.7`)**:
  - Directory serving: `Files::new("/static", project_path("static"))`.
  - Single file: **`actix-files 0.7` uses `NamedFile::open` (NOT `open_async`)**. Wrap it in `web::block`:
    ```rust
    let path = project_path("static/index.html");
    web::block(move || NamedFile::open(path))
        .await
        .map_err(|err| AppError::Internal(format!("Blocking pool error: {err}")))?
        .map_err(|err| AppError::NotFound(format!("File not found: {err}")))
    ```
  - Resolve paths relative to `CARGO_MANIFEST_DIR` with fallback to relative path so both `cargo test` and compiled Docker binaries find `static/`.

## Custom Extractors (`FromRequest`)
- **`RequestId`**: reads `RequestId` stored in `req.extensions()` by middleware.
- **`ApiClient`**: reads `web::Data<AppState>` via `req.app_data`, verifies `X-API-Key` header OR `demo_token` cookie, returns `ready(Err(AppError::Unauthorized(...)))` when missing/invalid.
- Pitfall: never consume `payload` twice (in middleware and handler) without putting bytes back.

## Custom Responder (`Responder`)
Wrap successful JSON responses in a uniform envelope:
```rust
#[derive(Debug, Serialize)]
pub struct ApiResponse<T: Serialize> {
    pub ok: bool,
    pub message: String,
    pub data: T,
    #[serde(skip)]
    status: StatusCode,
}
```
Provide constructors `ApiResponse::ok(data)`, `ApiResponse::created(data)`, and `ApiResponse::with_message(status, msg, data)`.

## 4-Layer Centralized Error Architecture
Every failure produces `{ "ok": false, "error": { "code", "kind", "message" } }`:
1. **`AppError` (`thiserror` + `ResponseError`)**: maps `BadRequest` (400), `Unauthorized` (401), `NotFound` (404), `Conflict` (409), `PayloadTooLarge` (413), `TooManyRequests` (429), `ServiceUnavailable` (503), `Internal` (500).
   - **Security rule**: log full `5xx` details via `tracing::error!`, and return a **safe generic message** to clients! Log `4xx` at `tracing::warn!`.
   - Implement `From<RepositoryError> for AppError` so opaque DB errors translate automatically.
2. **Custom extractor configs** in `configure_app`:
   - `web::JsonConfig::default().limit(64 * 1024).error_handler(...)` (maps overflow -> `413`, invalid JSON -> `400`)
   - `web::QueryConfig::default().error_handler(...)`
   - `web::PathConfig::default().error_handler(...)`
   - `web::PayloadConfig::new(2 * 1024 * 1024)`
3. **`ErrorHandlers`** middleware rewriting `405 Method Not Allowed` into JSON.
4. **`.default_service`** returning JSON `404`.
