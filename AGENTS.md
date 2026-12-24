# Docmostly

Native Docmost client for iOS/iPadOS 26+ with a separate macOS 26+ target, using Swift 6.2+. Share API, model, persistence, and collaboration logic where appropriate; keep each platform’s UI native. Support workspace, space, nested-page, search, comments, attachments, and collaboration workflows.

## Constraints

- Preserve user data, privacy, and compatibility. Prefer correctness and reliability when trading off performance.
- Do not introduce third-party frameworks without asking, unless already explicitly authorized.
- Avoid UIKit unless requested. Use AppKit only for native capabilities SwiftUI cannot cover cleanly. Design iPad layouts, Mac windows, sidebars, menus, and keyboard interactions for their platforms.
- Use Swift concurrency and `@Observable` for new shared state; preserve legacy architecture when replacing it would expand scope.
- Support accessibility and localization; follow the existing string-catalog workflow.
- Never commit secrets.

## Verification and completion

- Do not run Apple builds or tests (including Swift package tests), Xcode snippets, simulator launches or boots, or preview renders unless the user explicitly requests them. Tool availability and a general request to verify do not grant that authorization.
- Run scoped SwiftLint and structural/documentation checks when applicable. Fix introduced failures; report which runtime checks remain unverified.
- Complete the requested behavior and permitted verification without pausing for routine implementation decisions. Preserve unrelated edits and remain on the current branch unless explicitly told otherwise.

## Task-specific references

- For a relevant Swift, SwiftUI, CloudKit, or string-catalog convention, read the matching section of `docs/agents/swift-conventions.md`; do not load the entire reference for unrelated edits.
- Use available Xcode read-only diagnostics or API documentation when needed. Build, snippet, and preview tools obey the explicit verification boundary above.
