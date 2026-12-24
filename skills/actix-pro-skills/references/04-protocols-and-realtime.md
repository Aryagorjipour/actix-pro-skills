# 04 — Protocols & Real-Time Streaming

## Protocol Picker Table (ELI10 + Production)

| Protocol | Analogy | Direction | Connection | Best For | Actix API / Crate |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **HTTP/1.1** | Postcard | Request -> Reply | Short / keep-alive | REST APIs, forms, HTML | `actix-web` |
| **HTTP/2 + TLS** | Multi-lane highway | Multiplexed | Long TCP+TLS | Fast APIs over HTTPS | `actix-web` + `rustls-0_23` |
| **Chunked Streaming** | Reading a book aloud | Server -> Client (1 body) | Until final chunk | Downloads, token streams | `HttpResponse::streaming` |
| **SSE** (`text/event-stream`) | One-way radio | Server -> Client (named events) | Long (auto-reconnects!) | Live feeds, notifications | `actix-sse 0.4` |
| **WebSockets** | Two-way walkie-talkie | Full-duplex | Long until closed | Chat, games, collab | `actix-ws 0.5` |

## HTTP/2 & TLS Setup
Actix Web automatically negotiates HTTP/2 via ALPN when bound with TLS:
- Enable `rustls-0_23` feature on `actix-web` and use `.bind_rustls_0_23(("0.0.0.0", 443), tls_config)?`, **or** terminate TLS at Caddy / Nginx / cloud load balancer in front of HTTP Actix.

## Chunked Transfer Encoding
Actix automatically sends `Transfer-Encoding: chunked` when you return `HttpResponse::Ok().content_type("text/plain; charset=utf-8").streaming(stream)` where `stream` yields `Result<web::Bytes, actix_web::Error>`. Clamp query parameters (`count`, `delay_ms`) to prevent abuse.

## Server-Sent Events (`actix-sse 0.4`)
Use `actix-sse` (graduated from `actix-web-lab`):
- Create `tokio::sync::mpsc::channel(16)` and spawn a producer task.
- Send optional `sse::Event::Comment("connected".into())` and structured events `sse::Data::new(json).event("tick").id(step.to_string()).into()`.
- Use `tokio::select!` with `shutdown.cancelled()` to push a final `"shutdown"` event and exit cleanly.
- Break immediately if `tx.send(...).await.is_err()` (client disconnected early).
- Return:
  ```rust
  sse::Sse::from_infallible_receiver(rx)
      .with_keep_alive(Duration::from_secs(15))
      .with_retry_duration(Duration::from_secs(3))
  ```
- Record `telemetry::sse_stream_started()` metric.

```mermaid
sequenceDiagram
    participant B as Browser (EventSource)
    participant S as Actix (actix-sse)
    B->>S: GET /api/v1/realtime/sse
    S-->>B: 200 OK (text/event-stream)
    S-->>B: : connected
    S-->>B: id: 1 / event: tick / data: {...}
    S-->>B: event: shutdown / data: {"reason":"server shutting down"}
```

## WebSockets (`actix-ws 0.5`)
Prefer modern async `actix-ws` over legacy actor-based `actix-web-actors`:
1. Call `let (response, mut session, msg_stream) = actix_ws::handle(&req, body)?;`
2. Stitch fragmented frames safely:
   ```rust
   let mut stream = msg_stream
       .aggregate_continuations()
       .max_continuation_size(64 * 1024);
   ```
3. Track active count via `AtomicU64` + `telemetry::ws_connection_opened()` / `ws_connection_closed()`.
4. Spawn on `actix_web::rt::spawn(...)` so HTTP `101 Switching Protocols` returns immediately.
5. Loop with `tokio::select!` over:
   - `shutdown.cancelled()` -> `session.close(Some(CloseReason { code: CloseCode::Away, description: Some("Server shutting down".into()) })).await`
   - `heartbeat.tick()` (15s `interval` with `MissedTickBehavior::Delay`) -> `session.ping(b"heartbeat").await`
   - `stream.next()` -> handle `AggregatedMessage::{Text, Binary, Ping, Pong, Close}` and log protocol errors cleanly.

```mermaid
sequenceDiagram
    participant C as Client
    participant S as Actix (actix-ws)
    C->>S: GET /ws (Upgrade: websocket)
    S-->>C: 101 Switching Protocols
    C->>S: Text: "/ping"
    S-->>C: Text: "pong!"
    S-->>C: Ping("heartbeat")
    C->>S: Pong("heartbeat")
    C->>S: Close
    S-->>C: Close
```

## Body Formats & Cookies
- `application/json` -> `web::Json<T>`
- `application/x-www-form-urlencoded` -> `web::Form<T>`
- `multipart/form-data` -> `MultipartForm<T>` (`actix-multipart`)
- Raw bytes -> `web::Bytes` / `web::Payload`
- **Plain cookies** are user-readable (always add `HttpOnly` + `SameSite::Lax` + `Secure` in HTTPS prod). **Encrypted sessions** (`actix-session`) hide & authenticate contents using the server's secret `Key`.
