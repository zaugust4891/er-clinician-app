//! S1: every negative case fails synchronously, before DB/JWKS/AWS/provider I/O.
use er_server::config::{
    AppEnv, BootstrapConfig, Config, MigrationConfig, OnboardingConfig, OnboardingRequest,
    WorkerConfig,
};
use std::collections::BTreeMap;

fn values() -> BTreeMap<String, String> {
    [
        ("APP_ENV", "dev"),
        ("AWS_REGION", "us-east-1"),
        ("DATABASE_URL", "postgres://synthetic:secret@localhost/test"),
        ("BIND_ADDR", "127.0.0.1:0"),
        ("AUTH_MODE", "dev"),
        ("DEV_JWKS_PATH", "unused"),
        ("AUDIO_BUCKET", "test-audio"),
        ("STT_QUEUE", "test-queue"),
    ]
    .into_iter()
    .map(|(k, v)| (k.into(), v.into()))
    .collect()
}

fn cloud() -> BTreeMap<String, String> {
    let mut vars = values();
    vars.remove("DEV_JWKS_PATH");
    vars.remove("DATABASE_URL");
    for (key, value) in [
        ("APP_ENV", "staging"),
        ("AUTH_MODE", "cognito"),
        ("COGNITO_REGION", "us-east-1"),
        ("COGNITO_POOL_ID", "us-east-1_synthetic"),
        ("COGNITO_CLIENT_ID", "synthetic"),
        ("TRANSPORT", "bedrock"),
        ("SUMMARY_MODEL", "sonnet"),
        ("MDM_MODEL", "sonnet"),
        // Manifest placement plus the two fields ECS injects from the process's own
        // login secret. URL delimiters in the password must stay inert.
        ("DB_HOST", "db.synthetic.internal"),
        ("DB_PORT", "5432"),
        ("DB_NAME", "ernote"),
        ("DB_USERNAME", "er_api"),
        ("DB_PASSWORD", "synthetic-p@ss/w:rd?#%"),
    ] {
        vars.insert(key.into(), value.into());
    }
    // Parsing checks file presence; real certificate trust/hostname is tested at
    // connection time. This is intentionally NOT a deployable CA bundle.
    vars.insert(
        "DB_SSL_ROOT_CERT".into(),
        std::env::current_exe().unwrap().display().to_string(),
    );
    vars
}

#[test]
fn cognito_pool_must_have_a_nonempty_region_scoped_identifier() {
    assert!(Config::from_values(&cloud()).is_ok());
    for pool in [
        "us-east-1_",
        "us-east-1_bad_pool",
        "us-east-1_bad-pool",
        "us-east-2_synthetic",
    ] {
        let mut vars = cloud();
        vars.insert("COGNITO_POOL_ID".into(), pool.into());
        let error = Config::from_values(&vars)
            .err()
            .expect("invalid pool must fail before JWKS I/O");
        assert_eq!(
            error.to_string(),
            "Cognito identifiers or region are invalid"
        );
    }
}

const TLS_ERROR: &str = "API_TLS must be self-signed (or off in development only)";

#[test]
fn cloud_api_always_encrypts_the_backend_hop() {
    use er_server::config::ApiTls;
    assert_eq!(Config::from_values(&values()).unwrap().tls, ApiTls::Off);
    assert_eq!(
        Config::from_values(&cloud()).unwrap().tls,
        ApiTls::SelfSigned
    );
    for (vars, value, expected) in [
        (values(), "off", Some(ApiTls::Off)),
        (values(), "self-signed", Some(ApiTls::SelfSigned)),
        (values(), "on", None),
        (cloud(), "self-signed", Some(ApiTls::SelfSigned)),
        (cloud(), "off", None),
        (cloud(), "plain", None),
    ] {
        let mut vars = vars;
        vars.insert("API_TLS".into(), value.into());
        let result = Config::from_values(&vars).map(|config| config.tls);
        match expected {
            Some(expected) => assert_eq!(result.unwrap(), expected),
            None => assert_eq!(result.unwrap_err().to_string(), TLS_ERROR),
        }
    }
}

#[test]
fn environment_is_explicit_and_dev_providers_remain_optional() {
    let mut vars = values();
    assert_eq!(Config::from_values(&vars).unwrap().app_env, AppEnv::Dev);
    assert!(
        WorkerConfig::from_values(&vars)
            .unwrap()
            .deepgram_api_key
            .is_none()
    );
    for value in [None, Some(""), Some("production")] {
        vars.remove("APP_ENV");
        if let Some(value) = value {
            vars.insert("APP_ENV".into(), value.into());
        }
        assert!(Config::from_values(&vars).is_err());
    }
}

#[test]
fn unsafe_cloud_configuration_is_rejected_without_echoing_values() {
    for (key, value) in [
        ("AUTH_MODE", "dev"),
        ("DEV_JWKS_PATH", "synthetic-secret"),
        ("JWKS_URL", "https://synthetic-secret"),
        ("TRANSPORT", "direct"),
        ("ANTHROPIC_KEY", "synthetic-secret"),
        ("S3_ENDPOINT_URL", "https://synthetic-secret"),
        ("S3_PRESIGN_ENDPOINT_URL", "https://synthetic-secret"),
        ("SQS_ENDPOINT_URL", "https://synthetic-secret"),
        ("AWS_ENDPOINT_URL", "https://synthetic-secret"),
        ("AWS_ENDPOINT_URL_S3", "https://synthetic-secret"),
        ("AWS_ENDPOINT_URL_SQS", "https://synthetic-secret"),
        (
            "AWS_ENDPOINT_URL_BEDROCK_RUNTIME",
            "https://synthetic-secret",
        ),
        ("AWS_ACCESS_KEY_ID", "synthetic-secret"),
        ("AWS_SECRET_ACCESS_KEY", "synthetic-secret"),
        ("AWS_SESSION_TOKEN", "synthetic-secret"),
        ("AWS_PROFILE", "synthetic-secret"),
        ("AWS_CONFIG_FILE", "synthetic-secret"),
        ("AWS_SHARED_CREDENTIALS_FILE", "synthetic-secret"),
        ("AWS_CA_BUNDLE", "synthetic-secret"),
        ("AWS_WEB_IDENTITY_TOKEN_FILE", "synthetic-secret"),
        ("DEEPGRAM_API_KEY", "synthetic-secret"),
        ("DB_MAX_CONNECTIONS", "0"),
        ("MAX_AUDIO_BYTES", "0"),
        ("MAX_AUDIO_BYTES", "67108865"),
        ("DB_ACQUIRE_TIMEOUT_SECS", "0"),
        ("DB_CONNECT_TIMEOUT_SECS", "31"),
        (
            "DATABASE_URL",
            "postgres://user:synthetic-secret@host/db?sslmode=verify-full",
        ),
        ("DB_HOST", "/tmp/synthetic-secret"),
        ("DB_HOST", "synthetic-secret.example:5432"),
        ("DB_PORT", "synthetic-secret"),
        ("DB_PORT", "0"),
        ("DB_NAME", "synthetic-secret;"),
        ("DB_USERNAME", "synthetic-secret@db"),
        ("DB_PASSWORD", ""),
        ("PGHOST", "/tmp/synthetic-secret"),
        ("AWS_BEARER_TOKEN_BEDROCK", "synthetic-secret"),
        ("COGNITO_REGION", "evil.example/path"),
    ] {
        let mut vars = cloud();
        vars.insert(key.into(), value.into());
        let error = Config::from_values(&vars)
            .err()
            .unwrap_or_else(|| panic!("accepted {key}"));
        assert!(
            !format!("{error:#}").contains("synthetic-secret"),
            "leaked {key}"
        );
    }
}

#[test]
fn cloud_roles_require_only_their_own_dependencies() {
    let mut vars = cloud();
    assert!(Config::from_values(&vars).is_ok());
    vars.remove("BIND_ADDR");
    vars.remove("AUTH_MODE");
    for key in ["COGNITO_REGION", "COGNITO_POOL_ID", "COGNITO_CLIENT_ID"] {
        vars.remove(key);
    }
    for key in ["BEDROCK_SUMMARY_MODEL_ID", "BEDROCK_MDM_MODEL_ID"] {
        vars.insert(key.into(), "us.anthropic.claude-sonnet-4-6".into());
    }
    assert!(
        WorkerConfig::from_values(&vars).is_err(),
        "no mock STT in cloud"
    );
    vars.insert("DEEPGRAM_API_KEY".into(), "synthetic-key".into());
    assert!(WorkerConfig::from_values(&vars).is_ok());
    for key in [
        "TRANSPORT",
        "SUMMARY_MODEL",
        "MDM_MODEL",
        "BEDROCK_SUMMARY_MODEL_ID",
        "BEDROCK_MDM_MODEL_ID",
    ] {
        let mut missing = vars.clone();
        missing.remove(key);
        assert!(
            WorkerConfig::from_values(&missing).is_err(),
            "must explicitly set {key}"
        );
    }
    vars.remove("DEEPGRAM_API_KEY");
    vars.remove("AUDIO_BUCKET");
    vars.remove("STT_QUEUE");
    vars.remove("TRANSPORT");
    vars.remove("SUMMARY_MODEL");
    vars.remove("MDM_MODEL");
    vars.remove("BEDROCK_SUMMARY_MODEL_ID");
    vars.remove("BEDROCK_MDM_MODEL_ID");
    assert!(MigrationConfig::from_values(&vars).is_ok());
    vars.insert(
        "AWS_CONTAINER_CREDENTIALS_RELATIVE_URI".into(),
        "/v2/credentials/synthetic".into(),
    );
    vars.insert(
        "AWS_CONTAINER_AUTHORIZATION_TOKEN".into(),
        "synthetic-token".into(),
    );
    assert!(
        MigrationConfig::from_values(&vars).is_ok(),
        "ECS task-role variables must be preserved"
    );
}

/// S6: cloud composes its login from manifest placement and the `username` and
/// `password` fields of the process's own login secret. A URL is a development
/// convenience and never a second source beside those fields.
#[test]
fn cloud_database_login_comes_from_secret_fields_not_a_url() {
    let parts = [
        "DB_HOST",
        "DB_PORT",
        "DB_NAME",
        "DB_USERNAME",
        "DB_PASSWORD",
    ];
    let vars = cloud();
    for key in parts {
        let mut missing = vars.clone();
        missing.remove(key);
        assert!(
            MigrationConfig::from_values(&missing).is_err(),
            "cloud must set {key}"
        );
    }
    let mut url = vars;
    for key in parts {
        url.remove(key);
    }
    url.insert(
        "DATABASE_URL".into(),
        "postgres://er_api:synthetic@db.synthetic.internal/ernote".into(),
    );
    assert!(
        MigrationConfig::from_values(&url).is_err(),
        "cloud must not accept a URL-shaped credential"
    );

    for key in parts {
        for value in ["", " ", "localhost"] {
            let mut dev = values();
            dev.insert(key.into(), value.into());
            assert!(
                MigrationConfig::from_values(&dev).is_err(),
                "DATABASE_URL conflicts with {key}, including blank values"
            );
        }
    }
    let mut dev = values();
    dev.remove("DATABASE_URL");
    for (key, value) in [
        ("DB_HOST", "localhost"),
        ("DB_PORT", "5433"),
        ("DB_NAME", "ernote"),
        ("DB_USERNAME", "postgres"),
        ("DB_PASSWORD", "dev"),
    ] {
        dev.insert(key.into(), value.into());
    }
    assert!(MigrationConfig::from_values(&dev).is_ok());
    let mut unknown = values();
    unknown.insert(
        "DATABASE_URL".into(),
        "postgres://synthetic:secret@localhost/test?unknown=1".into(),
    );
    assert!(MigrationConfig::from_values(&unknown).is_err());
}

/// S6: the bootstrap connects with the master credential in `DB_*` and receives
/// each login's staged value under its own names. Unsafe logins never start it.
#[test]
fn bootstrap_requires_four_distinct_generated_logins() {
    const STAGED: &str = "synthetic-secret-0123456789-abcdefgh";
    let mut vars = cloud();
    for (prefix, name) in [
        ("OWNER", "er_schema_owner"),
        ("API", "er_api_login"),
        ("WORKER", "er_worker_login"),
        ("ONBOARDING", "er_onboarding_login"),
    ] {
        vars.insert(format!("{prefix}_DB_USERNAME"), name.into());
        vars.insert(format!("{prefix}_DB_PASSWORD"), STAGED.into());
    }
    assert!(BootstrapConfig::from_values(&vars).is_ok());
    for (key, value) in [
        ("OWNER_DB_PASSWORD", ""),
        ("OWNER_DB_PASSWORD", "synthetic-secret"),
        ("API_DB_PASSWORD", "synthetic-secret 0123456789 abcdefghij"),
        ("WORKER_DB_USERNAME", "er_api_login"),
        ("API_DB_USERNAME", "er_api_runtime"),
        ("OWNER_DB_USERNAME", "Er_Schema_Owner"),
        ("WORKER_DB_USERNAME", "pg_synthetic"),
    ] {
        let mut unsafe_vars = vars.clone();
        unsafe_vars.insert(key.into(), value.into());
        let error = BootstrapConfig::from_values(&unsafe_vars)
            .err()
            .unwrap_or_else(|| panic!("accepted {key}"));
        assert!(
            !format!("{error:#}").contains("synthetic-secret"),
            "leaked {key}"
        );
    }
    for key in ["OWNER_DB_PASSWORD", "WORKER_DB_USERNAME"] {
        let mut missing = vars.clone();
        missing.remove(key);
        assert!(
            BootstrapConfig::from_values(&missing).is_err(),
            "must set {key}"
        );
    }
}

/// S7: onboarding takes an explicit action and a bounded entry list; staging
/// accepts synthetic identities only, and errors never echo the request.
#[test]
fn onboarding_requires_an_explicit_bounded_request() {
    const SUB: &str = "0b5f6c1e-6f0a-4c39-9a0e-2d1f0e7c5a11";
    let entry = format!(
        r#"[{{"org_id":"00000000-0000-0000-0000-0000000000a1","org_name":"Synthetic Org A",
            "cognito_sub":"{SUB}","display_name":"Synthetic Clinician A"}}]"#
    );
    let mut vars = cloud();
    vars.insert("ONBOARDING_ACTION".into(), "apply".into());
    vars.insert("ONBOARDING_REQUEST".into(), entry);
    let config = OnboardingConfig::from_values(&vars).unwrap();
    assert!(config.synthetic_only(), "staging is synthetic-only");
    assert!(matches!(&config.request, OnboardingRequest::Apply(e) if e.len() == 1));

    let mut revoke = vars.clone();
    revoke.insert("ONBOARDING_ACTION".into(), "revoke".into());
    revoke.insert(
        "ONBOARDING_REQUEST".into(),
        format!(r#"[{{"org_id":"00000000-0000-0000-0000-0000000000a1","cognito_sub":"{SUB}"}}]"#),
    );
    assert!(matches!(
        OnboardingConfig::from_values(&revoke).unwrap().request,
        OnboardingRequest::Revoke(_)
    ));

    for (key, value) in [
        ("ONBOARDING_ACTION", "move"),
        ("ONBOARDING_REQUEST", "[]"),
        ("ONBOARDING_REQUEST", "not json"),
        // Unknown fields are refused, so a request cannot carry an org claim.
        (
            "ONBOARDING_REQUEST",
            r#"[{"org_id":"00000000-0000-0000-0000-0000000000a1","org_name":"Synthetic Org A",
                "cognito_sub":"0b5f6c1e-6f0a-4c39-9a0e-2d1f0e7c5a11",
                "display_name":"Synthetic Clinician A","custom:org_id":"x"}]"#,
        ),
    ] {
        let mut bad = vars.clone();
        bad.insert(key.into(), value.into());
        let error = OnboardingConfig::from_values(&bad)
            .err()
            .unwrap_or_else(|| panic!("accepted {key}={value}"));
        assert!(!format!("{error:#}").contains(SUB), "leaked the request");
    }
    for key in ["ONBOARDING_ACTION", "ONBOARDING_REQUEST"] {
        let mut missing = vars.clone();
        missing.remove(key);
        assert!(
            OnboardingConfig::from_values(&missing).is_err(),
            "must set {key}"
        );
    }
}

#[test]
fn endpoint_pair_and_approved_model_family_are_enforced() {
    let mut vars = values();
    vars.insert("S3_ENDPOINT_URL".into(), "http://localhost:9000".into());
    assert!(Config::from_values(&vars).is_err());
    vars.insert("SQS_ENDPOINT_URL".into(), "http://localhost:9324".into());
    assert!(
        Config::from_values(&vars)
            .unwrap()
            .uses_aws_endpoint_overrides()
    );
    // The device-facing upload host (local TLS proxy) must be a plain HTTPS origin,
    // and only alongside the local S3 endpoint it stands in front of.
    for bad in [
        "http://mac.local:9443",
        "https://u@mac.local:9443",
        "https://x?y",
    ] {
        vars.insert("S3_PRESIGN_ENDPOINT_URL".into(), bad.into());
        assert!(Config::from_values(&vars).is_err(), "accepted {bad}");
    }
    vars.insert(
        "S3_PRESIGN_ENDPOINT_URL".into(),
        "https://mac.local:9443".into(),
    );
    assert_eq!(
        Config::from_values(&vars)
            .unwrap()
            .runtime
            .s3_presign_endpoint_url
            .as_deref(),
        Some("https://mac.local:9443")
    );
    let mut alone = values();
    alone.insert(
        "S3_PRESIGN_ENDPOINT_URL".into(),
        "https://mac.local:9443".into(),
    );
    assert!(Config::from_values(&alone).is_err());
    let mut vars = cloud();
    vars.insert("DEEPGRAM_API_KEY".into(), "synthetic".into());
    for key in ["BEDROCK_SUMMARY_MODEL_ID", "BEDROCK_MDM_MODEL_ID"] {
        vars.insert(key.into(), "us.anthropic.claude-sonnet-4-6".into());
    }
    assert!(WorkerConfig::from_values(&vars).is_ok());
    for key in ["BEDROCK_SUMMARY_MODEL_ID", "BEDROCK_MDM_MODEL_ID"] {
        for id in [
            "future-sonnet-4-6",
            "anthropic.claude-haiku-4-5",
            "global.anthropic.claude-sonnet-4-6",
            "eu.anthropic.claude-sonnet-4-6",
            "us.anthropic.claude-haiku-4-5",
            "arn:aws:bedrock:profile",
        ] {
            let mut invalid = vars.clone();
            invalid.insert(key.into(), id.into());
            assert!(
                WorkerConfig::from_values(&invalid).is_err(),
                "{key} accepted {id}"
            );
        }
        // The in-Region ID and the US geographic profile are the two reviewed routes.
        for id in [
            "anthropic.claude-sonnet-4-6",
            "us.anthropic.claude-sonnet-4-6",
        ] {
            let mut valid = vars.clone();
            valid.insert(key.into(), id.into());
            let summarizer = WorkerConfig::from_values(&valid).unwrap().summarizer;
            let chosen = if key == "BEDROCK_SUMMARY_MODEL_ID" {
                summarizer.summary_model
            } else {
                summarizer.mdm_model
            };
            assert_eq!(chosen.bedrock, id, "{key} must route to exactly {id}");
        }
    }
    vars.insert("DB_MAX_CONNECTIONS".into(), "1".into());
    assert!(
        WorkerConfig::from_values(&vars).is_err(),
        "worker lock and repository need separate connections"
    );
}

#[test]
fn missing_app_env_exits_before_opening_a_developer_dotenv_or_network() {
    for (binary, code) in [
        (env!("CARGO_BIN_EXE_er-server"), "configuration_invalid"),
        (env!("CARGO_BIN_EXE_er-worker"), "configuration_invalid"),
        (
            env!("CARGO_BIN_EXE_er-migrate"),
            "migration_configuration_invalid",
        ),
        (
            env!("CARGO_BIN_EXE_er-db-bootstrap"),
            "bootstrap_configuration_invalid",
        ),
        (
            env!("CARGO_BIN_EXE_er-onboard"),
            "onboarding_configuration_invalid",
        ),
    ] {
        let output = std::process::Command::new(binary)
            .env_clear()
            .env("RUST_LOG", "trace,sqlx=trace")
            .output()
            .unwrap();
        assert!(!output.status.success());
        assert!(
            output.stderr.is_empty(),
            "startup must not print a raw exception"
        );
        let logs: Vec<serde_json::Value> = String::from_utf8(output.stdout)
            .unwrap()
            .lines()
            .map(|line| serde_json::from_str(line).expect("cloud startup uses JSON"))
            .collect();
        assert!(
            logs.iter()
                .any(|line| line["message"] == "startup failed" && line["error_kind"] == code)
        );
    }
}

/// S5 provisions the cloud queue pair from these two facts, and Terraform has no way
/// to read them: `infra/modules/data/queues.tf` creates `<name>` and `<name>-dlq`, and
/// sets the queue's visibility timeout to the worker's lease. If either constant moves
/// here, the deployed queues stop matching what the processes look up at startup —
/// `resolve_queue_urls` fails on a name that does not exist, or SQS redelivers a job the
/// worker is still running. Pin them so that rename fails here instead of in staging.
#[test]
fn deployed_queue_names_and_lease_match_the_provisioned_pair() {
    let mut vars = values();
    vars.insert("STT_QUEUE".into(), "ernote-staging-jobs".into());

    assert_eq!(
        Config::from_values(&vars).unwrap().stt_dlq(),
        "ernote-staging-jobs-dlq",
        "infra/modules/data/queues.tf names the dead-letter queue <queue>-dlq"
    );
    assert_eq!(
        WorkerConfig::from_values(&vars).unwrap().stt_dlq(),
        "ernote-staging-jobs-dlq",
        "the worker must resolve the same dead-letter queue the API does"
    );
    assert_eq!(
        er_server::config::WorkerLimits::default().visibility_seconds,
        300,
        "infra/modules/data/queues.tf sets visibility_timeout_seconds to this lease"
    );
}
