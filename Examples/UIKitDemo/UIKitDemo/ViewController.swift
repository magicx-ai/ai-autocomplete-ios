import UIKit
import AIAutocompleteUIKit
// AIAutocompleteUIKit links Core transitively; this import is only needed to
// *name* the Core config types below (Xcode's MemberImportVisibility).
import AIAutocompleteCore

final class ViewController: UIViewController {
    /// The API key is read from the `AIAUTOCOMPLETE_API_KEY` environment
    /// variable so it never lands in source control. Set it in Xcode under
    /// Product → Scheme → Edit Scheme… → Run → Arguments → Environment
    /// Variables (the demo's scheme lives in gitignored xcuserdata).
    private static let apiKeyEnvVar = "AIAUTOCOMPLETE_API_KEY"

    /// The demo page background: white in light mode (the Figma Mobile frames'
    /// canvas), a near-black `#1c1c1c` grey in dark — deliberately darker than
    /// the dark frame's `#2b2b2b` so the SDK's black dark-mode surfaces read
    /// as cards against the page without the canvas competing with them.
    private static let pageBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 28 / 255, green: 28 / 255, blue: 28 / 255, alpha: 1)
            : .white
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Self.pageBackground
        title = "UIKit Demo"

        // UI-test launch: host the view against the runner's fixture server.
        if let config = UITestConfig.current {
            installUITestHost(config)
            return
        }

        let key = ProcessInfo.processInfo.environment[Self.apiKeyEnvVar]
        guard let key, !key.isEmpty else {
            showSetupMessage()
            return
        }
        installAutocomplete(apiKey: key)
    }

    private func installAutocomplete(apiKey: String) {
        // Leading-dot inference keeps the Core types (APIConfig / APIKeyConfig /
        // Configuration / AutocompleteResult) unnamed, so the demo target only
        // needs to link AIAutocompleteUIKit.
        let autocomplete = AIAutocompleteView(configuration: .init(
            apiConfig: .apiKey(.init(apiKey: apiKey)),
            onError: { error in
                print("[UIKitDemo] autocomplete error: \(error)")
            },
            onSubmit: { result in
                print("[UIKitDemo] submitted query: \(result.query)")
            }
        ))
        autocomplete.translatesAutoresizingMaskIntoConstraints = false

        // Tier 1 shows a built-in default submit button (the circular up-arrow
        // matching the Figma design, node 3307:454) that drives submit +
        // auto-reset — no setup needed. To supply your own, assign
        // `autocomplete.submitButtonView = customView`; to hide it entirely, set
        // `autocomplete.showsSubmitButton = false`.

        view.addSubview(autocomplete)
        NSLayoutConstraint.activate([
            autocomplete.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            autocomplete.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            autocomplete.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        ])
    }

    // MARK: - UI-test host

    private let uiTestRecorder = UITestRecorder()
    private var uiTestStateTask: Task<Void, Never>?
    private weak var uiTestStateLabel: UILabel?

    deinit { uiTestStateTask?.cancel() }

    @objc
    private func uiTestPageTapped(_ tap: UITapGestureRecognizer) {
        guard let label = uiTestStateLabel, label.bounds.contains(tap.location(in: label)) else { return }
        view.endEditing(true)
    }

    /// The input over a fixture-backed controller, plus the two elements the UI
    /// tests need beyond the SDK's own views: a JSON state readout (`aia.state`)
    /// and a keyboard-dismiss button (`aia.dismissKeyboard`). `.below` pins the
    /// input under the readout; `.above` pins it to the keyboard's top edge.
    private func installUITestHost(_ config: UITestConfig) {
        let controller = AIAutocompleteController(configuration: config.configuration(recorder: uiTestRecorder))
        let autocomplete = AIAutocompleteView(controller: controller)
        autocomplete.translatesAutoresizingMaskIntoConstraints = false

        let stateLabel = UILabel()
        stateLabel.accessibilityIdentifier = "aia.state"
        stateLabel.font = .systemFont(ofSize: 7)
        stateLabel.textColor = .tertiaryLabel
        stateLabel.numberOfLines = 2
        stateLabel.translatesAutoresizingMaskIntoConstraints = false
        // The readout yields its width to the dismiss button, never the reverse.
        stateLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stateLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let dismiss = UIButton(type: .system, primaryAction: UIAction(title: "Dismiss") { [weak self] _ in
            self?.view.endEditing(true)
        })
        dismiss.accessibilityIdentifier = "aia.dismissKeyboard"
        // A tap on the readout puts the keyboard away the way a tap on the page
        // does in an app that dismisses on background taps: no control, no field.
        // The recognizer sits on the page itself (the label stays a plain,
        // non-interactive static text) and acts only on taps over the readout.
        uiTestStateLabel = stateLabel
        let pageTap = UITapGestureRecognizer(target: self, action: #selector(uiTestPageTapped(_:)))
        pageTap.cancelsTouchesInView = false
        view.addGestureRecognizer(pageTap)
        dismiss.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(stateLabel)
        view.addSubview(dismiss)
        view.addSubview(autocomplete)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            dismiss.topAnchor.constraint(equalTo: safe.topAnchor),
            dismiss.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stateLabel.centerYAnchor.constraint(equalTo: dismiss.centerYAnchor),
            stateLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stateLabel.trailingAnchor.constraint(equalTo: dismiss.leadingAnchor, constant: -8),
            autocomplete.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            autocomplete.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            config.optionsPosition == .above
                ? autocomplete.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12)
                : autocomplete.topAnchor.constraint(equalTo: dismiss.bottomAnchor, constant: 8)
        ])

        uiTestStateTask = Task { [weak self, weak stateLabel] in
            while !Task.isCancelled {
                guard let self, let stateLabel else { return }
                let json = UITestState.json(controller: controller, recorder: self.uiTestRecorder)
                if stateLabel.text != json { stateLabel.text = json }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func showSetupMessage() {
        let label = UILabel()
        label.numberOfLines = 0
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = """
        Set \(Self.apiKeyEnvVar) to run the demo.

        Edit Scheme → Run → Arguments → Environment Variables,
        add \(Self.apiKeyEnvVar) = your API key, then re-run.
        """
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }
}
