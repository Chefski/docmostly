import * as Y from "yjs";
import {
  absolutePositionToRelativePosition,
  relativePositionToAbsolutePosition,
  yDocToProsemirrorJSON
} from "y-prosemirror";
import { base64FromBytes, bytesFromBase64 } from "./base64.js";
import { preserveContent } from "./content-preservation.js";
import { updateFragment } from "./fragment-update.js";
import { ElementMappings, nodeFromNativeJSON, unsupportedContent } from "./strict-mapping.js";

const fragmentName = "default";

globalThis.docmostlyCRDT = {
  createDocument(seed) {
    return new DocmostlyCRDTDocument(seed);
  }
};

class DocmostlyCRDTDocument {
  constructor(seed) {
    this.title = seed.title;
    this.localOrigin = {};
    this.remoteOrigin = {};
    this.localUpdates = [];
    this.snapshots = [];
    this.ydoc = new Y.Doc();
    this.fragment = this.ydoc.getXmlFragment(fragmentName);
    this.elementMappings = new ElementMappings(this.ydoc);
    this.selectionMapping = null;
    this.didChange = false;
    this.ydoc.on("update", (update, origin) => {
      this.selectionMapping = null;
      this.didChange = true;
      if (origin === this.localOrigin) {
        this.localUpdates.push(base64FromBytes(update));
      }
    });
  }

  encodeStateVector() {
    return base64FromBytes(Y.encodeStateVector(this.ydoc));
  }

  encodeStateAsUpdate(stateVector) {
    return base64FromBytes(Y.encodeStateAsUpdate(this.ydoc, bytesFromBase64(stateVector)));
  }

  validateUpdate(update) {
    const validationDocument = new Y.Doc();
    try {
      Y.applyUpdate(validationDocument, bytesFromBase64(update));
      return true;
    } finally {
      validationDocument.destroy();
    }
  }

  applyRemoteUpdate(update) {
    this.didChange = false;
    Y.applyUpdate(this.ydoc, bytesFromBase64(update), this.remoteOrigin);
    this.snapshots.push({
      ...this.currentSnapshot(),
      ...(!this.didChange && { changesDocument: false })
    });
  }

  currentSnapshot() {
    const document = yDocToProsemirrorJSON(this.ydoc, fragmentName);
    const unsupported = unsupportedContent(document);
    return {
      title: null,
      document,
      updatedAt: null,
      ...(unsupported.length > 0 && { unsupportedContent: unsupported })
    };
  }

  integrateLocalChange(change) {
    this.applyDocument(change.after.title, change.after.document, this.localOrigin, change.edit);
  }

  flushPendingLocalChanges(title, document) {
    this.applyDocument(title, document, this.localOrigin);
    return {
      title: this.title,
      updatedAt: null
    };
  }

  resolveRemoteCursor(cursor) {
    const mappingState = this.mappingState();
    const anchor = absoluteTextPosition(
      this.ydoc,
      this.fragment,
      cursor.cursor?.anchor,
      mappingState
    );
    const head = absoluteTextPosition(
      this.ydoc,
      this.fragment,
      cursor.cursor?.head,
      mappingState
    );
    if (!anchor || !head) return null;

    return {
      id: cursor.id,
      name: cursor.name,
      colorName: cursor.colorName,
      anchor,
      head
    };
  }

  encodeLocalAwarenessCursor(selection) {
    const mappingState = this.mappingState();
    const anchorPosition = absolutePositionFromTextPosition(selection.anchor, mappingState.textBlocks);
    const headPosition = absolutePositionFromTextPosition(selection.head, mappingState.textBlocks);
    if (anchorPosition === null || headPosition === null) return null;

    return {
      anchor: absolutePositionToRelativePosition(anchorPosition, this.fragment, mappingState.mapping),
      head: absolutePositionToRelativePosition(headPosition, this.fragment, mappingState.mapping)
    };
  }

  encodeInlineCommentSelection(selection) {
    const cursor = this.encodeLocalAwarenessCursor(selection);
    if (!cursor?.anchor || !cursor?.head) return null;

    return {
      anchor: selectionPositionFromRelativePosition(cursor.anchor),
      head: selectionPositionFromRelativePosition(cursor.head)
    };
  }

  drainLocalUpdates() {
    const updates = this.localUpdates;
    this.localUpdates = [];
    return updates;
  }

  drainDocumentSnapshots() {
    const snapshots = this.snapshots;
    this.snapshots = [];
    return snapshots;
  }

  applyDocument(title, document, origin, edit) {
    this.title = title;
    // updateYFragment changes the mapping it is given, so this one is never shared.
    const mappingState = this.elementMappings.mappingFor(this.fragment);
    const nextDoc = nodeFromNativeJSON(normalizedDocument(document));
    preserveContent(mappingState.doc, nextDoc, edit);
    updateFragment(this.ydoc, this.fragment, nextDoc, mappingState, { origin, caret: edit?.caret });
  }

  /** Read-only mapping for encoding and resolving selections, reused until the document changes. */
  mappingState() {
    if (!this.selectionMapping) {
      const mappingState = this.elementMappings.mappingFor(this.fragment);
      this.selectionMapping = { ...mappingState, textBlocks: textBlocks(mappingState.doc) };
    }
    return this.selectionMapping;
  }
}

function normalizedDocument(document) {
  if (!document || typeof document !== "object") {
    return { type: "doc", content: [{ type: "paragraph" }] };
  }
  if (document.type === "doc") {
    return document;
  }
  return { ...document, type: "doc" };
}

function textBlocks(inDocument) {
  const blocks = [];
  inDocument.descendants((node, position) => {
    if (isNativeTextBlock(node)) {
      blocks.push({
        start: position + 1,
        end: position + 1 + node.textContent.length
      });
      return false;
    }
    return true;
  });
  return blocks;
}

function isNativeTextBlock(node) {
  return node.type.name === "paragraph" ||
    node.type.name === "heading" ||
    node.type.name === "codeBlock";
}

function absolutePositionFromTextPosition(position, blocks) {
  if (!position) return null;
  const block = blocks[position.blockIndex];
  if (!block) return null;
  const offset = Math.max(0, Math.min(position.characterOffset, block.end - block.start));
  return block.start + offset;
}

function absoluteTextPosition(ydoc, fragment, relativePosition, mappingState) {
  if (!relativePosition) return null;
  const position = relativePositionToAbsolutePosition(
    ydoc,
    fragment,
    relativePosition,
    mappingState.mapping
  );
  if (position === null) return null;

  for (let index = 0; index < mappingState.textBlocks.length; index += 1) {
    const block = mappingState.textBlocks[index];
    if (position >= block.start && position <= block.end) {
      return {
        blockIndex: index,
        characterOffset: position - block.start
      };
    }
  }

  return null;
}

function selectionPositionFromRelativePosition(position) {
  return {
    type: requiredYID(position.type),
    tname: position.tname ?? fragmentName,
    item: optionalYID(position.item),
    assoc: position.assoc ?? 0
  };
}

function requiredYID(value) {
  const id = optionalYID(value);
  if (id) return id;
  return { client: 0, clock: 0 };
}

function optionalYID(value) {
  if (!value || typeof value.client !== "number" || typeof value.clock !== "number") {
    return null;
  }
  return {
    client: value.client,
    clock: value.clock
  };
}
