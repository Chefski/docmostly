import assert from "node:assert/strict";
import * as Y from "yjs";
import { base64FromBytes, bytesFromBase64 } from "../src/base64.js";
import "../src/docmostly-crdt-runtime.js";

export const fragmentName = "default";

export function element(name, attributes = {}, children = []) {
  const result = new Y.XmlElement(name);
  for (const [key, value] of Object.entries(attributes)) result.setAttribute(key, value);
  if (children.length > 0) result.insert(0, children);
  return result;
}

export function text(delta) {
  const result = new Y.XmlText();
  result.applyDelta(delta);
  return result;
}

export function paragraph(id, value) {
  return element("paragraph", { id, indent: 0 }, [text([{ insert: value }])]);
}

export function paragraphJSON(id, value) {
  return { type: "paragraph", attrs: { id, indent: 0 }, content: [{ type: "text", text: value }] };
}

export function paragraphs(...entries) {
  return { type: "doc", content: entries.map(([id, value]) => paragraphJSON(id, value)) };
}

export function caret(blockIndex, characterOffset) {
  const position = { blockIndex, characterOffset };
  return { anchor: position, head: position };
}

export function opened(nodes) {
  const server = new Y.Doc();
  server.getXmlFragment(fragmentName).insert(0, nodes);
  const document = globalThis.docmostlyCRDT.createDocument({ title: "P", document: {} });
  document.applyRemoteUpdate(base64FromBytes(Y.encodeStateAsUpdate(server)));
  document.drainDocumentSnapshots();
  return { document, server };
}

export function updateFrom(server, change) {
  const before = Y.encodeStateVector(server);
  server.transact(() => change(server.getXmlFragment(fragmentName)));
  return base64FromBytes(Y.encodeStateAsUpdate(server, before));
}

/** `details` is what the native editor knows about the edit besides its result. */
export function edit(document, next, details) {
  document.integrateLocalChange({ after: { title: "P", document: next }, ...(details && { edit: details }) });
}

export function replaceText(document, id, value) {
  const next = nativeProjection(document);
  next.content.find((node) => node.attrs?.id === id).content = [{ type: "text", text: value }];
  edit(document, next);
}

/** What the native editor sends back for an untouched page: everything it does not model is gone. */
export function nativeProjection(document) {
  const project = (node) => {
    const result = { ...node, attrs: { ...node.attrs } };
    if (["bulletList", "table", "tableRow", "tableCell", "mention"].includes(node.type)) {
      delete result.attrs.futureAttribute;
    }
    if (node.marks) {
      result.marks = node.marks
        .filter((mark) => mark.type !== "link" || !mark.attrs.href.startsWith("tel:"))
        .map((mark) => mark.type === "link" ? { type: "link", attrs: { href: mark.attrs.href } } : mark);
    }
    if (node.content) {
      result.content = node.content.map(project).reduce((merged, child) => {
        const previous = merged.at(-1);
        if (child.type === "text" && previous?.type === "text" &&
          JSON.stringify(previous.marks ?? []) === JSON.stringify(child.marks ?? [])) {
          previous.text += child.text;
        } else {
          merged.push(child);
        }
        return merged;
      }, []);
    }
    return result;
  };
  const { document: current } = document.currentSnapshot();
  return { type: "doc", content: structuredClone(current.content).map(project) };
}

/** The document holds `expected`, and so does the server once it has the document's updates. */
export function assertSynchronized(document, server, expected) {
  assertSameContent(document.currentSnapshot().document.content, expected);
  for (const update of document.drainLocalUpdates()) Y.applyUpdate(server, bytesFromBase64(update));
  const reopened = globalThis.docmostlyCRDT.createDocument({ title: "P", document: {} });
  reopened.applyRemoteUpdate(base64FromBytes(Y.encodeStateAsUpdate(server)));
  assertSameContent(reopened.currentSnapshot().document.content, expected);
  assert.equal(
    base64FromBytes(Y.encodeStateVector(server)),
    document.encodeStateVector()
  );
}

export function assertSameContent(actual, expected) {
  const normalized = (nodes) => JSON.parse(JSON.stringify(nodes, (key, value) =>
    key === "attrs" && Object.keys(value).length === 0 ? undefined :
      key === "marks" && value.length === 0 ? undefined : value));
  assert.deepEqual(normalized(actual), normalized(expected));
}

/** A page the server has with exactly this content. */
export function openedFromJSON(document) {
  const build = (node) => element(node.type, node.attrs, inlineRuns(node.content ?? []));
  const inlineRuns = (nodes) => nodes.reduce((result, node) => {
    if (node.type !== "text") return [...result, build(node)];
    const run = {
      insert: node.text,
      attributes: Object.fromEntries((node.marks ?? []).map((mark) => [mark.type, mark.attrs ?? {}]))
    };
    const last = result.at(-1);
    if (last instanceof Y.XmlText) {
      last.runs.push(run);
      last.applyDelta([{ retain: last.runs.slice(0, -1).reduce((length, other) => length + other.insert.length, 0) }, run]);
    } else {
      const created = new Y.XmlText();
      created.runs = [run];
      created.applyDelta([run]);
      result.push(created);
    }
    return result;
  }, []);
  return opened(document.content.map(build));
}
