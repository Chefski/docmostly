import Testing
@testable import docmostly

@MainActor
struct LoginViewModelTests {
    @Test func canSubmitRequiresValidatedWorkspaceEmailAndPassword() {
        let viewModel = LoginViewModel()

        #expect(viewModel.canSubmit == false)
        #expect(viewModel.workspaceSubmitHint == "Enter your workspace URL.")

        viewModel.workspaceURL = "https://docs.example.com"
        viewModel.validatedWorkspaceURLString = "https://docs.example.com"
        #expect(viewModel.submitHint == "Enter your email address.")

        viewModel.email = " chef@example.com "
        #expect(viewModel.canSubmit == false)
        #expect(viewModel.submitHint == "Enter your password.")

        viewModel.password = "secret"
        #expect(viewModel.canSubmit)
        #expect(viewModel.trimmedEmail == "chef@example.com")
        #expect(viewModel.submitHint == nil)
    }

    @Test func editingWorkspaceHidesAccountUntilValidationSucceedsAgain() {
        let viewModel = LoginViewModel()
        viewModel.workspaceURL = "https://docs.example.com"
        viewModel.validatedWorkspaceURLString = "https://docs.example.com"
        viewModel.password = "secret"

        viewModel.workspaceURL = "https://notes.example.com"
        viewModel.clearWorkspaceErrorAndInvalidateAccountIfNeeded()

        #expect(viewModel.canShowAccount == false)
        #expect(viewModel.password.isEmpty)
    }

    /// Every Mac window has a login screen of its own, but they share the chosen server.
    @Test func thePasswordIsNotSentToAServerChosenInAnotherWindow() async {
        let harness = SessionTestHarness { _ in .empty }
        harness.appState.apiClient = harness.appState.makeAPIClient(baseURL: SessionTestHarness.baseURL)
        harness.appState.serverURLString = "https://other.example.com"
        let viewModel = LoginViewModel()
        viewModel.validatedWorkspaceURLString = "https://docs.example.com"
        viewModel.email = "chef@example.com"
        viewModel.password = "secret"

        await viewModel.login(appState: harness.appState)

        #expect(await harness.loader.requestedPaths.isEmpty)
        #expect(viewModel.password.isEmpty)
        #expect(viewModel.canShowAccount == false)
        #expect(viewModel.workspaceErrorMessage != nil)
    }

    @Test func serverDisplayPrefersHostWithFullURLSubtitle() {
        #expect(LoginServerDisplay.title(for: "https://docs.example.com") == "docs.example.com")
        #expect(LoginServerDisplay.subtitle(for: "https://docs.example.com") == "https://docs.example.com")
    }
}
