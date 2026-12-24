# 03 — Middleware Onion Order, Rate Limiting, Sessions & Security

## The Onion Model (Last `.wrap()` Runs FIRST!)
```mermaid
flowchart LR
    Req["Incoming Request"] --> L1["1. NormalizePath (Trim)"]
    L1 --> L2["2. TracingLogger (Root Span)"]
    L2 --> L3["3. from_fn (Timing, X-Request-Id, X-Trace-Id)"]
    L3 --> L4["4. Cors"]
    L4 --> L5["5. DefaultHeaders (Security)"]
    L5 --> L6["6. RateLimiter (Transform/Service)"]
    L6 --> L7["7. ErrorHandlers (JSON 405)"]
    L7 --> L8["8. Condition<Compress>"]
    L8 --> L9["9. SessionMiddleware"]
    L9 --> H["Route Handler"]
    H --> Out["Response walks back OUT (9 -> 1)"]
```

Why this order matters:
- `NormalizePath` is **outermost** so `/health/` matches `/health` before tracing/routing.
- `TracingLogger` sits **outside** `request_timing_middleware` so `tracing::Span::current().context()` already contains the active OpenTelemetry `trace_id` when stamping `X-Trace-Id`!
- `Cors` runs before `RateLimiter` so preflight `OPTIONS` replies cleanly.

## Two Custom Middleware Patterns

### 1. Modern `middleware::from_fn` (Recommended Default)
Use for request IDs, timing, header injection, simple auth checks, and metrics:
```rust
pub async fn request_timing_middleware(
    req: ServiceRequest,
    next: Next<impl MessageBody>,
) -> Result<ServiceResponse<impl MessageBody>, Error> {
    // pre-process: mint/read X-Request-Id, store in req.extensions_mut()
    let mut res = next.call(req).await?;
    // post-process: record OTel metrics, insert X-Request-Id, X-Response-Time-Ms, X-Trace-Id
    Ok(res)
}
```

### 2. Classic `Transform` + `Service` (Stateful / Shared / Early Return)
Use when middleware owns shared cross-worker state (e.g., `Arc<Mutex<HashMap<String, (u32, Instant)>>>` rate-limit buckets) or short-circuits with `EitherBody<B>`:
- Call `forward_ready!(service);` to preserve backpressure.
- Return `req.into_response(resp).map_into_right_body()` on `429 Too Many Requests` (with `X-RateLimit-Limit`, `X-RateLimit-Remaining: 0`, `Retry-After`).
- Forward allowed requests and finish with `res.map_into_left_body()`.

## The `ErrorHandlers<B>` Type Mismatch Trap
When `Condition<Compress>` sits inside `ErrorHandlers`, the inner response body is `EitherBody<...>`, NOT `BoxBody`.
Always define your builder generically:
```rust
pub fn build_error_handlers<B: 'static>() -> ErrorHandlers<B> {
    ErrorHandlers::new().handler(
        StatusCode::METHOD_NOT_ALLOWED,
        middleware::json_error_handler,
    )
}
```

## Sessions (`actix-session 0.12`, `cookie-session`)
- Build `Key::generate()` (or load persistent 64-byte key from env/secrets manager in production) **outside** `HttpServer::new(...)`.
- Configure `.cookie_http_only(true)`, `.cookie_same_site(SameSite::Lax)`, and `.cookie_secure(cookie_secure)`.
- **Trap**: `cookie_secure` defaults to `true`! Over plain `http://127.0.0.1` in local dev/tests, browsers and test clients drop the cookie unless you pass `false`. ALWAYS set `COOKIE_SECURE=true` in HTTPS production!
- `CookieSessionStore` caps encrypted payloads around ~4 KB; switch to `RedisSessionStore` for larger multi-node session state.

## Production Security Checklist
- [ ] HTTPS/TLS enabled (via `rustls` ALPN or reverse proxy Caddy/Nginx).
- [ ] `COOKIE_SECURE=true` + persistent 64-byte session key from secrets manager.
- [ ] Strict CORS: replace `allow_any_origin()` with explicit `.allowed_origin("https://your-app.com")`.
- [ ] Security headers (`DefaultHeaders`): `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer` (+ `Strict-Transport-Security` on HTTPS).
- [ ] Payload limits (`JsonConfig`, `PayloadConfig`, `MultipartFormConfig`) & HTTP timeouts (`keep_alive`, `client_request_timeout`).
- [ ] Distributed rate limiting (e.g., Redis) if running multiple replicas behind a load balancer.
- [ ] Real auth (JWT/OAuth2/Argon2) — never ship demo API keys.
- [ ] Mask all `5xx` internal details in API responses.
