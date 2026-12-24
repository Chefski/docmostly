import assert from "node:assert/strict";
import test from "node:test";
import * as Y from "yjs";
import { bytesFromBase64 } from "../src/base64.js";
import { edit, element, nativeProjection, opened, text, updateFrom } from "../test-support/page.js";

const phone = { link: { href: "tel:123", target: null } };

/** Replaces a range as the editor does while `other` changes the same text elsewhere. Returns the merged runs. */
function merged(runs, { start, end, value = "" }, other, blocksAround = 0) {
  const block = (id, delta) => element("paragraph", { id, indent: 0 }, [text(delta)]);
  const around = Array.from({ length: blocksAround }, (_, index) => block(`x${index}`, [{ insert: "Around" }]));
  const { document, server } = opened([...around, block("p", runs)]);
  const next = nativeProjection(document);
  const { content } = next.content.at(-1);
  const whole = content.map((node) => node.text).join("");
  const result = whole.slice(0, start) + value + whole.slice(end);
  next.content.at(-1).content = result ? [{ type: "text", text: result }] : [];

  const remote = updateFrom(server, (fragment) => other(fragment.get(blocksAround).get(0)));
  edit(document, next, { caret: { textBlockID: "p", offset: start + value.length } });
  assert.equal(document.fragment.get(blocksAround).get(0).toDelta().map((run) => run.insert).join(""), result);

  document.applyRemoteUpdate(remote);
  for (const update of document.drainLocalUpdates()) Y.applyUpdate(server, bytesFromBase64(update));
  const delta = document.fragment.get(blocksAround).get(0).toDelta();
  assert.deepEqual(server.getXmlFragment("default").get(blocksAround).get(0).toDelta(), delta);
  return delta;
}

test("two people who delete different copies of a word delete both", () => {
  const runs = [{ insert: "foo" }, { insert: "foo", attributes: phone }];
  assert.deepEqual(merged(runs, { start: 0, end: 3 }, (shared) => shared.delete(3, 3)), []);
  assert.deepEqual(merged(runs, { start: 3, end: 6 }, (shared) => shared.delete(0, 3)), []);
});

test("deleting in equal letters removes exactly the letters both people chose", () => {
  const length = 5;
  for (const blocksAround of [0, 2]) {
    for (let start = 0; start < length; start += 1) {
      for (let end = start + 1; end <= length; end += 1) {
        for (let from = 0; from < length; from += 1) {
          for (let to = from + 1; to <= length; to += 1) {
            const delta = merged([{ insert: "a".repeat(length) }], { start, end }, (shared) => shared.delete(from, to - from), blocksAround);
            const left = Array.from({ length }, (_, index) => index)
              .filter((index) => (index < start || index >= end) && (index < from || index >= to));
            assert.equal(delta.map((run) => run.insert).join(""), "a".repeat(left.length), `${start}-${end} and ${from}-${to}`);
          }
        }
      }
    }
  }
});

test("a letter typed next to an equal one goes where it was typed", () => {
  const typed = (start) => merged([{ insert: "ll" }], { start, end: start, value: "l" }, (shared) => shared.insert(1, "-"))
    .map((run) => run.insert).join("");
  assert.equal(typed(0), "ll-l");
  assert.equal(typed(2), "l-ll");
});

test("an emoji is replaced as a whole", () => {
  assert.deepEqual(
    merged([{ insert: "a\u{1F600}b" }], { start: 1, end: 3, value: "\u{1F601}" }, (shared) => shared.insert(4, "!")),
    [{ insert: "a\u{1F601}b!" }]
  );
});
