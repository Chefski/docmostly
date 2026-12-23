# Docmostly CRDT Runtime

This package builds `docmostly/DocmostlyCRDTRuntime.js`, the JavaScriptCore runtime used by the native editor to speak Docmost's existing Yjs/Hocuspocus document protocol.

Dependency rationale:

- `yjs` `13.6.31`, MIT: provides the CRDT document, state vectors, update encoding, update application, and relative positions used by Docmost `/collab`.
- `y-prosemirror` `1.3.7`, MIT: converts between ProseMirror JSON and Yjs XML fragments and performs ProseMirror-aware Yjs fragment updates. This avoids inventing a merge layer.
- `@tiptap/pm` `3.27.1`, MIT: provides the ProseMirror schema/model primitives needed by `y-prosemirror`; version aligned with Docmost web's Tiptap stack.
- `esbuild` `0.28.1`, MIT: build-time bundler only. It creates the single JavaScript file that iOS loads through JavaScriptCore.

Content safety:

Edits made here reach other people's documents, so the runtime never removes something because it does not understand it.

- `src/schema.js` lists the nodes, marks and attributes the native editor or its fixtures show. Do not add names that neither shows.
- `src/strict-mapping.js` replaces y-prosemirror's mapping builder, which deletes what a schema cannot build. Unknown nodes and marks throw `DocmostlyUnsupportedContentError`, and snapshots list them in `unsupportedContent`, which makes the page read-only.
- `src/content-preservation.js` keeps attributes and marks the native editor drops from the pages it sends back.
- `test/fixtures/supported-update-bytes.json` records the update bytes of the runtime shipped before these rules. Those bytes must not change.

See `../../THIRD_PARTY_NOTICES.md` for bundled dependency notices.

Build:

```sh
npm ci
npm test
npm run build
```

The generated runtime is committed as an app resource so the iOS target does not need Node.js at build or runtime.
