# approck-web Architecture

## High-Level Component Map

```
+-------------------------------------------------------------+
|                        Application                          |
|  implements App trait:                                       |
|    - auth()              -> authenticate requests            |
|    - webserver_route()   -> route to handlers                |
|    - handle_api()        -> handle WebSocket RPC calls       |
|    - webserver_handle_error() -> custom error pages          |
|    - request_certificate()    -> TLS cert management         |
+----------------------------+--------------------------------+
                             | implements
                             v
+-------------------------------------------------------------+
|                     lib.rs (App trait)                       |
|  - App trait definition (the contract)                       |
|  - Module struct (host, port, tls_mode, domain)             |
|  - Identity trait (web_usage, api_usage)                    |
|  - init() -> sets up rustls crypto provider                  |
|  - start() -> spawns web server background task              |
|  - Re-exports: Request, Response, WebSocket types, macros   |
+----------------------------+--------------------------------+
                             | calls
                             v
```

## Request Lifecycle (TCP to Response)

```
  Internet
     |
     v
+----------+    TLS?     +------------------------------------------+
| TCP      |----YES----->| tls.rs: serve_tls()                     |
| Listener |              |                                          |
|          |              |  1. Accept TCP connection                 |
|(serve.rs)|              |  2. LazyConfigAcceptor -> ClientHello    |
|          |              |  3. Extract server_name (SNI)            |
|          |              |  4. Is ALPN "acme-tls/1"?                |
|          |              |     YES -> app.request_tls_alpns_        |
|          |              |           challenge_response()           |
|          |              |           (ACME certificate challenge)   |
|          |              |     NO  -> app.request_certificate()     |
|          |              |           (retry loop with backoff)      |
|          |              |  5. TLS handshake (h2 / http/1.1)       |
|          |              |  6. Serve with Hyper                     |
|          |              +--------------------+---------------------+
|          |                                   |
|          |----NO (plain HTTP)----+           |
+----------+                       |           |
                                   v           v
                    +-----------------------------------------+
                    | serve.rs: serve()                        |
                    |                                          |
                    |  Loop: accept connections                |
                    |    -> tokio::spawn per connection        |
                    |    -> Hyper service (with upgrade support)|
                    |    -> calls handle_request()             |
                    +------------------+----------------------+
                                       |
                                       v
                    +-----------------------------------------+
                    | handle_request.rs: handle_request()      |
                    |                                          |
                    |  1. hyper::Request -> Request            |
                    |     (extract session token, gen UUID)    |
                    |  2. Create tracing span                  |
                    |     (uuid, ip, method, uri, session)     |
                    |  3. catch_unwind {                       |
                    |       app.webserver_route(&mut req)      |
                    |     }                                    |
                    |  4. On error ->                          |
                    |       app.webserver_handle_error()       |
                    |  5. Response -> hyper::Response           |
                    |  6. Set session cookie (3650 day expiry) |
                    |  7. Log response metadata                |
                    +------------------+----------------------+
                                       |
                    +------------------+------------------+
                    |                                      |
                    v                                      v
          +-----------------+                  +---------------------+
          |  Normal HTTP     |                  |  WebSocket Upgrade   |
          |  Response        |                  |  (request.rs:        |
          |                  |                  |   upgrade_to_        |
          |  response.rs:    |                  |   websocket)         |
          |  - HTML          |                  |                      |
          |  - JSON          |                  |  websocket.rs:       |
          |  - Redirect      |                  |  upgrade_to_ws()     |
          |  - Stream        |                  |  -> spawn handler    |
          |  - Bytes/CSS/JS  |                  |  -> return upgrade   |
          |  - NotFound      |                  |    response          |
          |  - Raw           |                  +----------+-----------+
          |  - Proxy result  |                             |
          +-----------------+                             v
                                       +-----------------------------+
                                       | app_socket.rs: websocket()   |
                                       |                              |
                                       |  Split socket into halves    |
                                       |  Send "Hello" to client      |
                                       |                              |
                                       |  +--------+  +------------+ |
                                       |  |Sender  |  |Receiver    | |
                                       |  |Task    |  |Task        | |
                                       |  |        |  |            | |
                                       |  |rx.recv |  |ws.recv()   | |
                                       |  |  |     |  |  |         | |
                                       |  |encode  |  |parse JSON  | |
                                       |  |to JSON |  |  |         | |
                                       |  |  |     |  |dispatch:   | |
                                       |  |ws.send |  |            | |
                                       |  |        |  | Ping->Pong | |
                                       |  |        |  |            | |
                                       |  |   <----+--| ApiInvoke  | |
                                       |  |  mpsc  |  |  | acquire | |
                                       |  |  chan   |  |    semaphr | |
                                       |  |        |  |  | spawn   | |
                                       |  |        |  |    handler | |
                                       |  |        |  |            | |
                                       |  |        |  | ApiInflow  | |
                                       |  |        |  |  -> forward| |
                                       |  |        |  |    to      | |
                                       |  |        |  |    handler | |
                                       |  +--------+  +------------+ |
                                       |                              |
                                       |  try_join!(sender, receiver) |
                                       +------------------------------+
```

## WebSocket RPC Detail (app_socket.rs)

```
    Client                                    Server
      |                                          |
      |<-------- Hello --------------------------| (on connect)
      |                                          |
      |-- ApiInvoke {uuid, api, data} --------->|
      |                                          +- create inflow/outflow channels
      |                                          +- acquire semaphore (max 32)
      |                                          +- tokio::spawn {
      |                                          |    app.handle_api(
      |                                          |      identity, api, data,
      |<-------- ApiOutflow {data} --------------|      outflow_sender,  <- streaming to client
      |<-------- ApiOutflow {data} --------------|      inflow_receiver  <- streaming from client
      |                                          |    )
      |-- ApiInflow {data, replyto=uuid} ------>|  -> forwarded to inflow_receiver
      |-- ApiInflow {data, replyto=uuid} ------>|
      |                                          |    returns payload
      |<-------- ApiReturn {data, replyto} ------|  }
      |                                          +- drop semaphore permit
      |                                          |
      |-- Ping -------------------------------->|
      |<-------- Pong --------------------------|
```

## Supporting Components

```
+------------------+  +------------------+  +----------------------+
| request.rs       |  | response.rs      |  | proxy.rs             |
|                  |  |                  |  |                      |
| Request struct:  |  | Response enum:   |  | Proxy builder:       |
| - parts (uri,    |  | - HTML           |  | - with_header()      |
|   method, hdrs)  |  | - JSON           |  | - set_query_param()  |
| - body           |  | - Redirect       |  | - stream() / fetch() |
| - remote_address |  | - Stream         |  |                      |
| - session_token  |  | - Bytes/CSS/JS   |  | Uses reqwest under   |
| - request_uuid   |  | - NotFound       |  | the hood with        |
|                  |  | - Raw            |  | buffered streaming   |
| Methods:         |  | - WebSocket-     |  | and backpressure     |
| - read_body_*()  |  |   Upgrade        |  +----------------------+
| - path_chunks()  |  | - Empty          |
| - auth_bearer()  |  | - SVG            |  +----------------------+
| - query_pairs()  |  |                  |  | standard_handle_     |
| - proxy_to()     |  | Cache helpers:   |  | error.rs             |
| - upgrade_to_    |  | - static (1yr)   |  |                      |
|   websocket()    |  | - dynamic        |  | Fallback error       |
+------------------+  |   (no-cache)     |  | renderer: 500 +     |
                      +------------------+  | error UUID + details |
                                            +----------------------+
+------------------+  +------------------+
| frame.rs         |  | macros/          |
|                  |  |                  |
| Frame enum:      |  | make_run_        |
| - Data(Bytes)    |  | function!:       |
| - Trailers       |  | Spawns task in   |
|   (HeaderMap)    |  | infinite loop    |
|                  |  | with exponential |
| Used by Stream   |  | backoff on panic |
| responses        |  | /error           |
+------------------+  +------------------+
```

## Key Design Points

- **App trait is the contract** -- applications implement routing, auth, error handling, and WebSocket APIs by implementing trait methods
- **Panic safety** -- `handle_request` wraps `webserver_route` in `catch_unwind` so a panicking handler won't crash the server
- **Session tokens** -- auto-generated 64-hex-char tokens set as HTTP-only cookies with ~10 year expiry
- **TLS is lazy** -- `LazyConfigAcceptor` extracts SNI before deciding which certificate to use, enabling multi-domain serving and ACME challenges
- **WebSocket backpressure** -- semaphore caps concurrent in-flight API handlers at 32 per connection
- **Streaming** -- both proxy responses and WebSocket use channel-based streaming with backpressure
