//! S9 — the client half of the wire contract (compiled only for `feature = "client"`).
//!
//! Two types, two jobs:
//!
//! * [`ServerApi`] speaks the whole HTTP API — URL building, bearer token, JSON
//!   encode/decode, status handling. Some of what it exposes (shifts, export) is
//!   not a storage operation at all, which is exactly why it is its own type.
//! * [`RemoteRepository`] adapts the seven `Repository` methods onto `ServerApi`
//!   so `EventBus`, `ShiftManager`, and `load_patient_note` can talk to the server
//!   without knowing a network is involved.
//!
//! Nothing here decides *policy* — when to publish, when to snapshot, how to
//! replay. That already lives in `er-app`; S9 only moves the existing storage
//! calls across HTTP.

use er_domain::{NoteEvent, PatientId, PatientNote};
use er_store::repository::{Repository, StoredEvent};
use er_store::{StoreError, StoreResult};
use uuid::Uuid;

/// How many events the cursor loop asks for per request. The server clamps to
/// its own `MAX_PAGE`, so this is a request, not a promise.
const DEFAULT_PAGE_SIZE: usize = 500;

/// Decode a successful response body. One place so every endpoint reports a
/// malformed/short body the same way: a transport-class failure, because no
/// server *rejection* is involved — the server said 200 and then lied.
///
/// A body that isn't JSON at all, where the API always answers JSON, came from
/// something on the network (a captive portal's sign-in page), not the server.
async fn decode<T: serde::de::DeserializeOwned>(resp: reqwest::Response) -> StoreResult<T> {
    let json = resp
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.to_ascii_lowercase().contains("json"));
    let body = resp.bytes().await.map_err(transport_error)?;
    serde_json::from_slice(&body).map_err(|e| {
        if json {
            StoreError::backend(e)
        } else {
            StoreError::backend(NetworkBlocked::UnexpectedBody)
        }
    })
}

/// The network, not the server, answered. Sync reports this as its own status
/// rather than "offline", so a clinician on hospital Wi-Fi learns the Wi-Fi is
/// the problem (docs/ops/hospital-network-paths.md):
///
/// * `UntrustedCertificate`: the device doesn't trust the certificate it was
///   shown. That is a TLS-inspection proxy whose root the phone doesn't trust, or
///   a captive portal answering for the API host.
/// * `Redirect`: a 3xx. The API never redirects and the client never follows
///   one, so this is a portal or proxy steering the request elsewhere.
/// * `UnexpectedBody`: a success status carrying something other than JSON.
/// * `SignInRequired`: HTTP 511, the status RFC 6585 defines for captive portals.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NetworkBlocked {
    UntrustedCertificate,
    Redirect,
    UnexpectedBody,
    SignInRequired,
}

impl NetworkBlocked {
    /// The classification a `StoreError` carries, if any.
    pub fn of(error: &StoreError) -> Option<Self> {
        match error {
            StoreError::Backend(inner) => inner.downcast_ref::<Self>().copied(),
            _ => None,
        }
    }

    /// For a non-success status: the statuses only an intermediary sends us.
    fn from_status(status: reqwest::StatusCode) -> Option<Self> {
        if status.is_redirection() {
            Some(Self::Redirect)
        } else if status == reqwest::StatusCode::NETWORK_AUTHENTICATION_REQUIRED {
            Some(Self::SignInRequired)
        } else {
            None
        }
    }
}

impl std::fmt::Display for NetworkBlocked {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::UntrustedCertificate => "network blocked: untrusted certificate",
            Self::Redirect => "network blocked: redirected",
            Self::UnexpectedBody => "network blocked: unexpected response body",
            Self::SignInRequired => "network blocked: sign-in required",
        })
    }
}

impl std::error::Error for NetworkBlocked {}

/// The operating system's trust store could not be set up for this client.
#[cfg(feature = "platform-trust")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlatformTrustError;

#[cfg(feature = "platform-trust")]
impl std::fmt::Display for PlatformTrustError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("platform certificate verification is unavailable")
    }
}

#[cfg(feature = "platform-trust")]
impl std::error::Error for PlatformTrustError {}

/// A transport failure, with a rejected certificate kept distinguishable.
fn transport_error(e: reqwest::Error) -> StoreError {
    if rejected_certificate(&e) {
        StoreError::backend(NetworkBlocked::UntrustedCertificate)
    } else {
        StoreError::backend(e)
    }
}

/// Did certificate verification fail anywhere in this error's chain?
///
/// `io::Error::source` skips the error it wraps, and hyper-rustls reports a failed
/// handshake as an `io::Error` wrapping the `rustls::Error`, so look inside each
/// `io::Error` as well as following `source`.
fn rejected_certificate(e: &(dyn std::error::Error + 'static)) -> bool {
    let mut next = Some(e);
    while let Some(err) = next {
        if matches!(
            err.downcast_ref::<rustls::Error>(),
            Some(rustls::Error::InvalidCertificate(_))
        ) {
            return true;
        }
        if let Some(inner) = err
            .downcast_ref::<std::io::Error>()
            .and_then(std::io::Error::get_ref)
            && rejected_certificate(inner)
        {
            return true;
        }
        next = err.source();
    }
    false
}

pub struct ServerApi {
    /// Normalized without a trailing slash, so `url()` can always join with a
    /// leading-slash path and never produce `//v1/...`.
    base: String,
    /// Pasted dev JWT today; a Cognito access token in Phase 5. Same header either way.
    token: String,
    /// Built once and reused — the connection pool (§C8) is the entire point.
    http: reqwest::Client,
    retry_after: std::sync::atomic::AtomicU64,
}

impl ServerApi {
    /// Certificates are checked against whatever roots reqwest was built with:
    /// Mozilla's bundled list under the `bundled-roots` feature (CLI, tests).
    pub fn new(base: impl Into<String>, token: impl Into<String>) -> Self {
        Self::build(base, token, reqwest::Client::builder()).expect("static HTTP configuration")
    }

    /// The phone's client: certificates are checked by the operating system's
    /// trust store (Security.framework on iOS), so a root installed by MDM or
    /// trusted in Settings is honoured, the way Safari honours it. No pinning:
    /// pinning would break every TLS-inspecting hospital network.
    #[cfg(feature = "platform-trust")]
    pub fn with_platform_trust(
        base: impl Into<String>,
        token: impl Into<String>,
    ) -> Result<Self, PlatformTrustError> {
        use rustls_platform_verifier::BuilderVerifierExt;
        let provider = std::sync::Arc::new(rustls::crypto::ring::default_provider());
        let tls = rustls::ClientConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .and_then(|b| b.with_platform_verifier())
            .map_err(|_| PlatformTrustError)?
            .with_no_client_auth();
        Self::build(
            base,
            token,
            reqwest::Client::builder().use_preconfigured_tls(tls),
        )
        .map_err(|_| PlatformTrustError)
    }

    fn build(
        base: impl Into<String>,
        token: impl Into<String>,
        builder: reqwest::ClientBuilder,
    ) -> reqwest::Result<Self> {
        Ok(Self {
            base: base.into().trim_end_matches('/').to_owned(),
            token: token.into(),
            http: builder
                .timeout(std::time::Duration::from_secs(15))
                .connect_timeout(std::time::Duration::from_secs(5))
                .redirect(reqwest::redirect::Policy::none())
                .build()?,
            retry_after: std::sync::atomic::AtomicU64::new(60),
        })
    }

    pub async fn capture_audit(&self, patient: Uuid) -> StoreResult<crate::CaptureAuditView> {
        decode(
            self.send(
                self.http
                    .get(self.url(&format!("/v1/patients/{patient}/capture-audit/v1"))),
            )
            .await?,
        )
        .await
    }
    pub async fn save_capture_audit(
        &self,
        patient: Uuid,
        body: &crate::CaptureAuditWrite,
    ) -> StoreResult<crate::CaptureAuditView> {
        decode(
            self.send(
                self.http
                    .put(self.url(&format!("/v1/patients/{patient}/capture-audit/v1")))
                    .json(body),
            )
            .await?,
        )
        .await
    }
    pub fn retry_after_seconds(&self) -> u64 {
        self.retry_after.load(std::sync::atomic::Ordering::Relaxed)
    }
    pub fn replace_access_token(&mut self, token: String) {
        self.token = token;
    }
    pub async fn me(&self) -> StoreResult<crate::MeView> {
        decode(self.send(self.http.get(self.url("/v1/me"))).await?).await
    }
    pub async fn append_batch(
        &self,
        patient: Uuid,
        body: &crate::AppendEventsRequest,
    ) -> StoreResult<crate::AppendEventsResponse> {
        decode(
            self.send(
                self.http
                    .post(self.url(&format!("/v1/patients/{patient}/events")))
                    .json(body),
            )
            .await?,
        )
        .await
    }
    pub async fn events_page(&self, patient: Uuid, since: u64) -> StoreResult<crate::EventsPage> {
        decode(
            self.send(self.http.get(self.url(&format!(
                "/v1/patients/{patient}/events?since={since}&limit=500"
            ))))
            .await?,
        )
        .await
    }

    fn url(&self, path: &str) -> String {
        format!("{}{}", self.base, path)
    }

    /// Every call funnels through here: attach the bearer token, send, and split
    /// the two failure layers (§C8) into the two `StoreError` variants that mean
    /// different things to a caller:
    ///
    /// * no usable response at all (offline, DNS, timeout) → `Backend`
    /// * a response that says no (401/404/409/…)            → `Remote { status, .. }`
    ///
    /// The status survives translation because the *same* code means different
    /// things per endpoint: a snapshot 404 is normal ("no checkpoint, replay"),
    /// an event-upload 404 is a real error ("that patient isn't registered").
    async fn send(&self, req: reqwest::RequestBuilder) -> StoreResult<reqwest::Response> {
        let resp = req
            // AWS Common Rule Set rejects a missing User-Agent. Keep this static:
            // no device, clinician or patient identifier belongs in the header.
            .header(
                reqwest::header::USER_AGENT,
                concat!("er-note/", env!("CARGO_PKG_VERSION")),
            )
            .bearer_auth(&self.token)
            .send()
            .await
            .map_err(transport_error)?; // transport failure
        let status = resp.status();
        if status.is_success() {
            return Ok(resp);
        }
        if let Some(blocked) = NetworkBlocked::from_status(status) {
            return Err(StoreError::backend(blocked));
        }
        if status.as_u16() == 429 {
            let seconds = resp
                .headers()
                .get(reqwest::header::RETRY_AFTER)
                .and_then(|h| h.to_str().ok())
                .and_then(|s| s.parse::<u64>().ok())
                .unwrap_or(60)
                .clamp(60, 86400);
            self.retry_after
                .store(seconds, std::sync::atomic::Ordering::Relaxed);
        }
        // S2 renders every rejection as {"error": "<code>"}. A body that isn't
        // that shape (a proxy's HTML 502, say) degrades to an empty message
        // rather than masking the status code, which is the part callers branch on.
        let message = resp
            .json::<serde_json::Value>()
            .await
            .ok()
            .and_then(|v| v["error"].as_str().map(String::from))
            .unwrap_or_default();
        Err(StoreError::Remote {
            status: status.as_u16(),
            message,
        })
    }

    // -----------------------------------------------------------------------
    // Non-Repository operations — used directly by the CLI (S10)
    // -----------------------------------------------------------------------

    /// Register a client-stampresend returns 200, not 409.
    ///ed patient id (D5.3). Retry-safe: the server's
    /// INSERT is `ON CONFLICT DO NOTHING`, so a
    /// Deviation from the S9 sketch's `StoreResult<()>`: the server already
    /// answers with the full `PatientView`, and S10's roster needs it.
    pub async fn register_patient(
        &self,
        req: &crate::RegisterPatientRequest,
    ) -> StoreResult<crate::PatientView> {
        let resp = self
            .send(self.http.post(self.url("/v1/patients")).json(req))
            .await?;
        decode(resp).await
    }

    /// Open a shift. A second start while one is open is a `Remote { status: 409 }`
    /// (`shift_already_active`) — the caller's cue to call [`Self::active_shift`].
    pub async fn start_shift(&self) -> StoreResult<crate::ShiftView> {
        let resp = self.send(self.http.post(self.url("/v1/shifts"))).await?;
        decode(resp).await
    }

    /// The resume request a fresh device opens with (D5.6). `Ok(None)` — the
    /// server's 404 — is the normal first-boot answer, not a failure.
    pub async fn active_shift(&self) -> StoreResult<Option<crate::ShiftView>> {
        match self
            .send(self.http.get(self.url("/v1/shifts/active")))
            .await
        {
            Ok(resp) => decode(resp).await.map(Some),
            Err(StoreError::Remote { status: 404, .. }) => Ok(None),
            Err(e) => Err(e),
        }
    }

    pub async fn get_shift(&self, shift_id: Uuid) -> StoreResult<crate::ShiftView> {
        let resp = self
            .send(self.http.get(self.url(&format!("/v1/shifts/{shift_id}"))))
            .await?;
        decode(resp).await
    }

    /// Close a shift. Idempotent server-side: ending an ended shift returns the
    /// same ended view rather than 409.
    pub async fn end_shift(&self, shift_id: Uuid) -> StoreResult<crate::ShiftView> {
        let resp = self
            .send(
                self.http
                    .post(self.url(&format!("/v1/shifts/{shift_id}/end"))),
            )
            .await?;
        decode(resp).await
    }

    /// The read model for a patient's note (`GET /v1/patients/{id}/note`).
    pub async fn note(&self, patient_id: Uuid) -> StoreResult<crate::NoteView> {
        let resp = self
            .send(
                self.http
                    .get(self.url(&format!("/v1/patients/{patient_id}/note"))),
            )
            .await?;
        decode(resp).await
    }

    /// Clipboard export. `text/plain`, so it is the one endpoint that does not
    /// go through `decode` — there is no JSON to parse.
    pub async fn export(&self, patient_id: Uuid) -> StoreResult<String> {
        let resp = self
            .send(
                self.http
                    .get(self.url(&format!("/v1/patients/{patient_id}/note/export"))),
            )
            .await?;
        resp.text().await.map_err(StoreError::backend)
    }

    pub async fn stats(&self) -> StoreResult<crate::StatsView> {
        let resp = self.send(self.http.get(self.url("/v1/stats"))).await?;
        decode(resp).await
    }

    /// Create or retrieve the idempotent server-side MDM job.
    pub async fn request_mdm(
        &self,
        patient_id: Uuid,
        job_id: Uuid,
    ) -> StoreResult<crate::MdmAccepted> {
        let resp = self
            .send(
                self.http
                    .post(self.url(&format!("/v1/patients/{patient_id}/mdm")))
                    .json(&crate::MdmRequest { job_id }),
            )
            .await?;
        decode(resp).await
    }

    /// Observe a job. The body contains status metadata only; note prose arrives
    /// through the normal event replay path after completion.
    pub async fn job(&self, job_id: Uuid) -> StoreResult<crate::JobView> {
        let resp = self
            .send(self.http.get(self.url(&format!("/v1/jobs/{job_id}"))))
            .await?;
        decode(resp).await
    }

    // -----------------------------------------------------------------------
    // Audio upload + transcription observation (Step 6 S8)
    // -----------------------------------------------------------------------

    /// Ask the API for a short-lived, single-object upload URL.
    pub async fn request_audio_upload(
        &self,
        patient_id: Uuid,
        encounter_id: Uuid,
        req: &crate::AudioUploadRequest,
    ) -> StoreResult<crate::AudioUploadResponse> {
        let resp = self
            .send(
                self.http
                    .post(self.url(&format!(
                        "/v1/patients/{patient_id}/encounters/{encounter_id}/audio"
                    )))
                    .json(req),
            )
            .await?;
        decode(resp).await
    }

    /// Confirm that object storage holds a chunk and enqueue its transcription.
    pub async fn complete_audio(&self, chunk_id: Uuid) -> StoreResult<crate::ChunkView> {
        let resp = self
            .send(
                self.http
                    .post(self.url(&format!("/v1/audio/{chunk_id}/complete"))),
            )
            .await?;
        decode(resp).await
    }

    /// Read the server-side ledger state for one audio chunk.
    pub async fn audio_chunk(&self, chunk_id: Uuid) -> StoreResult<crate::ChunkView> {
        let resp = self
            .send(self.http.get(self.url(&format!("/v1/audio/{chunk_id}"))))
            .await?;
        decode(resp).await
    }

    /// Upload bytes through a presigned URL.
    ///
    /// This deliberately bypasses the authenticated request helper: the URL is
    /// its own authorization, so attaching the clinician's bearer token would
    /// cross an authentication boundary unnecessarily. The content type is
    /// signed and therefore must match the upload intent exactly.
    pub async fn put_presigned(
        &self,
        url: &str,
        bytes: Vec<u8>,
        content_type: &str,
    ) -> StoreResult<()> {
        let response = self
            .http
            .put(url)
            .header(reqwest::header::CONTENT_TYPE, content_type)
            .body(bytes)
            .send()
            .await
            // A reqwest transport error can include the complete presigned URL.
            // Replace it at this boundary so the credential never reaches a CLI
            // error, log line, or crash report. Keep only the certificate verdict.
            .map_err(|e| {
                if rejected_certificate(&e) {
                    StoreError::backend(NetworkBlocked::UntrustedCertificate)
                } else {
                    StoreError::backend(std::io::Error::other("presigned upload transport failure"))
                }
            })?;

        if response.status().is_success() {
            return Ok(());
        }
        if let Some(blocked) = NetworkBlocked::from_status(response.status()) {
            return Err(StoreError::backend(blocked));
        }

        Err(StoreError::Remote {
            status: response.status().as_u16(),
            // S3-compatible stores return XML bodies that may contain request
            // metadata. The status is enough for the caller's safe category.
            message: "object_storage_rejected_upload".to_string(),
        })
    }
}

/// The storage trait, served over HTTP. Interchangeable with `SqliteRepository`
/// and `PostgresRepository` — that interchangeability is what S11's shared
/// contract suite exists to prove.
pub struct RemoteRepository {
    api: ServerApi,
    page_size: usize,
}

impl RemoteRepository {
    pub fn new(base: impl Into<String>, token: impl Into<String>) -> Self {
        Self::with_page_size(base, token, DEFAULT_PAGE_SIZE)
    }

    /// Same thing with the cursor page size chosen explicitly. Tuning knob in
    /// production; in tests it is how the multi-page loop gets exercised without
    /// seeding 500+ events.
    pub fn with_page_size(
        base: impl Into<String>,
        token: impl Into<String>,
        page_size: usize,
    ) -> Self {
        Self {
            api: ServerApi::new(base, token),
            page_size: page_size.max(1),
        }
    }

    /// The non-storage half of the API, on the same connection pool — so a CLI
    /// holding one `RemoteRepository` doesn't need a second HTTP client for shifts.
    pub fn api(&self) -> &ServerApi {
        &self.api
    }

    fn url(&self, path: &str) -> String {
        self.api.url(path)
    }
}

#[async_trait::async_trait]
impl Repository for RemoteRepository {
    async fn append_event(
        &self,
        patient_id: PatientId,
        event_id: Uuid,
        event: NoteEvent,
    ) -> StoreResult<u64> {
        // EventBus publishes one event at a time, so this is a batch of one. The
        // endpoint is batch-shaped anyway so Phase 5's offline queue can drain a
        // backlog without a new wire contract.
        let body = crate::AppendEventsRequest {
            events: vec![crate::EventUp { event_id, event }],
        };
        let resp = self
            .api
            .send(
                self.api
                    .http
                    .post(self.url(&format!("/v1/patients/{patient_id}/events")))
                    .json(&body), // serializes and sets Content-Type
            )
            .await?;
        let acks: crate::AppendEventsResponse = decode(resp).await?;
        // A resent event_id gets the ORIGINAL sequence_id back (§C2), which is
        // what makes at-least-once delivery add up to exactly-once storage.
        acks.results.first().map(|a| a.sequence_id).ok_or_else(|| {
            StoreError::backend(std::io::Error::other(
                "empty event acknowledgment from server",
            ))
        })
    }

    async fn get_events(&self, patient_id: PatientId) -> StoreResult<Vec<StoredEvent>> {
        self.get_events_since(patient_id, 0).await
    }

    async fn get_events_since(
        &self,
        patient_id: PatientId,
        sequence_id: u64,
    ) -> StoreResult<Vec<StoredEvent>> {
        // The §C3 cursor loop. The trait promises the complete delta, so paging
        // is the client's problem, not the caller's.
        let mut all = Vec::new();
        let mut cursor = sequence_id;
        loop {
            let resp = self
                .api
                .send(self.api.http.get(self.url(&format!(
                    "/v1/patients/{patient_id}/events?since={cursor}&limit={}",
                    self.page_size
                ))))
                .await?;
            let page: crate::EventsPage = decode(resp).await?;
            let has_more = page.has_more;
            // Advance to the last sequence actually received — never cursor + 1,
            // never the page length: sequence ids are shared across patients, so
            // this stream's numbers have gaps by design.
            match page.events.last() {
                Some(last) => cursor = last.sequence_id,
                // "More to come" with nothing in the page would leave the cursor
                // unchanged and spin forever. The server must never say this
                // (S11 pins it); the client's own seatbelt is to fail loudly
                // rather than hang — or, worse, hand back a silently truncated
                // event stream that would replay into a wrong note.
                None if has_more => {
                    return Err(StoreError::backend(std::io::Error::other(
                        "server returned an empty page with has_more = true",
                    )));
                }
                None => break,
            }
            all.extend(page.events.into_iter().map(|e| StoredEvent {
                sequence_id: e.sequence_id,
                event_id: e.event_id,
                event: e.event,
                occurred_at: e.occurred_at,
            }));
            if !has_more {
                break;
            }
        }
        Ok(all)
    }

    async fn save_snapshot(
        &self,
        patient_id: PatientId,
        sequence_id: u64,
        snapshot: &PatientNote,
    ) -> StoreResult<()> {
        let body = crate::SnapshotUp {
            sequence_id,
            snapshot: snapshot.clone(),
        };
        // 200 with an empty body; there is nothing to decode, only to check.
        self.api
            .send(
                self.api
                    .http
                    .put(self.url(&format!("/v1/patients/{patient_id}/snapshot")))
                    .json(&body),
            )
            .await?;
        Ok(())
    }

    async fn get_latest_snapshot(
        &self,
        patient_id: PatientId,
    ) -> StoreResult<Option<(u64, PatientNote)>> {
        match self
            .api
            .send(
                self.api
                    .http
                    .get(self.url(&format!("/v1/patients/{patient_id}/snapshot"))),
            )
            .await
        {
            Ok(resp) => {
                let down: crate::SnapshotDown = decode(resp).await?;
                let mut note = down.snapshot;
                // SAME rule as the SQLite/Postgres impls: `PatientNote::state` is
                // #[serde(skip)], so deserialization cannot restore the state
                // trait object and the first transition would panic without this.
                note.hydrate();
                Ok(Some((down.sequence_id, note)))
            }
            // Normal, not exceptional: no checkpoint (or a checksum-rejected one)
            // → the caller replays from 0. Same shape as the local `Ok(None)`.
            Err(StoreError::Remote { status: 404, .. }) => Ok(None),
            Err(e) => Err(e),
        }
    }

    async fn event_count(&self) -> StoreResult<usize> {
        Ok(self.api.stats().await?.event_count as usize)
    }

    async fn snapshot_count(&self) -> StoreResult<usize> {
        // Deliberately a second /v1/stats call rather than a cached pair: these
        // are diagnostic reads, and a cache here would trade a round trip for
        // stale counts in exactly the tests that check freshness.
        Ok(self.api.stats().await?.snapshot_count as usize)
    }
}
