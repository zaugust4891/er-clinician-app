/// The consent policy that every consent answer is recorded against.
///
/// The words the clinician reads are in the ErNoteDesign strings table (`Copy.Consent`), and
/// they are still waiting for counsel's text. When that text arrives, replace the words and
/// change `version` in the same commit, so each stored answer names the wording it was given
/// under.
public enum ConsentPolicy {
    /// Stored with each answer by the core (at most 128 bytes).
    public static let version = "synthetic-development-v1"
}
