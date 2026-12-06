import SwiftUI

/// Counts what a conversation builds: its rows and the messages it reads. Tests give one to
/// hold a long thread to building only the rows in sight; the app gives none and
/// counts nothing.
@MainActor
final class HubTranscriptProbe {
    /// Rows whose body was built.
    private(set) var rows = 0
    /// Messages whose reading was asked for (``HubRichText/document(of:id:)``).
    private(set) var documents = 0

    func noteRow() {
        rows += 1
    }

    func noteDocument() {
        documents += 1
    }
}

extension EnvironmentValues {
    /// What counts the rows a conversation builds; nil outside tests.
    @Entry var hubTranscriptProbe: HubTranscriptProbe?
}
