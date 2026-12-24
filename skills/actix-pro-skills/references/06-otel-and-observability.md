# 06 — Full OpenTelemetry Pipeline (Traces, Metrics, Logs -> Collector -> Grafana)

## Verified Compatible Crate Matrix
Core `opentelemetry*` crates **must share the exact same minor version**. `tracing-opentelemetry` leads by one minor version, and `tracing-actix-web` enables the matching feature flag:

```toml
tracing = "0.1"
tracing-subscriber = { version = "0.3", features = ["env-filter", "fmt", "registry"] }
tracing-actix-web = { version = "0.7", features = ["opentelemetry_0_33"] }
tracing-opentelemetry = "0.34"
opentelemetry = { version = "0.33", features = ["trace", "metrics", "logs"] }
opentelemetry_sdk = { version = "0.33", features = ["rt-tokio", "trace", "metrics", "logs"] }
opentelemetry-otlp = { version = "0.33", default-features = false, features = ["http-proto", "reqwest-blocking-client", "reqwest-rustls", "trace", "metrics", "logs"] }
opentelemetry-appender-tracing = "0.33"
```

## Five Critical OTel Traps (Already Solved Here!)
1. **`PeriodicReader` requires `reqwest-blocking-client`** (NOT async `reqwest-client`!): `PeriodicReader` runs on a dedicated sync thread. Pair `http-proto` + `reqwest-blocking-client` + `reqwest-rustls` so it works cleanly inside `#[actix_web::main]` with zero OpenSSL dependency.
2. **Full HTTP endpoint suffixes**: `WithExportConfig::with_endpoint(...)` on the HTTP builder expects `/v1/traces`, `/v1/metrics`, and `/v1/logs` appended explicitly to `OTEL_EXPORTER_OTLP_ENDPOINT.trim_end_matches('/')`.
3. **`stdout_layer` MUST be attached FIRST on `tracing_subscriber::registry()`**: `Filtered<fmt::Layer, EnvFilter, Registry>` binds `S = Registry`. Ordering it after `otel_trace_layer` causes a trait bound compile error.
4. **Filter BOTH recursion AND verbose parser spans**:
   - Exclude targets starting with `opentelemetry`, `hyper`, `reqwest`, `h2`, `rustls`, `tonic` from both `otel_log_layer` and `otel_trace_layer` to prevent infinite OTLP feedback loops.
   - Apply an `EnvFilter` (`info,actix_web=info` default) to **`otel_trace_layer` too** — without it, `libsql` / `sqlite3Parser` `TRACE` events flood `db.query` spans (`droppedEventsCount: 197`).
5. **Flush on shutdown**: hold `SdkTracerProvider`, `SdkMeterProvider`, and `SdkLoggerProvider` inside `TelemetryGuard` and call `telemetry_guard.shutdown()` **after** `server.await` finishes (and also on startup DB failure).

## Request Trace Correlation (`X-Trace-Id`)
Because `TracingLogger` runs outside `request_timing_middleware`, extract the live W3C trace ID and attach it to every HTTP response:
```rust
let span_ctx = tracing::Span::current().context().span().span_context().clone();
if span_ctx.is_valid()
    && let Ok(val) = HeaderValue::from_str(&span_ctx.trace_id().to_string())
{
    res.headers_mut().insert(HEADER_TRACE_ID.clone(), val);
}
```
Also set `global::set_text_map_propagator(TraceContextPropagator::new())` for distributed `traceparent` propagation.

## Instruments & Exact Prometheus Metric Names
When pushed through OTel Collector -> Prometheus (`grafana/otel-lgtm`), dot-names normalize to snake_case:

| OTel Instrument | Unit / Type | Prometheus Series Name |
| :--- | :--- | :--- |
| `http.server.request.count` | Counter | `http_server_request_count_total` |
| `http.server.request.duration` | Histogram (ms) | `http_server_request_duration_milliseconds_bucket` |
| `http.server.active_ws_connections` | UpDownCounter | `http_server_active_ws_connections` |
| `http.server.sse_streams.total` | Counter | `http_server_sse_streams_total` |
| `db.client.operation.count` | Counter | `db_client_operation_count_total` |
| `db.client.operation.duration` | Histogram (ms) | `db_client_operation_duration_milliseconds_bucket` |

Keep `OTEL_ENABLED=false` in `AppConfig::for_testing()` so `cargo test` stays instant and offline (`METRICS.get()` safely returns `None`).

## Lean Core OpenTelemetry Collector (`otel/opentelemetry-collector:latest`)
Use the **Core** image (~225 MB) instead of Contrib (~526 MB) when routing pure OTLP pipelines (`otlp` receiver, `memory_limiter`, `otlphttp`/`otlp_http`, `debug`).
- Use modern exporter-level `sending_queue.batch` instead of the deprecated `batch` processor.
- **Trap**: `max_size` MUST be `>= min_size` (default `min_size` is `8192`!). Always set both explicitly, e.g. `min_size: 64`, `max_size: 512`, `flush_timeout: 2s`.
- Config path inside Core image: `/etc/otelcol/config.yaml`.

## Grafana LGTM Backend (`grafana/otel-lgtm`)
- Built-in datasource UIDs: `prometheus`, `tempo`, `loki`, `pyroscope`.
- Provision custom dashboards by mounting `dashboards.yaml` into `/otel-lgtm/grafana/conf/provisioning/dashboards/actix-dashboards.yaml:ro` and JSON into `/otel-lgtm/grafana/conf/provisioning/dashboards/custom/`.
- Set `GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH` to open straight to your simple overview dashboard!
- Loki stream selector: `{service_name="actix-hello-world"}` (auto-correlates `trace_id` to Tempo!).
- Tempo TraceQL: `{resource.service.name="actix-hello-world"}` and `{name="db.query"}`.
- See [../assets/otel-collector-config.yaml.template](../assets/otel-collector-config.yaml.template) and [../assets/grafana-actix-overview.json](../assets/grafana-actix-overview.json).
