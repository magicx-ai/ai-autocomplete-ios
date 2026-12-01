import Foundation

// Values the server marks `need_confirmation`.
//
// An identified `input` token with `state: "need_confirmation"` is a value the
// user may still be typing ("San" on the way to "San Francisco"). It gets no
// pill and is not echoed as `identified_params`. A submit of the same text
// admits it into `identifiedParams`, so it lands in the result; any edit drops
// it until the next response. Mirrors vanilla's `waitingIdentified` in
// `AIAutocomplete.ts` and `waitIdentified` in `fetchController.ts`.

extension AIAutocompleteController {

    /// Records the response's waiting values, replacing the previous set.
    /// An answer to text the user has since changed is stale: its values
    /// never join a submit.
    func waitIdentified(from input: [InputItem], typedAtRequest: String) {
        let candidates = input
            .filter { $0.source == .identified && $0.state == .needConfirmation }
            .map { IdentifiedParamState(identified: $0) }
        guard !candidates.isEmpty, text == typedAtRequest else {
            waitingIdentified = nil
            return
        }
        waitingIdentified = HeldIdentified(text: typedAtRequest, candidates: candidates)
    }

    /// Admits the waiting values when the text is still the one they were
    /// read from. Called on every submit path (`submit()` and
    /// `prepareSubmit()`); never on typing.
    func admitWaitingIdentifiedForSubmit() {
        guard let waiting = waitingIdentified, waiting.text == text else { return }
        waitingIdentified = nil
        admitIdentified(waiting.candidates)
        refreshSegments()
    }
}
