//! The bridge's recorder path, with a Rust stand-in for the Swift recorder. It
//! finishes chunk files the way `ChunkRecorder` does: `.partial`, then rename.
use crate::*;
use er_device::audio::{PARTIAL_SUFFIX, chunk_file_name};
use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis() as i64
}

/// A 16 kHz mono 16-bit PCM WAV around four bytes.
fn wav() -> Vec<u8> {
    let samples = [1u8, 2, 3, 4];
    let mut w = b"RIFF".to_vec();
    w.extend_from_slice(&(36 + samples.len() as u32).to_le_bytes());
    w.extend_from_slice(b"WAVEfmt ");
    w.extend_from_slice(&16u32.to_le_bytes());
    w.extend_from_slice(&[1, 0, 1, 0, 0x80, 0x3E, 0, 0, 0, 0x7D, 0, 0, 2, 0, 16, 0]);
    w.extend_from_slice(b"data");
    w.extend_from_slice(&(samples.len() as u32).to_le_bytes());
    w.extend_from_slice(&samples);
    w
}

struct Db(PathBuf);
impl Db {
    fn new() -> Self {
        Self(std::env::temp_dir().join(format!("er-ffi-capture-{}.sqlite", uuid::Uuid::now_v7())))
    }
    fn config(&self) -> DeviceConfig {
        DeviceConfig {
            database_path: self.0.to_str().unwrap().into(),
            account_scope: "synthetic-account".into(),
        }
    }
}
impl Drop for Db {
    fn drop(&mut self) {
        for suffix in ["", "-wal", "-shm", ".lock"] {
            let _ = std::fs::remove_file(format!("{}{}", self.0.display(), suffix));
        }
        let _ = std::fs::remove_dir_all(format!("{}.audio", self.0.display()));
    }
}

#[derive(Default)]
struct State {
    available: bool,
    fail_start: Option<FfiError>,
    started: Vec<(String, String, bool, String)>,
    recording: Option<(PathBuf, uuid::Uuid, i64)>,
    stops: usize,
}
#[derive(Clone, Default)]
struct FakeRecorder(Arc<Mutex<State>>);
impl FakeRecorder {
    fn new(available: bool) -> Self {
        let recorder = Self::default();
        recorder.0.lock().unwrap().available = available;
        recorder
    }
}
impl CaptureAdapter for FakeRecorder {
    fn available(&self) -> bool {
        self.0.lock().unwrap().available
    }
    fn start(
        &self,
        patient_id: String,
        segment_id: String,
        solo: bool,
        directory: String,
    ) -> Result<(), FfiError> {
        let mut s = self.0.lock().unwrap();
        if let Some(error) = s.fail_start.clone() {
            return Err(error);
        }
        let segment = uuid::Uuid::parse_str(&segment_id).map_err(|_| FfiError::InvalidInput)?;
        s.started
            .push((patient_id, segment_id, solo, directory.clone()));
        s.recording = Some((PathBuf::from(directory), segment, now_ms()));
        Ok(())
    }
    /// Finishes two chunks spanning the recording, then releases "capture".
    fn stop(&self) -> Result<(), FfiError> {
        let mut s = self.0.lock().unwrap();
        s.stops += 1;
        if let Some((dir, segment, started)) = s.recording.take() {
            let end = now_ms();
            let middle = started + (end - started) / 2;
            for (position, (from, to)) in [(started, middle), (middle, end)].into_iter().enumerate()
            {
                let name =
                    chunk_file_name(segment, position as u32, from, to, "audio/wav").unwrap();
                let partial = dir.join(format!("{name}{PARTIAL_SUFFIX}"));
                std::fs::write(&partial, wav()).map_err(|_| FfiError::Storage)?;
                std::fs::rename(&partial, dir.join(name)).map_err(|_| FfiError::Storage)?;
            }
        }
        Ok(())
    }
}

fn open_with_patient(db: &Db, recorder: &FakeRecorder, solo: bool) -> (Arc<ErDevice>, String) {
    let device = ErDevice::with_recorder(db.config(), Box::new(recorder.clone())).unwrap();
    let t = now_ms();
    device.start_shift(t).unwrap();
    let patient = device
        .add_patient("Synthetic cough".into(), Some("Room 4".into()), t)
        .unwrap();
    device.select_patient(Some(patient.clone()), t).unwrap();
    device.set_mode(patient.clone(), solo).unwrap();
    (device, patient)
}

const NO_AUDIO: AudioStatusDto = AudioStatusDto {
    awaiting_upload: 0,
    awaiting_transcript: 0,
    processed: 0,
    rejected: 0,
    not_yet_collected: 0,
    unclaimed_files: 0,
    unfinished_files: 0,
    missing_chunks: 0,
    segments_without_audio: 0,
};

#[test]
fn recorder_callbacks_drive_a_segment_through_the_bridge() {
    let db = Db::new();
    let recorder = FakeRecorder::new(true);
    let (device, patient) = open_with_patient(&db, &recorder, true);
    let p = device.snapshot().unwrap().patients[0].clone();
    assert!(p.solo_eligible && p.recording.hardware_available);
    assert_eq!(device.audio_status().unwrap(), NO_AUDIO);

    let segment = device.start_capture(patient.clone(), now_ms()).unwrap();
    {
        let s = recorder.0.lock().unwrap();
        let (who, started, solo, directory) = &s.started[0];
        assert_eq!((who, started, *solo), (&patient, &segment, true));
        assert!(directory.ends_with(".sqlite.audio"), "{directory}");
    }
    let recording = device.snapshot().unwrap().patients[0].recording.clone();
    assert!(matches!(recording.status, RecorderPhase::Recording));
    assert_eq!(recording.segment_id.as_deref(), Some(segment.as_str()));

    std::thread::sleep(Duration::from_millis(20));
    device
        .pause(patient.clone(), now_ms(), PauseReason::Clinician)
        .unwrap();
    assert_eq!(recorder.0.lock().unwrap().stops, 1);
    let recording = device.snapshot().unwrap().patients[0].recording.clone();
    assert!(matches!(recording.status, RecorderPhase::Paused));
    assert_eq!(recording.reason.as_deref(), Some("clinician_pause"));
    // The pause already collected both chunks and sealed the segment.
    let status = AudioStatusDto {
        awaiting_upload: 2,
        ..NO_AUDIO
    };
    assert_eq!(device.audio_status().unwrap(), status);
    assert_eq!(device.collect_audio().unwrap(), status);
    let note = device.note(patient.clone()).unwrap();
    let encounter = &note.encounters[0];
    assert_eq!(encounter.id, segment);
    assert!(encounter.solo && !encounter.transcript_ready && !encounter.summarized);
    assert_eq!(encounter.number, 1);
    assert_eq!(encounter.audio_status, "recorded");
    assert_eq!(encounter.stopped_at_ms, Some(note.last_activity_at_ms));
    assert!(encounter.started_at_ms >= p.created_at_ms);
    // Not interrupted: there is nothing to recover.
    assert_eq!(
        device.recover_interrupted(patient).unwrap_err(),
        FfiError::InvalidState
    );
    device.close().unwrap();
}

#[test]
fn every_stop_path_reaches_the_recorder_with_its_own_reason() {
    let db = Db::new();
    let recorder = FakeRecorder::new(true);
    let (device, first) = open_with_patient(&db, &recorder, true);
    let second = device
        .add_patient("Synthetic ankle".into(), Some("Hall 3".into()), now_ms())
        .unwrap();
    device.set_mode(second.clone(), true).unwrap();

    device.start_capture(first.clone(), now_ms()).unwrap();
    device
        .select_patient(Some(second.clone()), now_ms())
        .unwrap();
    let snapshot = device.snapshot().unwrap();
    assert!(matches!(
        snapshot.patients[0].recording.status,
        RecorderPhase::Paused
    ));
    assert_eq!(
        snapshot.patients[0].recording.reason.as_deref(),
        Some("patient_switch")
    );
    device.start_capture(second.clone(), now_ms()).unwrap();
    device.end_shift(now_ms()).unwrap();

    assert_eq!(recorder.0.lock().unwrap().stops, 2);
    assert!(device.shifts().unwrap().iter().all(|s| !s.is_open));
    // Each segment's two chunks were collected and sealed at its stop.
    assert_eq!(device.audio_status().unwrap().awaiting_upload, 4);
    device.close().unwrap();
}

#[test]
fn recorder_refusals_are_typed_and_record_nothing() {
    let db = Db::new();
    let recorder = FakeRecorder::new(false);
    let (device, patient) = open_with_patient(&db, &recorder, true);
    let p = device.snapshot().unwrap().patients[0].clone();
    assert!(!p.solo_eligible && !p.recording.hardware_available);
    assert_eq!(
        device.start_capture(patient.clone(), now_ms()).unwrap_err(),
        FfiError::InvalidState
    );

    recorder.0.lock().unwrap().available = true;
    for (thrown, seen) in [
        (FfiError::Busy, FfiError::Busy),
        (FfiError::Storage, FfiError::Storage),
        (FfiError::Internal, FfiError::Internal),
        (FfiError::Conflict, FfiError::InvalidState),
    ] {
        recorder.0.lock().unwrap().fail_start = Some(thrown);
        assert_eq!(
            device.start_capture(patient.clone(), now_ms()).unwrap_err(),
            seen
        );
        let recording = device.snapshot().unwrap().patients[0].recording.clone();
        assert!(matches!(recording.status, RecorderPhase::Unavailable));
        assert!(recording.segment_id.is_none());
    }

    // Ambient without granted consent is refused before the recorder is asked.
    recorder.0.lock().unwrap().fail_start = None;
    device.set_mode(patient.clone(), false).unwrap();
    assert!(!device.snapshot().unwrap().patients[0].ambient_eligible);
    assert_eq!(
        device.start_capture(patient, now_ms()).unwrap_err(),
        FfiError::InvalidState
    );
    assert!(recorder.0.lock().unwrap().started.is_empty());
    device.close().unwrap();
}

#[test]
fn foreign_callback_errors_are_internal_and_the_interface_is_version_6() {
    let error: FfiError =
        uniffi::UnexpectedUniFFICallbackError::new("ER_FFI_PRIVATE_SENTINEL").into();
    assert_eq!(error, FfiError::Internal);
    assert_eq!(error.to_string(), "ER_INTERNAL");
    assert_eq!(device_interface_version().unwrap(), 6);
    let codes: Vec<_> = [
        PauseReason::Clinician,
        PauseReason::AudioInterrupted,
        PauseReason::AudioRouteChanged,
        PauseReason::MediaServicesReset,
        PauseReason::RecorderFailed,
    ]
    .map(|r| r.code())
    .into();
    assert_eq!(
        codes,
        [
            "clinician_pause",
            "audio_interrupted",
            "audio_route_changed",
            "media_services_reset",
            "recorder_failed"
        ]
    );
}
