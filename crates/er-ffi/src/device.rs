//! Explicit phone DTOs and conversions; raw domain events stay private.
use super::{DeviceConfig, FfiError, ffi_guard};
use er_device::{DeviceError, DeviceHandle};
use std::{panic::AssertUnwindSafe, sync::Arc};
use uuid::Uuid;

#[derive(Clone, Debug, uniffi::Enum)]
pub enum MedicationKindDto {
    Home,
    AdministeredInEd,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct MedicationInput {
    pub name: String,
    pub dose: String,
    pub route: Option<String>,
    pub kind: MedicationKindDto,
    pub frequency: String,
    pub administered_at_ms: i64,
}
#[derive(Clone, Debug, uniffi::Enum)]
pub enum DispositionInput {
    Discharge {
        instructions: String,
        follow_up: Option<String>,
    },
    Admit {
        service: String,
        bed: Option<String>,
    },
    Transfer {
        destination: String,
        reason: Option<String>,
    },
    Ama,
    Lwbs,
}
#[derive(Clone, Debug, uniffi::Enum)]
pub enum VitalKind {
    HeartRate,
    Systolic,
    Diastolic,
    RespiratoryRate,
    Temperature,
    SpO2,
    Pain,
}
#[derive(Clone, Debug, uniffi::Enum)]
pub enum ObjectiveInput {
    Lab {
        name: String,
        value: f64,
        unit: String,
        abnormal: bool,
    },
    Imaging {
        modality: String,
        body_part: String,
        impression: String,
        critical: bool,
    },
    Vital {
        kind: VitalKind,
        value: f64,
        unit: String,
    },
}

#[uniffi::export(callback_interface)]
pub trait DeviceChangeListener: Send + Sync {
    fn invalidated(&self, revision: u64);
}
struct ListenerAdapter(Box<dyn DeviceChangeListener>);
impl er_device::DeviceListener for ListenerAdapter {
    fn invalidated(&self, revision: u64) {
        self.0.invalidated(revision);
    }
}

#[derive(uniffi::Object)]
pub struct ErDevice {
    handle: DeviceHandle,
}
impl ErDevice {
    fn call<T: Send + 'static>(
        &self,
        mutation: bool,
        action: impl FnOnce(&mut er_device::DeviceCore) -> er_device::Result<T> + Send + 'static,
    ) -> Result<T, FfiError> {
        ffi_guard(AssertUnwindSafe(|| {
            self.handle.execute(mutation, action).map_err(Into::into)
        }))
    }
}
#[uniffi::export]
impl ErDevice {
    /// Open without a recorder: recording stays unavailable.
    #[uniffi::constructor]
    pub fn new(config: DeviceConfig) -> Result<Arc<Self>, FfiError> {
        ffi_guard(|| {
            let config = super::validate_config(config)?;
            Ok(Arc::new(Self {
                handle: DeviceHandle::open(er_device::DeviceConfig {
                    database_path: config.database_path,
                    account_scope: config.account_scope,
                })?,
            }))
        })
    }
    /// Open with the platform recorder. Its callbacks run on the core's command
    /// thread; see [`CaptureAdapter`].
    #[uniffi::constructor]
    pub fn with_recorder(
        config: DeviceConfig,
        recorder: Box<dyn CaptureAdapter>,
    ) -> Result<Arc<Self>, FfiError> {
        ffi_guard(AssertUnwindSafe(|| {
            let config = super::validate_config(config)?;
            Ok(Arc::new(Self {
                handle: DeviceHandle::open_with_capture(
                    er_device::DeviceConfig {
                        database_path: config.database_path,
                        account_scope: config.account_scope,
                    },
                    Box::new(RecorderAdapter(recorder)),
                )?,
            }))
        }))
    }
    pub fn close(&self) -> Result<(), FfiError> {
        ffi_guard(AssertUnwindSafe(|| self.handle.close().map_err(Into::into)))
    }
    pub fn snapshot(&self) -> Result<DeviceSnapshotDto, FfiError> {
        self.call(false, |c| Ok(c.view().into()))
    }
    pub fn shifts(&self) -> Result<Vec<ShiftDto>, FfiError> {
        self.call(false, |c| {
            Ok(c.shifts().into_iter().map(Into::into).collect())
        })
    }
    pub fn start_shift(&self, at_ms: i64) -> Result<String, FfiError> {
        self.call(true, move |c| c.start_shift(at_ms))
    }
    pub fn end_shift(&self, at_ms: i64) -> Result<(), FfiError> {
        self.call(true, move |c| c.end_shift(at_ms))
    }
    pub fn add_patient(
        &self,
        complaint: String,
        room: Option<String>,
        at_ms: i64,
    ) -> Result<String, FfiError> {
        self.call(true, move |c| c.add_patient(complaint, room, at_ms))
    }
    pub fn select_patient(&self, patient_id: Option<String>, at_ms: i64) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.select_patient(
                patient_id.as_deref().map(er_device::core::id).transpose()?,
                at_ms,
            )
        })
    }
    pub fn set_consent(
        &self,
        patient_id: String,
        status: ConsentChoice,
        policy_version: String,
        expected_revision: u64,
        at_ms: i64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.set_consent(
                er_device::core::id(&patient_id)?,
                status.into(),
                policy_version,
                expected_revision,
                at_ms,
            )
        })
    }
    pub fn set_mode(&self, patient_id: String, solo: bool) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.set_mode(er_device::core::id(&patient_id)?, solo)
        })
    }
    pub fn note(&self, patient_id: String) -> Result<NoteDto, FfiError> {
        self.call(false, move |c| {
            Ok(c.note_view(er_device::core::id(&patient_id)?)?.into())
        })
    }
    pub fn chart_context(&self, patient_id: String) -> Result<Vec<ChartContextDto>, FfiError> {
        self.call(false, move |c| {
            Ok(c.contexts(er_device::core::id(&patient_id)?)?
                .into_iter()
                .map(Into::into)
                .collect())
        })
    }
    pub fn save_context(
        &self,
        input: ChartContextDto,
        expected_version: u64,
    ) -> Result<String, FfiError> {
        self.call(true, move |c| {
            c.save_context(input.into(), expected_version)
        })
    }
    pub fn save_manual_draft(
        &self,
        patient_id: String,
        text: String,
        expected_revision: u64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.save_manual_draft(er_device::core::id(&patient_id)?, text, expected_revision)
        })
    }
    pub fn save_definition(
        &self,
        input: DefinitionDto,
        expected_version: u64,
    ) -> Result<String, FfiError> {
        self.call(true, move |c| {
            c.save_definition(input.into(), expected_version)
        })
    }
    pub fn definition_versions(
        &self,
        definition_id: String,
    ) -> Result<Vec<DefinitionDto>, FfiError> {
        self.call(false, move |c| {
            Ok(c.definition_versions(er_device::core::id(&definition_id)?)
                .into_iter()
                .map(Into::into)
                .collect())
        })
    }
    pub fn duplicate_definition(
        &self,
        definition_id: String,
        name: String,
    ) -> Result<String, FfiError> {
        self.call(true, move |c| {
            c.duplicate_definition(er_device::core::id(&definition_id)?, name)
        })
    }
    pub fn restore_definition(
        &self,
        definition_id: String,
        version: u64,
        expected_version: u64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.restore_definition(
                er_device::core::id(&definition_id)?,
                version,
                expected_version,
            )
        })
    }
    pub fn record_objective(
        &self,
        patient_id: String,
        input: ObjectiveInput,
        at_ms: i64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            use er_domain::result::{ImagingResult, LabResult, ResultType, VitalSign, VitalType};
            let p = er_device::core::id(&patient_id)?;
            let result_type = match input {
                ObjectiveInput::Lab {
                    name,
                    value,
                    unit,
                    abnormal,
                } => ResultType::Lab(LabResult {
                    fhir_id: None,
                    loinc_code: None,
                    display_name: name,
                    value,
                    unit,
                    reference_range: None,
                    is_abnormal: abnormal,
                }),
                ObjectiveInput::Imaging {
                    modality,
                    body_part,
                    impression,
                    critical,
                } => ResultType::Imaging(ImagingResult {
                    modality,
                    body_part,
                    impression,
                    is_critical: critical,
                }),
                ObjectiveInput::Vital { kind, value, unit } => ResultType::Vital(VitalSign {
                    vital_type: match kind {
                        VitalKind::HeartRate => VitalType::HeartRate,
                        VitalKind::Systolic => VitalType::BloodPressureSystolic,
                        VitalKind::Diastolic => VitalType::BloodPressureDiastolic,
                        VitalKind::RespiratoryRate => VitalType::RespiratoryRate,
                        VitalKind::Temperature => VitalType::Temperature,
                        VitalKind::SpO2 => VitalType::SpO2,
                        VitalKind::Pain => VitalType::Pain,
                    },
                    value,
                    unit,
                }),
            };
            c.record_result(
                p,
                er_domain::ClinicalResult {
                    id: Uuid::now_v7(),
                    patient_id: p,
                    source: er_domain::ResultSource::Manual,
                    timestamp: er_device::core::timestamp(at_ms)?,
                    result_type,
                },
                at_ms,
            )
        })
    }
    pub fn record_medication(
        &self,
        patient_id: String,
        input: MedicationInput,
        at_ms: i64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            let p = er_device::core::id(&patient_id)?;
            c.record_medication(
                p,
                er_domain::Medication {
                    id: Uuid::now_v7(),
                    patient_id: p,
                    name: input.name,
                    dose: input.dose,
                    route: input.route,
                    rxnorm_code: None,
                    kind: match input.kind {
                        MedicationKindDto::Home => er_domain::MedicationKind::Home,
                        MedicationKindDto::AdministeredInEd => {
                            er_domain::MedicationKind::AdministeredInEd
                        }
                    },
                    administered_at: er_device::core::timestamp(input.administered_at_ms)?,
                    frequency: input.frequency,
                },
                at_ms,
            )
        })
    }
    pub fn record_diagnosis(
        &self,
        patient_id: String,
        text: String,
        icd10_code: Option<String>,
        primary: bool,
        at_ms: i64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            let p = er_device::core::id(&patient_id)?;
            c.record_diagnosis(
                p,
                er_domain::Diagnosis {
                    id: Uuid::now_v7(),
                    patient_id: p,
                    text,
                    icd10_code,
                    is_primary: primary,
                },
                at_ms,
            )
        })
    }
    pub fn record_data_reviewed(
        &self,
        patient_id: String,
        text: String,
        at_ms: i64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.record_data_reviewed(er_device::core::id(&patient_id)?, text, at_ms)
        })
    }
    pub fn set_disposition(
        &self,
        patient_id: String,
        input: DispositionInput,
        at_ms: i64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            use er_domain::Disposition;
            let disposition = match input {
                DispositionInput::Discharge {
                    instructions,
                    follow_up,
                } => Disposition::Discharge {
                    instructions,
                    follow_up,
                },
                DispositionInput::Admit { service, bed } => Disposition::Admit { service, bed },
                DispositionInput::Transfer {
                    destination,
                    reason,
                } => Disposition::Transfer {
                    destination,
                    reason,
                },
                DispositionInput::Ama => Disposition::AMA,
                DispositionInput::Lwbs => Disposition::LWBS,
            };
            c.set_disposition(er_device::core::id(&patient_id)?, disposition, at_ms)
        })
    }
    pub fn review_ready(&self, patient_id: String, at_ms: i64) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.review_ready(er_device::core::id(&patient_id)?, at_ms)
        })
    }
    pub fn sign(
        &self,
        patient_id: String,
        expected_version: u64,
        at_ms: i64,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.sign(er_device::core::id(&patient_id)?, expected_version, at_ms)
        })
    }
    pub fn export_note(&self, patient_id: String) -> Result<String, FfiError> {
        self.call(false, move |c| {
            c.export_note(er_device::core::id(&patient_id)?)
        })
    }
    pub fn set_listener(
        &self,
        listener: Option<Box<dyn DeviceChangeListener>>,
    ) -> Result<(), FfiError> {
        ffi_guard(AssertUnwindSafe(|| {
            self.handle
                .set_listener(
                    listener.map(|l| {
                        Arc::new(ListenerAdapter(l)) as Arc<dyn er_device::DeviceListener>
                    }),
                )
                .map_err(Into::into)
        }))
    }
}
#[cfg(feature = "ffi-test")]
#[uniffi::export]
impl ErDevice {
    pub fn panic_device_for_test(&self) -> Result<(), FfiError> {
        self.call(true, |_| panic!("ER_FFI_PRIVATE_SENTINEL"))
    }
}

/// 4: the platform recorder and recording commands (Step 4).
#[uniffi::export]
pub fn device_interface_version() -> Result<u32, FfiError> {
    ffi_guard(|| Ok(7))
}

impl From<DeviceError> for FfiError {
    fn from(e: DeviceError) -> Self {
        match e {
            DeviceError::InvalidInput => Self::InvalidInput,
            DeviceError::InvalidState => Self::InvalidState,
            DeviceError::NotFound => Self::NotFound,
            DeviceError::Conflict => Self::Conflict,
            DeviceError::Scope => Self::Scope,
            DeviceError::Storage => Self::Storage,
            DeviceError::Recovery => Self::Recovery,
            DeviceError::Closed => Self::Closed,
            DeviceError::Busy => Self::Busy,
            DeviceError::Internal => Self::Internal,
        }
    }
}
#[derive(Clone, Debug, uniffi::Enum)]
pub enum ConsentChoice {
    Unknown,
    Granted,
    Declined,
    Revoked,
}
impl From<er_device::ConsentStatus> for ConsentChoice {
    fn from(v: er_device::ConsentStatus) -> Self {
        match v {
            er_device::ConsentStatus::Unknown => Self::Unknown,
            er_device::ConsentStatus::Granted => Self::Granted,
            er_device::ConsentStatus::Declined => Self::Declined,
            er_device::ConsentStatus::Revoked => Self::Revoked,
        }
    }
}
impl From<ConsentChoice> for er_device::ConsentStatus {
    fn from(v: ConsentChoice) -> Self {
        match v {
            ConsentChoice::Unknown => Self::Unknown,
            ConsentChoice::Granted => Self::Granted,
            ConsentChoice::Declined => Self::Declined,
            ConsentChoice::Revoked => Self::Revoked,
        }
    }
}
#[derive(Clone, Debug, uniffi::Enum)]
pub enum ChartCategory {
    History,
    Medication,
    Vital,
    Lab,
    Imaging,
    Treatment,
    Diagnosis,
}
impl From<er_device::ContextCategory> for ChartCategory {
    fn from(v: er_device::ContextCategory) -> Self {
        match v {
            er_device::ContextCategory::History => Self::History,
            er_device::ContextCategory::Medication => Self::Medication,
            er_device::ContextCategory::Vital => Self::Vital,
            er_device::ContextCategory::Lab => Self::Lab,
            er_device::ContextCategory::Imaging => Self::Imaging,
            er_device::ContextCategory::Treatment => Self::Treatment,
            er_device::ContextCategory::Diagnosis => Self::Diagnosis,
        }
    }
}
impl From<ChartCategory> for er_device::ContextCategory {
    fn from(v: ChartCategory) -> Self {
        match v {
            ChartCategory::History => Self::History,
            ChartCategory::Medication => Self::Medication,
            ChartCategory::Vital => Self::Vital,
            ChartCategory::Lab => Self::Lab,
            ChartCategory::Imaging => Self::Imaging,
            ChartCategory::Treatment => Self::Treatment,
            ChartCategory::Diagnosis => Self::Diagnosis,
        }
    }
}
#[derive(Clone, Debug, uniffi::Enum)]
pub enum DefinitionKindDto {
    Template,
    AdmissionMessage,
    DischargeInstructions,
    Custom,
}
impl From<er_device::DefinitionKind> for DefinitionKindDto {
    fn from(v: er_device::DefinitionKind) -> Self {
        match v {
            er_device::DefinitionKind::Template => Self::Template,
            er_device::DefinitionKind::AdmissionMessage => Self::AdmissionMessage,
            er_device::DefinitionKind::DischargeInstructions => Self::DischargeInstructions,
            er_device::DefinitionKind::Custom => Self::Custom,
        }
    }
}
impl From<DefinitionKindDto> for er_device::DefinitionKind {
    fn from(v: DefinitionKindDto) -> Self {
        match v {
            DefinitionKindDto::Template => Self::Template,
            DefinitionKindDto::AdmissionMessage => Self::AdmissionMessage,
            DefinitionKindDto::DischargeInstructions => Self::DischargeInstructions,
            DefinitionKindDto::Custom => Self::Custom,
        }
    }
}
#[derive(Clone, Debug, uniffi::Enum)]
pub enum RecorderPhase {
    Unavailable,
    Ready,
    Recording,
    Paused,
    Interrupted,
    PendingStop,
}
impl From<er_device::RecorderStatus> for RecorderPhase {
    fn from(v: er_device::RecorderStatus) -> Self {
        match v {
            er_device::RecorderStatus::Unavailable => Self::Unavailable,
            er_device::RecorderStatus::Ready => Self::Ready,
            er_device::RecorderStatus::Recording => Self::Recording,
            er_device::RecorderStatus::Paused => Self::Paused,
            er_device::RecorderStatus::Interrupted => Self::Interrupted,
            er_device::RecorderStatus::PendingStop => Self::PendingStop,
        }
    }
}
impl From<RecorderPhase> for er_device::RecorderStatus {
    fn from(v: RecorderPhase) -> Self {
        match v {
            RecorderPhase::Unavailable => Self::Unavailable,
            RecorderPhase::Ready => Self::Ready,
            RecorderPhase::Recording => Self::Recording,
            RecorderPhase::Paused => Self::Paused,
            RecorderPhase::Interrupted => Self::Interrupted,
            RecorderPhase::PendingStop => Self::PendingStop,
        }
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct ShiftDto {
    pub id: String,
    pub started_at_ms: i64,
    pub ended_at_ms: Option<i64>,
    pub selected_patient_id: Option<String>,
    pub is_open: bool,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct ConsentDto {
    pub patient_id: String,
    pub status: ConsentChoice,
    pub recorded_at_ms: Option<i64>,
    pub policy_version: Option<String>,
    pub revision: u64,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct RecordingStateDto {
    pub patient_id: String,
    pub solo: bool,
    pub source: String,
    pub segment_id: Option<String>,
    pub status: RecorderPhase,
    pub boundary_at_ms: Option<i64>,
    pub reason: Option<String>,
    pub hardware_available: bool,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct PatientDto {
    pub created_at_ms: i64,
    pub id: String,
    pub complaint: String,
    pub room: Option<String>,
    pub phase: ClinicalPhaseDto,
    pub position: u32,
    pub ambient_eligible: bool,
    pub solo_eligible: bool,
    pub consent: ConsentDto,
    pub recording: RecordingStateDto,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct NoteDto {
    pub last_activity_at_ms: i64,
    pub encounters: Vec<EncounterDto>,
    pub sections: Vec<NoteSectionDto>,
    pub disposition_kind: Option<String>,
    pub patient_id: String,
    pub phase: ClinicalPhaseDto,
    pub hpi: Option<String>,
    pub ros: Option<String>,
    pub exam: Option<String>,
    pub mdm: Option<String>,
    pub disposition: Option<String>,
    pub disposition_text: Option<String>,
    pub objective_items: Vec<ObjectiveDto>,
    pub results: Vec<String>,
    pub medications: Vec<String>,
    pub diagnoses: Vec<String>,
    pub data_reviewed: Vec<String>,
    pub encounter_count: u32,
    pub audit_count: u64,
    pub projection_version: u64,
    pub signature_confirmed: bool,
    pub recovery_required: bool,
    pub manual_draft: Option<String>,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct ChartContextDto {
    pub id: String,
    pub patient_id: String,
    pub version: u64,
    pub category: ChartCategory,
    pub text: String,
    pub source: String,
    pub clinical_at_ms: Option<i64>,
    pub entered_at_ms: i64,
    pub reviewed: bool,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct SectionPreferenceDto {
    pub section: String,
    pub instructions: String,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct DefinitionDto {
    pub id: String,
    pub version: u64,
    pub name: String,
    pub kind: DefinitionKindDto,
    pub instructions: String,
    pub sections: Vec<SectionPreferenceDto>,
    pub archived: bool,
    pub is_default: bool,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct DeviceSnapshotDto {
    pub revision: u64,
    pub shift: Option<ShiftDto>,
    pub patients: Vec<PatientDto>,
    pub definitions: Vec<DefinitionDto>,
}
impl From<er_device::ShiftView> for ShiftDto {
    fn from(v: er_device::ShiftView) -> Self {
        Self {
            id: v.id,
            started_at_ms: v.started_at_ms,
            ended_at_ms: v.ended_at_ms,
            selected_patient_id: v.selected_patient_id,
            is_open: v.is_open,
        }
    }
}
impl From<er_device::ConsentView> for ConsentDto {
    fn from(v: er_device::ConsentView) -> Self {
        Self {
            patient_id: v.patient_id,
            status: v.status.into(),
            recorded_at_ms: v.recorded_at_ms,
            policy_version: v.policy_version,
            revision: v.revision,
        }
    }
}
impl From<er_device::RecordingView> for RecordingStateDto {
    fn from(v: er_device::RecordingView) -> Self {
        Self {
            patient_id: v.patient_id,
            solo: v.solo,
            source: v.source,
            segment_id: v.segment_id,
            status: v.status.into(),
            boundary_at_ms: v.boundary_at_ms,
            reason: v.reason,
            hardware_available: v.hardware_available,
        }
    }
}
impl From<er_device::PatientView> for PatientDto {
    fn from(v: er_device::PatientView) -> Self {
        Self {
            created_at_ms: v.created_at_ms,
            id: v.id,
            complaint: v.complaint,
            room: v.room,
            phase: v.phase.into(),
            position: v.position,
            ambient_eligible: v.ambient_eligible,
            solo_eligible: v.solo_eligible,
            consent: v.consent.into(),
            recording: v.recording.into(),
        }
    }
}
impl From<er_device::NoteView> for NoteDto {
    fn from(v: er_device::NoteView) -> Self {
        Self {
            last_activity_at_ms: v.last_activity_at_ms,
            encounters: v.encounters.into_iter().map(Into::into).collect(),
            sections: v.sections.into_iter().map(Into::into).collect(),
            disposition_kind: v.disposition_kind,
            patient_id: v.patient_id,
            phase: v.phase.into(),
            hpi: v.hpi,
            ros: v.ros,
            exam: v.exam,
            mdm: v.mdm,
            disposition: v.disposition,
            disposition_text: v.disposition_text,
            objective_items: v.objective_items.into_iter().map(Into::into).collect(),
            results: v.results,
            medications: v.medications,
            diagnoses: v.diagnoses,
            data_reviewed: v.data_reviewed,
            encounter_count: v.encounter_count,
            audit_count: v.audit_count,
            projection_version: v.projection_version,
            signature_confirmed: v.signature_confirmed,
            recovery_required: v.recovery_required,
            manual_draft: v.manual_draft,
        }
    }
}
impl From<er_device::ContextView> for ChartContextDto {
    fn from(v: er_device::ContextView) -> Self {
        Self {
            id: v.id,
            patient_id: v.patient_id,
            version: v.version,
            category: v.category.into(),
            text: v.text,
            source: v.source,
            clinical_at_ms: v.clinical_at_ms,
            entered_at_ms: v.entered_at_ms,
            reviewed: v.reviewed,
        }
    }
}
impl From<ChartContextDto> for er_device::ContextView {
    fn from(v: ChartContextDto) -> Self {
        Self {
            id: v.id,
            patient_id: v.patient_id,
            version: v.version,
            category: v.category.into(),
            text: v.text,
            source: v.source,
            clinical_at_ms: v.clinical_at_ms,
            entered_at_ms: v.entered_at_ms,
            reviewed: v.reviewed,
        }
    }
}
impl From<er_device::SectionView> for SectionPreferenceDto {
    fn from(v: er_device::SectionView) -> Self {
        Self {
            section: v.section,
            instructions: v.instructions,
        }
    }
}
impl From<SectionPreferenceDto> for er_device::SectionView {
    fn from(v: SectionPreferenceDto) -> Self {
        Self {
            section: v.section,
            instructions: v.instructions,
        }
    }
}
impl From<er_device::DefinitionView> for DefinitionDto {
    fn from(v: er_device::DefinitionView) -> Self {
        Self {
            id: v.id,
            version: v.version,
            name: v.name,
            kind: v.kind.into(),
            instructions: v.instructions,
            sections: v.sections.into_iter().map(Into::into).collect(),
            archived: v.archived,
            is_default: v.is_default,
        }
    }
}
impl From<DefinitionDto> for er_device::DefinitionView {
    fn from(v: DefinitionDto) -> Self {
        Self {
            id: v.id,
            version: v.version,
            name: v.name,
            kind: v.kind.into(),
            instructions: v.instructions,
            sections: v.sections.into_iter().map(Into::into).collect(),
            archived: v.archived,
            is_default: v.is_default,
        }
    }
}
impl From<er_device::DeviceView> for DeviceSnapshotDto {
    fn from(v: er_device::DeviceView) -> Self {
        Self {
            revision: v.revision,
            shift: v.shift.map(Into::into),
            patients: v.patients.into_iter().map(Into::into).collect(),
            definitions: v.definitions.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Clone, Debug, uniffi::Enum)]
pub enum ClinicalPhaseDto {
    Registered,
    Encountering,
    Idle,
    Finalizing,
    PendingSignOff,
    Signed,
}
impl From<er_device::ClinicalPhase> for ClinicalPhaseDto {
    fn from(p: er_device::ClinicalPhase) -> Self {
        match p {
            er_device::ClinicalPhase::Registered => Self::Registered,
            er_device::ClinicalPhase::Encountering => Self::Encountering,
            er_device::ClinicalPhase::Idle => Self::Idle,
            er_device::ClinicalPhase::Finalizing => Self::Finalizing,
            er_device::ClinicalPhase::PendingSignOff => Self::PendingSignOff,
            er_device::ClinicalPhase::Signed => Self::Signed,
        }
    }
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct ObjectiveDto {
    pub flag: Option<String>,
    pub value: Option<f64>,
    pub unit: Option<String>,
    pub id: String,
    pub category: ChartCategory,
    pub summary: String,
    pub source: String,
    pub clinical_at_ms: Option<i64>,
}
impl From<er_device::ObjectiveView> for ObjectiveDto {
    fn from(v: er_device::ObjectiveView) -> Self {
        Self {
            flag: v.flag,
            value: v.value,
            unit: v.unit,
            id: v.id,
            category: v.category.into(),
            summary: v.summary,
            source: v.source,
            clinical_at_ms: v.clinical_at_ms,
        }
    }
}

/// Auth remains platform-owned. The callback runs on the network worker.
#[uniffi::export(callback_interface)]
pub trait AccessTokenSource: Send + Sync {
    fn access_token(&self, force_refresh: bool) -> Result<String, FfiError>;
}
struct TokenAdapter(Box<dyn AccessTokenSource>);
impl er_device::AccessTokenProvider for TokenAdapter {
    fn access_token(&self, refresh: bool) -> er_device::Result<String> {
        self.0
            .access_token(refresh)
            .map_err(|_| DeviceError::InvalidState)
    }
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct SyncConfigDto {
    pub server_origin: String,
    pub organization_id: String,
    pub clinician_id: String,
}
#[derive(Clone, Debug, uniffi::Record)]
pub struct SyncStatusDto {
    pub last_success_at_ms: Option<i64>,
    pub status: String,
    pub queued_events: u64,
    pub awaiting_download: u64,
    pub conflicts: u64,
    pub retry_at_ms: Option<i64>,
    pub local_only_preferences: bool,
    pub local_only_context: bool,
}
impl From<er_device::SyncView> for SyncStatusDto {
    fn from(v: er_device::SyncView) -> Self {
        Self {
            last_success_at_ms: v.last_success_at_ms,
            status: v.status,
            queued_events: v.queued_events,
            awaiting_download: v.awaiting_download,
            conflicts: v.conflicts,
            retry_at_ms: v.retry_at_ms,
            local_only_preferences: v.local_only_preferences,
            local_only_context: v.local_only_context,
        }
    }
}
#[uniffi::export]
impl ErDevice {
    pub fn sync_now(
        &self,
        config: SyncConfigDto,
        tokens: Box<dyn AccessTokenSource>,
    ) -> Result<SyncStatusDto, FfiError> {
        ffi_guard(AssertUnwindSafe(|| {
            let config = er_device::SyncConfig {
                origin: config.server_origin,
                organization: er_device::core::id(&config.organization_id)?,
                clinician: er_device::core::id(&config.clinician_id)?,
            };
            Ok(self
                .handle
                .synchronize(config, Arc::new(TokenAdapter(tokens)))?
                .into())
        }))
    }
    pub fn sync_status(&self) -> Result<SyncStatusDto, FfiError> {
        ffi_guard(AssertUnwindSafe(|| Ok(self.handle.sync_status()?.into())))
    }
    pub fn discard_sync_conflict(
        &self,
        patient_id: String,
        event_id: String,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.discard_sync_conflict(
                er_device::core::id(&patient_id)?,
                er_device::core::id(&event_id)?,
            )
        })
    }
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct SyncConflictDto {
    pub event_id: String,
    pub patient_id: String,
    pub room: Option<String>,
    pub complaint: String,
    pub kind: String,
    pub summary: Option<String>,
    pub occurred_at_ms: i64,
    pub reason: String,
    pub can_discard: bool,
}
impl From<er_device::ConflictView> for SyncConflictDto {
    fn from(v: er_device::ConflictView) -> Self {
        Self {
            event_id: v.event_id,
            patient_id: v.patient_id,
            room: v.room,
            complaint: v.complaint,
            kind: v.kind,
            summary: v.summary,
            occurred_at_ms: v.occurred_at_ms,
            reason: v.reason,
            can_discard: v.can_discard,
        }
    }
}
#[uniffi::export]
impl ErDevice {
    pub fn sync_conflicts(&self) -> Result<Vec<SyncConflictDto>, FfiError> {
        self.call(false, |c| {
            Ok(c.sync_conflicts()?.into_iter().map(Into::into).collect())
        })
    }
}

#[uniffi::export]
impl ErDevice {
    pub fn poll_sync(
        &self,
        config: SyncConfigDto,
        tokens: Box<dyn AccessTokenSource>,
    ) -> Result<SyncStatusDto, FfiError> {
        ffi_guard(AssertUnwindSafe(|| {
            let config = er_device::SyncConfig {
                origin: config.server_origin,
                organization: er_device::core::id(&config.organization_id)?,
                clinician: er_device::core::id(&config.clinician_id)?,
            };
            Ok(self
                .handle
                .poll_synchronization(config, Arc::new(TokenAdapter(tokens)))?
                .into())
        }))
    }
}

/// The platform recorder (Step 4). It encodes chunk files into `directory` and
/// hands each one over by renaming it, following the rules in
/// `er_device::audio`. Rust calls these methods on its command thread while the
/// command that needs them is running, so an implementation must:
/// - answer `available` from cached state, without waiting;
/// - never call back into `ErDevice` from these methods (that waits for this
///   same thread), and never wait on the queue or actor that is waiting for the
///   command, including the main thread;
/// - return from `stop` only after every chunk, including the trailing one, is
///   renamed into place, and return success from `stop` when nothing is recording.
#[uniffi::export(callback_interface)]
pub trait CaptureAdapter: Send + Sync {
    fn available(&self) -> bool;
    fn start(
        &self,
        patient_id: String,
        segment_id: String,
        solo: bool,
        directory: String,
    ) -> Result<(), FfiError>;
    fn stop(&self) -> Result<(), FfiError>;
}
struct RecorderAdapter(Box<dyn CaptureAdapter>);
impl er_device::CaptureAdapter for RecorderAdapter {
    fn available(&self) -> bool {
        self.0.available()
    }
    fn start(
        &mut self,
        patient: Uuid,
        segment: Uuid,
        solo: bool,
        directory: &std::path::Path,
    ) -> er_device::Result<()> {
        let directory = directory.to_str().ok_or(DeviceError::Storage)?.to_owned();
        self.0
            .start(patient.to_string(), segment.to_string(), solo, directory)
            .map_err(recorder_error)
    }
    fn stop(&mut self) -> er_device::Result<()> {
        self.0.stop().map_err(recorder_error)
    }
}
/// A recorder failure keeps its category where the caller can act on it (try
/// again, free storage); anything else means the recorder couldn't do it.
fn recorder_error(error: FfiError) -> DeviceError {
    match error {
        FfiError::Busy => DeviceError::Busy,
        FfiError::Storage => DeviceError::Storage,
        FfiError::Internal => DeviceError::Internal,
        _ => DeviceError::InvalidState,
    }
}

/// Why a recording stopped. Fixed codes only: the reason is stored and shown,
/// so it never carries free text.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PauseReason {
    /// The clinician paused or stopped.
    Clinician,
    /// The system took the microphone (a call, Siri, another app's session).
    AudioInterrupted,
    /// The audio input changed or the recorder's engine was reconfigured.
    AudioRouteChanged,
    /// The system's media services restarted.
    MediaServicesReset,
    /// The recorder failed on its own (for example, a file could not be written).
    RecorderFailed,
}
impl PauseReason {
    pub(crate) fn code(self) -> &'static str {
        match self {
            Self::Clinician => "clinician_pause",
            Self::AudioInterrupted => "audio_interrupted",
            Self::AudioRouteChanged => "audio_route_changed",
            Self::MediaServicesReset => "media_services_reset",
            Self::RecorderFailed => "recorder_failed",
        }
    }
}

/// Where the phone's audio chunks are. Counts only: no audio, paths or URLs.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct AudioStatusDto {
    /// Owned by the core, waiting for the network.
    pub awaiting_upload: u64,
    /// Accepted by the server; the file stays until its transcript arrives.
    pub awaiting_transcript: u64,
    /// Transcribed by the server; the local file is deleted.
    pub processed: u64,
    /// Refused locally or by the server. Kept on disk; needs attention.
    pub rejected: u64,
    /// Finished files waiting behind an earlier chunk that hasn't arrived yet.
    pub not_yet_collected: u64,
    /// Files that belong to no known segment. Left untouched.
    pub unclaimed_files: u64,
    /// Temporary files left by a recorder that stopped mid-chunk. Never uploaded.
    pub unfinished_files: u64,
    /// Positions that never arrived in a stopped segment.
    pub missing_chunks: u64,
    /// Stopped segments with no usable audio.
    pub segments_without_audio: u64,
}
impl From<er_device::AudioView> for AudioStatusDto {
    fn from(v: er_device::AudioView) -> Self {
        Self {
            awaiting_upload: v.awaiting_upload,
            awaiting_transcript: v.awaiting_transcript,
            processed: v.processed,
            rejected: v.rejected,
            not_yet_collected: v.not_yet_collected,
            unclaimed_files: v.unclaimed_files,
            unfinished_files: v.unfinished_files,
            missing_chunks: v.missing_chunks,
            segments_without_audio: v.segments_without_audio,
        }
    }
}

#[uniffi::export]
impl ErDevice {
    /// Start a new segment for the selected patient and return its ID. Ambient
    /// needs granted consent; solo does not. The recorder's `start` has run, and
    /// succeeded, before this returns. Resuming after a pause is another call:
    /// a new segment, with chunk positions from 0.
    pub fn start_capture(&self, patient_id: String, at_ms: i64) -> Result<String, FfiError> {
        self.call(true, move |c| {
            c.start_capture(er_device::core::id(&patient_id)?, at_ms)
        })
    }
    /// Stop the patient's recording at `at_ms`, after the recorder has renamed
    /// its last chunk, then seal the segment. A failed recorder stop leaves the
    /// patient pending-stop; calling again finishes it.
    pub fn pause(
        &self,
        patient_id: String,
        at_ms: i64,
        reason: PauseReason,
    ) -> Result<(), FfiError> {
        self.call(true, move |c| {
            c.pause(
                er_device::core::id(&patient_id)?,
                at_ms,
                reason.code().into(),
            )
        })
    }
    /// The recorder's "a chunk is ready" nudge: take ownership of finished
    /// chunks. Carries no data, so a late or repeated nudge is harmless.
    pub fn collect_audio(&self) -> Result<AudioStatusDto, FfiError> {
        self.call(true, |c| Ok(c.collect_audio()?.into()))
    }
    pub fn audio_status(&self) -> Result<AudioStatusDto, FfiError> {
        self.call(false, |c| Ok(c.audio_status()?.into()))
    }
    /// Close a segment the app was killed in, at the end of the last chunk the
    /// recorder finished, and return that time. Never restarts the microphone.
    pub fn recover_interrupted(&self, patient_id: String) -> Result<i64, FfiError> {
        self.call(true, move |c| {
            c.recover_interrupted(er_device::core::id(&patient_id)?)
        })
    }
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct EncounterDto {
    pub id: String,
    pub number: u32,
    pub solo: bool,
    pub started_at_ms: i64,
    pub stopped_at_ms: Option<i64>,
    pub audio_status: String,
    pub transcript_ready: bool,
    pub summarized: bool,
}
impl From<er_device::EncounterView> for EncounterDto {
    fn from(v: er_device::EncounterView) -> Self {
        Self {
            id: v.id,
            number: v.number,
            solo: v.solo,
            started_at_ms: v.started_at_ms,
            stopped_at_ms: v.stopped_at_ms,
            audio_status: v.audio_status,
            transcript_ready: v.transcript_ready,
            summarized: v.summarized,
        }
    }
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct NoteSectionDto {
    pub section: String,
    pub content: String,
    pub version: u64,
    pub generated_at_ms: i64,
    pub source_encounter_ids: Vec<String>,
}
impl From<er_device::NoteSectionView> for NoteSectionDto {
    fn from(v: er_device::NoteSectionView) -> Self {
        Self {
            section: v.section,
            content: v.content,
            version: v.version,
            generated_at_ms: v.generated_at_ms,
            source_encounter_ids: v.source_encounter_ids,
        }
    }
}
