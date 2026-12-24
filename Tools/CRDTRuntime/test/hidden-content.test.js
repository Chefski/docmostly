import assert from "node:assert/strict";
import test from "node:test";
import { preserveContent } from "../src/content-preservation.js";
import { nodeFromNativeJSON, strictMappingFor } from "../src/strict-mapping.js";
import {
  assertSynchronized,
  edit,
  element,
  nativeProjection,
  opened,
  paragraphJSON,
  text
} from "../test-support/page.js";

const phone = (number) => ({ link: { href: `tel:${number}`, target: null } });
const web = (attributes = {}) => ({ link: { href: "https://a.b", target: null, ...attributes } });

test("reordered list items keep their own hidden links", () => {
  const item = (id, number) => element("listItem", {}, [linked(id, [{ insert: "Call", attributes: phone(number) }])]);
  const { document, server } = opened([element("bulletList", {}, [item("a", 123), item("b", 456)])]);
  const expected = contentOf(document);
  expected[0].content.reverse();
  const next = nativeProjection(document);
  next.content[0].content.reverse();

  edit(document, next);

  assertSynchronized(document, server, expected);
});

test("table rows without IDs keep their own hidden links when one is inserted above them", () => {
  const row = (number) => element("tableRow", {}, [element("tableCell", { colspan: 1, rowspan: 1 }, [
    element("paragraph", { indent: 0 }, [text([{ insert: "Call", attributes: phone(number) }])])
  ])]);
  const { document, server } = opened([element("table", {}, [row(123), row(456)])]);
  // The native editor derives an ID from the position of a paragraph that has none, so the new
  // first row takes over the ID that the old first row was given by the previous edit.
  const cell = (id, value) => ({
    type: "tableRow",
    content: [{ type: "tableCell", attrs: { colspan: 1, rowspan: 1 }, content: [
      { type: "paragraph", attrs: { id, indent: 0 }, ...(value && { content: [{ type: "text", text: value }] }) }
    ] }]
  });
  edit(document, page({ type: "table", content: [cell("row0", "Call"), cell("row1", "Call")] }));
  const before = contentOf(document);

  edit(
    document,
    page({ type: "table", content: [cell("row0"), cell("row1", "Call"), cell("row2", "Call")] }),
    { generatedTextBlockIDs: ["row0", "row1", "row2"] }
  );

  const marks = (node) => node.content[0].content[0].content?.[0]?.marks;
  const rows = contentOf(document)[0].content;
  assert.deepEqual(rows.map(marks), [undefined, ...before[0].content.map(marks)]);
  assertSynchronized(document, server, contentOf(document));
});

test("deleting one of two equal words keeps the hidden link with the word it was on", () => {
  const runs = [{ insert: "foo", attributes: phone(123) }, { insert: "foo" }];
  // The caret stands where the text was removed.
  assert.deepEqual(marksAfter(runs, "foo", { caret: 0 }), [["foo", []]]);
  assert.deepEqual(marksAfter(runs, "foo", { caret: 3 }), [["foo", ["tel:123"]]]);
});

test("typing a letter next to an equal one leaves the hidden link where it was", () => {
  const runs = [{ insert: "o", attributes: phone(123) }, { insert: "k" }];
  assert.deepEqual(marksAfter(runs, "ook", { caret: 1 }), [["o", []], ["o", ["tel:123"]], ["k", []]]);
  assert.deepEqual(marksAfter(runs, "ook", { caret: 2 }), [["o", ["tel:123"]], ["ok", []]]);
});

test("without a caret, a word that may never have had the hidden link does not get it", () => {
  const runs = [{ insert: "foo", attributes: phone(123) }, { insert: "foo" }];
  assert.deepEqual(marksAfter(runs, "foo"), [["foo", []]]);
  // Whichever copy is left, it had this link.
  const both = [{ insert: "foofoo", attributes: phone(123) }];
  assert.deepEqual(marksAfter(both, "foo"), [["foo", ["tel:123"]]]);
});

test("a caret that does not fit the change is ignored", () => {
  const behind = [{ insert: "teh " }, { insert: "Call", attributes: phone(1) }, { insert: " b" }];
  assert.deepEqual(marksAfter(behind, "the Call b", { caret: 10 }), [["the ", []], ["Call", ["tel:1"]], [" b", []]]);
  const runs = [{ insert: "a " }, { insert: "Call", attributes: phone(1) }, { insert: " b" }];
  assert.deepEqual(marksAfter(runs, "aa Call b", { caret: 0 }), [["aa ", []], ["Call", ["tel:1"]], [" b", []]]);
  assert.deepEqual(marksAfter(runs, "aa Call b", { caret: 99 }), [["aa ", []], ["Call", ["tel:1"]], [" b", []]]);
});

test("visible formatting tells two equal words apart when there is no caret", () => {
  const { document, server } = opened([linked("p", [
    { insert: "foo", attributes: web({ title: "secret" }) },
    { insert: "foo", attributes: phone(9) }
  ])]);
  const next = nativeProjection(document);
  next.content[0].content.splice(0, 1);

  edit(document, next);

  assertSynchronized(document, server, [
    { type: "paragraph", attrs: { id: "p", indent: 0 }, content: [
      { type: "text", text: "foo", marks: [{ type: "link", attrs: { href: "tel:9", target: null } }] }
    ] }
  ]);
});

test("a link does not take hidden attributes from another link to the same address", () => {
  const { document, server } = opened([
    linked("a", [{ insert: "docs", attributes: web({ title: "secret" }) }]),
    linked("b", [{ insert: "docs", attributes: web() }])
  ]);
  const expected = contentOf(document);
  expected[1].content[0].text = "docs!";
  const next = nativeProjection(document);
  next.content[1].content[0].text = "docs!";

  edit(document, next, { caret: { textBlockID: "b", offset: 5 } });

  assertSynchronized(document, server, expected);
});

test("adjacent links to the same address keep their own hidden attributes", () => {
  const { document, server } = opened([linked("p", [
    { insert: "one", attributes: web({ title: "first" }) },
    { insert: "two", attributes: web({ title: "second" }) },
    { insert: " end" }
  ])]);
  const expected = contentOf(document);
  expected[0].content[2].text = " end!";
  const next = nativeProjection(document);
  assert.deepEqual(next.content[0].content.map((node) => node.text), ["onetwo", " end"]);
  next.content[0].content[1].text = " end!";

  edit(document, next);

  assertSynchronized(document, server, expected);
});

test("text typed at the end of a link continues that link", () => {
  assert.deepEqual(
    attributesAfter([{ insert: "docs", attributes: web({ title: "secret" }) }], [link("docs!")], { caret: 5 }),
    [["docs!", "secret"]]
  );
});

test("replacing every other word keeps a hidden link between them", () => {
  const runs = [{ insert: "foo " }, { insert: "Call", attributes: phone(123) }, { insert: " foo" }];
  const kept = (word) => [[`${word} `, []], ["Call", ["tel:123"]], [` ${word}`, []]];
  assert.deepEqual(marksAfter(runs, "bar Call bar"), kept("bar"));
  assert.deepEqual(marksAfter(runs, "Call Call Call"), kept("Call"));
});

test("pasting over a selection does not hand its hidden link to an equal new word", () => {
  const runs = [{ insert: "a " }, { insert: "Call", attributes: phone(123) }, { insert: " me b" }];
  assert.deepEqual(marksAfter(runs, "a please Call b", { caret: 13 }), [["a please Call b", []]]);
});

test("splitting before, inside or after a hidden link leaves each half its part", () => {
  const runs = [{ insert: "see " }, { insert: "Call", attributes: phone(123) }];
  const hidden = (value) => ({ type: "text", text: value, marks: [{ type: "link", attrs: { href: "tel:123", target: null } }] });
  const plain = (value) => ({ type: "text", text: value });
  for (const [position, first, second] of [
    [4, [plain("see ")], [hidden("Call")]],
    [6, [plain("see "), hidden("Ca")], [hidden("ll")]],
    [8, [plain("see "), hidden("Call")], []]
  ]) {
    const { document, server } = opened([linked("p", runs), linked("after", [{ insert: "Call" }])]);
    const value = "see Call";
    edit(document, page(
      block("p", value.slice(0, position)),
      block("new", value.slice(position)),
      block("after", "Call")
    ));
    assertSynchronized(document, server, [
      withContent("p", first),
      withContent("new", second),
      withContent("after", [plain("Call")])
    ]);
  }
});

test("joining two paragraphs keeps the hidden links of both", () => {
  const { document, server } = opened([
    linked("a", [{ insert: "Call", attributes: phone(1) }]),
    linked("b", [{ insert: "Call", attributes: phone(2) }])
  ]);

  edit(document, page(block("a", "CallCall")), { caret: { textBlockID: "a", offset: 4 } });

  assertSynchronized(document, server, [withContent("a", [
    { type: "text", text: "Call", marks: [{ type: "link", attrs: { href: "tel:1", target: null } }] },
    { type: "text", text: "Call", marks: [{ type: "link", attrs: { href: "tel:2", target: null } }] }
  ])]);
});

test("a new paragraph does not inherit from a deleted one with the same text", () => {
  const { document, server } = opened([
    linked("old", [{ insert: "Call", attributes: phone(1) }]),
    linked("kept", [{ insert: "Kept" }])
  ]);

  edit(document, page(block("new", "Call"), block("kept", "Kept")));

  assertSynchronized(document, server, [paragraphJSON("new", "Call"), paragraphJSON("kept", "Kept")]);
});

test("paragraphs without IDs keep their hidden links when they are first edited by moving one", () => {
  const { document, server } = opened([
    element("paragraph", { indent: 0 }, [text([{ insert: "Call", attributes: phone(1) }])]),
    element("paragraph", { indent: 0 }, [text([{ insert: "Call", attributes: phone(2) }])])
  ]);

  edit(document, page(block("second", "Call"), block("first", "Call")), { previousTextBlockIDs: ["first", "second"] });

  const hidden = (number) => [{ type: "text", text: "Call", marks: [{ type: "link", attrs: { href: `tel:${number}`, target: null } }] }];
  assertSynchronized(document, server, [withContent("second", hidden(2)), withContent("first", hidden(1))]);
});

test("a list keeps its unknown attribute when the paragraph before it becomes an item", () => {
  const { document, server } = opened([
    linked("a", [{ insert: "One" }]),
    element("bulletList", { future: 7 }, [element("listItem", {}, [linked("b", [{ insert: "Two" }])])])
  ]);
  const items = [block("a", "One"), block("b", "Two")].map((node) => ({ type: "listItem", content: [node] }));

  edit(document, page({ type: "bulletList", content: items }));

  assertSynchronized(document, server, [{ type: "bulletList", attrs: { future: 7 }, content: items }]);
});

test("a hidden link moves past bold text that reads the same", () => {
  const { document, server } = opened([
    linked("a", [{ insert: "Call", attributes: phone(1) }]),
    linked("b", [{ insert: "Call", attributes: { bold: {} } }])
  ]);
  const expected = contentOf(document).reverse();
  const next = nativeProjection(document);
  next.content.reverse();

  edit(document, next);

  assertSynchronized(document, server, expected);
});

test("a hidden link never splits a character that needs two code units", () => {
  const runs = [{ insert: "\u{1F600}", attributes: phone(1) }, { insert: "x" }];
  assert.deepEqual(marksAfter(runs, "\u{1F601}x"), [["\u{1F601}x", []]]);
  assert.deepEqual(marksAfter(runs, "\u{1F600}yx", { caret: 3 }), [["\u{1F600}", ["tel:1"]], ["yx", []]]);
});

test("large pages and heavily linked paragraphs are handled in one pass", () => {
  const work = (size) => {
    const runs = Array.from({ length: size }, (_, index) => ({ insert: `w${index} `, attributes: phone(index) }));
    const { document } = opened([
      linked("dense", runs),
      ...Array.from({ length: size }, (_, index) => linked(`b${index}`, [{ insert: `t${index}`, attributes: phone(index) }]))
    ]);
    const next = nativeProjection(document);
    next.content.reverse();
    next.content.at(-1).content[0].text += "!";
    const current = strictMappingFor(document.fragment).doc;
    const edited = nodeFromNativeJSON(next);
    return countCalls(() => preserveContent(current, edited));
  };
  // Eight times the page may cost about eight times the work, not sixty-four.
  assert.ok(work(800) < work(100) * 16);
});

function linked(id, runs) {
  return element("paragraph", { id, indent: 0 }, [text(runs)]);
}

function page(...content) {
  return { type: "doc", content };
}

function block(id, value) {
  return withContent(id, value ? [{ type: "text", text: value }] : []);
}

function withContent(id, content) {
  return { type: "paragraph", attrs: { id, indent: 0 }, ...(content.length > 0 && { content }) };
}

function link(value) {
  return { type: "text", text: value, marks: [{ type: "link", attrs: { href: "https://a.b" } }] };
}

function contentOf(document) {
  return structuredClone(document.currentSnapshot().document.content);
}

/** Edits a one-paragraph page to `value` and returns each run of text with its link addresses. */
function marksAfter(runs, value, { caret } = {}) {
  const { document } = opened([linked("p", runs)]);
  edit(document, page(block("p", value)), caret === undefined ? undefined : { caret: { textBlockID: "p", offset: caret } });
  return contentOf(document)[0].content.map((node) => [node.text, (node.marks ?? []).map((mark) => mark.attrs.href)]);
}

function attributesAfter(runs, content, { caret }) {
  const { document } = opened([linked("p", runs)]);
  edit(document, page(withContent("p", content)), { caret: { textBlockID: "p", offset: caret } });
  return contentOf(document)[0].content.map((node) => [node.text, node.marks?.[0].attrs.title]);
}

/** Array element reads through the methods that the old quadratic paths used. */
function countCalls(action) {
  const originals = {};
  let count = 0;
  for (const name of ["indexOf", "splice", "shift", "filter", "map", "some", "every", "forEach"]) {
    originals[name] = Array.prototype[name];
    Array.prototype[name] = function (...values) {
      count += this.length;
      return originals[name].apply(this, values);
    };
  }
  try {
    action();
  } finally {
    Object.assign(Array.prototype, originals);
  }
  return count;
}
