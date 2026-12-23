import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import * as Y from "yjs";
import { base64FromBytes, bytesFromBase64 } from "../src/base64.js";
import "../src/docmostly-crdt-runtime.js";

const fragmentName = "default";

test("update bytes for already supported documents are unchanged", () => {
  const recorded = JSON.parse(
    readFileSync(new URL("./fixtures/supported-update-bytes.json", import.meta.url), "utf8")
  );
  for (const { name, steps, finalState } of recorded.cases) {
    const document = globalThis.docmostlyCRDT.createDocument({ title: "P", document: {} });
    document.ydoc.clientID = 4242;
    steps.forEach((step, index) => {
      edit(document, step.document);
      assert.deepEqual(document.drainLocalUpdates(), step.updates, `${name}, step ${index}`);
    });
    assert.equal(document.encodeStateAsUpdate("AA=="), finalState, name);
  }
});

test("a base block survives opening, moving the caret and editing elsewhere", () => {
  const { document, server } = opened([
    element("base", { pageId: "base-1", pendingKey: "k" }),
    paragraph("edited", "Hello")
  ]);
  const base = document.fragment.get(0);

  document.encodeLocalAwarenessCursor(caret(0, 2));
  assert.deepEqual(document.drainLocalUpdates(), []);
  replaceText(document, "edited", "Hello!");

  assert.equal(document.fragment.get(0), base);
  assertSynchronized(document, server, [
    { type: "base", attrs: { pageId: "base-1", pendingKey: "k" } },
    paragraphJSON("edited", "Hello!")
  ]);
});

for (const [name, content] of [
  ["node", () => element("futureBlock", { level: 3 }, [paragraph("inner", "Kept")])],
  ["nested node", () => element("callout", { type: "info" }, [element("futureBlock")])],
  ["inline node", () => element("paragraph", { id: "x" }, [text([{ insert: "a" }]), element("futureBlock")])],
  ["mark", () => element("paragraph", { id: "x" }, [text([{ insert: "a", attributes: { futureMark: { x: 1 } } }])])]
]) {
  test(`an unknown ${name} makes every mapping operation throw and changes nothing`, () => {
    const { document, server } = opened([content(), paragraph("edited", "Hello")]);
    const unknownName = name === "mark" ? "futureMark" : "futureBlock";
    const stateBefore = document.encodeStateAsUpdate("AA==");
    const cursor = { id: "u", name: "U", colorName: "c", cursor: { anchor: null, head: null } };
    const isTypedError = (error) =>
      error.name === "DocmostlyUnsupportedContentError" && error.unsupportedContent.includes(unknownName);

    const snapshot = document.currentSnapshot();
    assert.deepEqual(snapshot.unsupportedContent, [unknownName]);
    assert.throws(() => document.encodeLocalAwarenessCursor(caret(0, 0)), isTypedError);
    assert.throws(() => document.encodeInlineCommentSelection(caret(0, 0)), isTypedError);
    assert.throws(() => document.resolveRemoteCursor(cursor), isTypedError);
    assert.throws(() => edit(document, paragraphs(["edited", "Changed"])), isTypedError);
    assert.throws(() => document.flushPendingLocalChanges("P", paragraphs(["edited", "Changed"])), isTypedError);

    assert.deepEqual(document.drainLocalUpdates(), []);
    assert.equal(document.encodeStateAsUpdate("AA=="), stateBefore);
    assert.deepEqual(document.currentSnapshot(), snapshot);
    assertSynchronized(document, server, snapshot.document.content);
  });
}

test("a page is editable again once the unknown content is gone", () => {
  const { document, server } = opened([element("futureBlock"), paragraph("edited", "Hello")]);
  const update = updateFrom(server, (fragment) => fragment.delete(0, 1));

  document.applyRemoteUpdate(update);

  assert.equal("unsupportedContent" in document.drainDocumentSnapshots()[0], false);
  replaceText(document, "edited", "Hello!");
  assertSynchronized(document, server, [paragraphJSON("edited", "Hello!")]);
});

test("a local document with an unknown node is refused without touching the shared one", () => {
  const { document } = opened([paragraph("edited", "Hello")]);
  const stateBefore = document.encodeStateAsUpdate("AA==");

  assert.throws(
    () => edit(document, { type: "doc", content: [{ type: "futureBlock" }] }),
    { name: "DocmostlyUnsupportedContentError" }
  );
  assert.equal(document.encodeStateAsUpdate("AA=="), stateBefore);
});

test("known content that breaks a content rule is kept", () => {
  const { document, server } = opened([
    element("bulletList", {}, [element("listItem", {}, [element("heading", { id: "h", level: 2, indent: 0 }, [text([{ insert: "x" }])])])]),
    element("table"),
    element("blockquote"),
    paragraph("edited", "Hello")
  ]);
  const before = document.currentSnapshot().document.content;

  document.encodeLocalAwarenessCursor(caret(0, 0));
  replaceText(document, "edited", "Hello!");

  assertSynchronized(document, server, [...before.slice(0, 3), paragraphJSON("edited", "Hello!")]);
});

test("attributes the native editor drops survive an edit elsewhere", () => {
  const { document, server } = opened([
    element("paragraph", { id: "a", indent: 0, futureAttribute: "kept" }, [
      text([
        { insert: "web", attributes: { link: { href: "https://a.b", target: "_blank", rel: "nofollow", internal: false } } },
        { insert: " call ", attributes: {} },
        { insert: "me", attributes: { link: { href: "tel:123", target: null } } }
      ]),
      element("mention", { id: "m", label: "L", futureAttribute: 1 })
    ]),
    element("bulletList", { futureAttribute: true }, [element("listItem", {}, [paragraph("li", "Item")])]),
    element("table", {}, [element("tableRow", { futureAttribute: 2 }, [
      element("tableCell", { colspan: 1, rowspan: 1, backgroundColor: "#fff", futureAttribute: [1] }, [paragraph("cell", "Cell")])
    ])]),
    paragraph("edited", "Hello")
  ]);
  const before = document.currentSnapshot().document.content;
  const itemsBefore = document.fragment.toArray().slice(0, 3);
  const stateVector = document.encodeStateVector();

  const next = nativeProjection(document);
  next.content[3].content[0].text = "Hello!";
  edit(document, next);

  assert.deepEqual(document.fragment.toArray().slice(0, 3), itemsBefore);
  assertSynchronized(document, server, [...before.slice(0, 3), paragraphJSON("edited", "Hello!")]);
  // One inserted character is the whole update: nothing else was rewritten.
  const { structs, ds } = Y.decodeUpdate(bytesFromBase64(document.encodeStateAsUpdate(stateVector)));
  assert.equal(structs.reduce((length, struct) => length + struct.length, 0), 1);
  assert.equal(ds.clients.size, 0);
});

test("dropped attributes survive an edit in the same container or paragraph", () => {
  const { document, server } = opened([
    element("table", { futureAttribute: 0 }, [
      element("tableRow", { futureAttribute: 1 }, [element("tableCell", { colspan: 1, rowspan: 1, futureAttribute: "x" }, [paragraph("c1", "One")])]),
      element("tableRow", {}, [element("tableCell", { colspan: 1, rowspan: 1 }, [paragraph("c2", "Two")])])
    ]),
    element("paragraph", { id: "p", indent: 0 }, [text([
      { insert: "call " },
      { insert: "me", attributes: { link: { href: "tel:1", target: null } } },
      { insert: " or " },
      { insert: "visit", attributes: { link: { href: "https://a.b", target: "_blank" } } }
    ])])
  ]);
  const expected = structuredClone(document.currentSnapshot().document.content);

  const next = nativeProjection(document);
  next.content[0].content[1].content[0].content[0].content[0].text = "Two!";
  next.content[0].content.splice(1, 0, { type: "tableRow", content: [{ type: "tableCell", attrs: { colspan: 1, rowspan: 1 }, content: [paragraphJSON("new", "New")] }] });
  next.content[1].content[0].text = "Please call me or ";
  edit(document, next);

  expected[0].content[1].content[0].content[0].content[0].text = "Two!";
  expected[0].content.splice(1, 0, { type: "tableRow", content: [{ type: "tableCell", attrs: { colspan: 1, rowspan: 1 }, content: [paragraphJSON("new", "New")] }] });
  expected[1].content[0].text = "Please call ";
  assertSynchronized(document, server, expected);
});

test("links keep their attributes when their paragraph is split or changes type", () => {
  const link = { href: "https://a.b", target: "_blank", rel: "nofollow" };
  const { document, server } = opened([
    element("paragraph", { id: "p", indent: 0 }, [text([{ insert: "see " }, { insert: "docs", attributes: { link } }])])
  ]);
  const nativeLink = [{ type: "link", attrs: { href: link.href } }];

  edit(document, { type: "doc", content: [
    paragraphJSON("p", "see "),
    { type: "heading", attrs: { id: "q", level: 2 }, content: [{ type: "text", text: "docs", marks: nativeLink }] }
  ] });

  assertSynchronized(document, server, [
    paragraphJSON("p", "see "),
    { type: "heading", attrs: { id: "q", level: 2, indent: 0 }, content: [{ type: "text", text: "docs", marks: [{ type: "link", attrs: link }] }] }
  ]);
});

test("removing or replacing a link is still an edit", () => {
  const { document, server } = opened([
    element("paragraph", { id: "p", indent: 0 }, [text([
      { insert: "one", attributes: { link: { href: "https://one.test", target: "_blank", internal: true } } },
      { insert: "two", attributes: { link: { href: "https://two.test", target: "_blank" } } }
    ])])
  ]);

  edit(document, { type: "doc", content: [{ type: "paragraph", attrs: { id: "p" }, content: [
    { type: "text", text: "one" },
    { type: "text", text: "two", marks: [{ type: "link", attrs: { href: "https://new.test" } }] }
  ] }] });

  assertSynchronized(document, server, [{ type: "paragraph", attrs: { id: "p", indent: 0 }, content: [
    { type: "text", text: "one" },
    { type: "text", text: "two", marks: [{ type: "link", attrs: { href: "https://new.test", target: null } }] }
  ] }]);
});

test("an internal link created natively is written as one", () => {
  const { document, server } = opened([paragraph("p", "docs")]);
  const marks = [{ type: "link", attrs: { href: "/p/docs", internal: true } }];

  edit(document, { type: "doc", content: [{ type: "paragraph", attrs: { id: "p" }, content: [{ type: "text", text: "docs", marks }] }] });

  assertSynchronized(document, server, [{ type: "paragraph", attrs: { id: "p", indent: 0 }, content: [
    { type: "text", text: "docs", marks: [{ type: "link", attrs: { href: "/p/docs", internal: true, target: null } }] }
  ] }]);
});

test("an edit that makes the owner of an unknown attribute ambiguous is refused", () => {
  const list = (name, futureAttribute) =>
    element("bulletList", futureAttribute ? { futureAttribute } : {}, [element("listItem", {}, [paragraph(name, name)])]);
  const { document } = opened([list("a", "x"), list("b", "y"), list("c")]);
  const stateBefore = document.encodeStateAsUpdate("AA==");

  const item = (name) => ({ type: "listItem", content: [paragraphJSON(name, `${name}!`)] });
  const next = { type: "doc", content: [
    { type: "bulletList", content: [item("a"), item("b")] },
    { type: "bulletList", content: [item("c")] }
  ] };

  assert.throws(() => edit(document, next), (error) =>
    error.name === "DocmostlyUnsupportedContentError" && error.unsupportedContent[0] === "bulletList.futureAttribute");
  assert.equal(document.encodeStateAsUpdate("AA=="), stateBefore);
});

test("overlapping comments all survive an edit in their paragraph", () => {
  const comment = (commentId) => ({ commentId, resolved: false });
  const { document, server } = opened([
    element("paragraph", { id: "p", indent: 0 }, [text([
      { insert: "both", attributes: { "comment--AAAAAAAA": comment("1"), "comment--BBBBBBBB": comment("2") } },
      { insert: " end" }
    ])])
  ]);
  const next = nativeProjection(document);
  next.content[0].content[1].text = " end!";

  edit(document, next);

  assertSynchronized(document, server, next.content);
  assert.deepEqual(
    document.currentSnapshot().document.content[0].content[0].marks.map((mark) => mark.attrs.commentId).sort(),
    ["1", "2"]
  );
});

test("text two people typed into one empty paragraph is merged only by an edit that is sent", () => {
  const { document, server } = opened([element("paragraph", { id: "p", indent: 0 })]);
  const theirs = updateFrom(server, (fragment) => fragment.get(0).insert(0, [text([{ insert: "theirs" }])]));
  replaceText(document, "p", "mine");
  document.applyRemoteUpdate(theirs);
  const stateBefore = document.encodeStateAsUpdate("AA==");

  document.encodeLocalAwarenessCursor(caret(0, 1));
  assert.equal(document.encodeStateAsUpdate("AA=="), stateBefore);

  const merged = document.currentSnapshot().document.content[0].content.map((node) => node.text).join("");
  replaceText(document, "p", `${merged}!`);
  assertSynchronized(document, server, [paragraphJSON("p", `${merged}!`)]);
});

test("a remote update that brings nothing new says so", () => {
  const { document, server } = opened([paragraph("p", "Hello")]);
  const change = updateFrom(server, (fragment) => fragment.delete(0, 1));

  document.applyRemoteUpdate(change);
  assert.equal("changesDocument" in document.drainDocumentSnapshots()[0], false);
  document.applyRemoteUpdate(change);
  assert.equal(document.drainDocumentSnapshots()[0].changesDocument, false);
});

test("a cached selection mapping is dropped when the document changes", () => {
  const { document, server } = opened([paragraph("p", "Hello")]);
  document.encodeLocalAwarenessCursor(caret(0, 3));
  assert.equal(document.mappingState(), document.mappingState());

  document.applyRemoteUpdate(updateFrom(server, (fragment) => fragment.insert(0, [paragraph("new", "Hi")])));
  const cursor = document.encodeLocalAwarenessCursor(caret(1, 3));

  assert.deepEqual(
    document.resolveRemoteCursor({ id: "u", name: "U", colorName: "c", cursor }).head,
    { blockIndex: 1, characterOffset: 3 }
  );
});

test("base64 helpers match Node's for every remainder and ignore stray characters", () => {
  for (let length = 0; length < 260; length += 1) {
    const bytes = Uint8Array.from({ length }, (_, index) => (index * 37 + length) & 255);
    const encoded = Buffer.from(bytes).toString("base64");
    assert.equal(base64FromBytes(bytes), encoded);
    assert.deepEqual(bytesFromBase64(encoded), bytes);
  }
  assert.deepEqual(bytesFromBase64("AQ ID\n€"), Uint8Array.of(1, 2, 3));
});

function element(name, attributes = {}, children = []) {
  const result = new Y.XmlElement(name);
  for (const [key, value] of Object.entries(attributes)) result.setAttribute(key, value);
  if (children.length > 0) result.insert(0, children);
  return result;
}

function text(delta) {
  const result = new Y.XmlText();
  result.applyDelta(delta);
  return result;
}

function paragraph(id, value) {
  return element("paragraph", { id, indent: 0 }, [text([{ insert: value }])]);
}

function paragraphJSON(id, value) {
  return { type: "paragraph", attrs: { id, indent: 0 }, content: [{ type: "text", text: value }] };
}

function paragraphs(...entries) {
  return { type: "doc", content: entries.map(([id, value]) => paragraphJSON(id, value)) };
}

function caret(blockIndex, characterOffset) {
  const position = { blockIndex, characterOffset };
  return { anchor: position, head: position };
}

function opened(nodes) {
  const server = new Y.Doc();
  server.getXmlFragment(fragmentName).insert(0, nodes);
  const document = globalThis.docmostlyCRDT.createDocument({ title: "P", document: {} });
  document.applyRemoteUpdate(base64FromBytes(Y.encodeStateAsUpdate(server)));
  document.drainDocumentSnapshots();
  return { document, server };
}

function updateFrom(server, change) {
  const before = Y.encodeStateVector(server);
  server.transact(() => change(server.getXmlFragment(fragmentName)));
  return base64FromBytes(Y.encodeStateAsUpdate(server, before));
}

function edit(document, next) {
  document.integrateLocalChange({ after: { title: "P", document: next } });
}

function replaceText(document, id, value) {
  const next = nativeProjection(document);
  next.content.find((node) => node.attrs?.id === id).content = [{ type: "text", text: value }];
  edit(document, next);
}

/** What the native editor sends back for an untouched page: everything it does not model is gone. */
function nativeProjection(document) {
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
function assertSynchronized(document, server, expected) {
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

function assertSameContent(actual, expected) {
  const normalized = (nodes) => JSON.parse(JSON.stringify(nodes, (key, value) =>
    key === "attrs" && Object.keys(value).length === 0 ? undefined :
      key === "marks" && value.length === 0 ? undefined : value));
  assert.deepEqual(normalized(actual), normalized(expected));
}
