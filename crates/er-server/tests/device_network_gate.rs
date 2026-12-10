//! Hospital networks (docs/ops/hospital-network-paths.md): when the Wi-Fi answers
//! instead of the server, the device client says so rather than reporting
//! "offline". Each stand-in below behaves like a captive portal or a
//! TLS-inspecting proxy whose root the phone doesn't trust.
mod common;
use axum::{
    Router,
    body::Body,
    extract::{Request, State},
    http::{StatusCode, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::any,
};
use common::*;
use er_api::client::{NetworkBlocked, ServerApi};
use er_device::{AccessTokenProvider, DeviceConfig, DeviceHandle, SyncConfig};
use er_server::tls::{ServerIdentity, TlsListener};
use er_store::StoreError;
use sqlx::PgPool;
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};
use uuid::Uuid;

/// Every path answers with `reply`, the way a portal answers for any host.
fn answering(reply: fn() -> Response) -> Router {
    Router::new().fallback(any(move || async move { reply() }))
}
fn portal_redirect() -> Response {
    (
        StatusCode::FOUND,
        [(header::LOCATION, "http://portal.invalid/login")],
    )
        .into_response()
}
fn portal_page() -> Response {
    (
        StatusCode::OK,
        [(header::CONTENT_TYPE, "text/html")],
        "<html><body>Accept the terms to continue</body></html>",
    )
        .into_response()
}

/// A TLS endpoint presenting a self-signed certificate: no trust store has it,
/// exactly like an inspecting proxy whose root was never installed.
async fn spawn_untrusted_tls(app: Router) -> String {
    let identity = ServerIdentity::generate().unwrap();
    let tcp = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = tcp.local_addr().unwrap();
    let listener = TlsListener::new(tcp, &identity).unwrap();
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });
    format!("https://{addr}")
}

fn blocked(result: Result<impl std::fmt::Debug, StoreError>) -> Option<NetworkBlocked> {
    NetworkBlocked::of(&result.expect_err("the request must fail"))
}

#[tokio::test]
async fn an_untrusted_certificate_is_reported_as_the_network_not_offline() {
    let origin = spawn_untrusted_tls(answering(portal_page)).await;
    // The phone's client (OS trust store) and the CLI's (bundled roots) agree.
    let phone = ServerApi::with_platform_trust(&origin, "synthetic").unwrap();
    assert_eq!(
        blocked(phone.me().await),
        Some(NetworkBlocked::UntrustedCertificate)
    );
    let cli = ServerApi::new(&origin, "synthetic");
    assert_eq!(
        blocked(cli.me().await),
        Some(NetworkBlocked::UntrustedCertificate)
    );
    // The presigned upload keeps the verdict while still hiding the URL.
    let upload = phone
        .put_presigned(
            &format!("{origin}/bucket/chunk?X-Amz-Signature=secret"),
            vec![1, 2, 3],
            "audio/mp4",
        )
        .await
        .expect_err("the upload must fail");
    assert_eq!(
        NetworkBlocked::of(&upload),
        Some(NetworkBlocked::UntrustedCertificate)
    );
    assert!(!format!("{upload:?}").contains("secret"));
}

#[tokio::test]
async fn portal_replies_are_reported_as_the_network() {
    let redirect = spawn_server(answering(portal_redirect)).await;
    let page = spawn_server(answering(portal_page)).await;
    let sign_in = spawn_server(answering(|| {
        StatusCode::NETWORK_AUTHENTICATION_REQUIRED.into_response()
    }))
    .await;
    for (origin, expected) in [
        (&redirect, NetworkBlocked::Redirect),
        (&page, NetworkBlocked::UnexpectedBody),
        (&sign_in, NetworkBlocked::SignInRequired),
    ] {
        let api = ServerApi::new(origin, "synthetic");
        assert_eq!(blocked(api.me().await), Some(expected), "{origin}");
    }
    let upload = ServerApi::new(&redirect, "synthetic")
        .put_presigned(&format!("{redirect}/bucket/chunk"), vec![1], "audio/mp4")
        .await
        .expect_err("a redirected upload must fail");
    assert_eq!(NetworkBlocked::of(&upload), Some(NetworkBlocked::Redirect));
}

#[tokio::test]
async fn broken_json_from_the_api_itself_is_not_blamed_on_the_network() {
    let origin = spawn_server(answering(|| {
        (
            StatusCode::OK,
            [(header::CONTENT_TYPE, "application/json")],
            "{",
        )
            .into_response()
    }))
    .await;
    let error = ServerApi::new(&origin, "synthetic")
        .me()
        .await
        .expect_err("a truncated body must fail");
    assert!(matches!(error, StoreError::Backend(_)));
    assert_eq!(NetworkBlocked::of(&error), None);
}

struct Token(String);
impl AccessTokenProvider for Token {
    fn access_token(&self, _: bool) -> er_device::Result<String> {
        Ok(self.0.clone())
    }
}

/// Behind a portal until signed in: every request is redirected while `portal`
/// is set, then the real API answers.
async fn portal_until_signed_in(
    State(portal): State<Arc<AtomicBool>>,
    request: Request<Body>,
    next: Next,
) -> Response {
    if portal.load(Ordering::SeqCst) {
        return portal_redirect();
    }
    next.run(request).await
}

#[sqlx::test(migrations = "./migrations")]
async fn queued_work_waits_out_a_portal_and_is_delivered_once(pool: PgPool) {
    seed_org_and_clinician(&pool, ORG_A, "portal-physician").await;
    let portal = Arc::new(AtomicBool::new(true));
    let app = er_server::routes::router(test_state(pool.clone()).await).layer(
        middleware::from_fn_with_state(portal.clone(), portal_until_signed_in),
    );
    let origin = spawn_server(app).await;
    let clinician: Uuid = sqlx::query_scalar("SELECT id FROM clinicians WHERE org_id=$1")
        .bind(ORG_A)
        .fetch_one(&pool)
        .await
        .unwrap();
    let config = SyncConfig {
        origin,
        organization: ORG_A,
        clinician,
    };
    let path = std::env::temp_dir().join(format!("er-portal-{}.sqlite", Uuid::now_v7()));
    let handle = Arc::new(
        DeviceHandle::open(DeviceConfig {
            database_path: path.to_str().unwrap().into(),
            account_scope: "synthetic-clinician".into(),
        })
        .unwrap(),
    );
    let now = || chrono::Utc::now().timestamp_millis();
    let patient = handle
        .execute(true, move |c| {
            c.start_shift(now())?;
            let p = er_device::core::id(&c.add_patient("Synthetic".into(), None, now())?)?;
            c.record_data_reviewed(p, "potassium 5.8 mmol/L".into(), now())?;
            Ok(p)
        })
        .unwrap();
    let round = |handle: Arc<DeviceHandle>, config: SyncConfig| async move {
        let token = Arc::new(Token(mint("portal-physician")));
        tokio::task::spawn_blocking(move || handle.synchronize(config, token))
            .await
            .unwrap()
            .unwrap()
    };

    let state = round(handle.clone(), config.clone()).await;
    assert_eq!(state.status, "network_blocked");
    assert_eq!(state.queued_events, 1, "the work stays queued on the phone");

    portal.store(false, Ordering::SeqCst); // the clinician accepts the portal
    tokio::time::sleep(std::time::Duration::from_millis(2100)).await;
    let mut status = String::new();
    for _ in 0..8 {
        status = round(handle.clone(), config.clone()).await.status;
        if status == "up_to_date" {
            break;
        }
        assert_eq!(status, "pending", "unexpected synchronization state");
    }
    assert_eq!(status, "up_to_date");
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM events WHERE patient_id=$1")
        .bind(patient)
        .fetch_one(&pool)
        .await
        .unwrap();
    assert_eq!(count, 1, "delivered exactly once");

    let _ = handle.close();
    for suffix in ["", "-wal", "-shm", ".lock"] {
        let _ = std::fs::remove_file(format!("{}{}", path.display(), suffix));
    }
    let _ = std::fs::remove_dir_all(format!("{}.audio", path.display()));
}
