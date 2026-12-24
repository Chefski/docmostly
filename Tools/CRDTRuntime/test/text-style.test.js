import assert from "node:assert/strict";
import test from "node:test";
import { assertSynchronized, edit, element, opened, text } from "../test-support/page.js";

const georgia = { fontFamily: "Georgia" };
const red = "#ff0000";
const green = "#00ff00";

/** The text styles after an edit, as [text, attributes]. `next` is what the native editor shows: text and colour. */
function stylesAfter(runs, next, details) {
  const { document, server } = opened([element("paragraph", { id: "p", indent: 0 }, [text(runs.map(([insert, style]) => ({
    insert,
    ...(style && { attributes: { textStyle: style } })
  })))])]);
  edit(document, { type: "doc", content: [{ type: "paragraph", attrs: { id: "p", indent: 0 }, content: next.map(([value, color]) => ({
    type: "text",
    text: value,
    ...(color && { marks: [{ type: "textStyle", attrs: { color } }] })
  })) }] }, details);

  const { content } = document.currentSnapshot().document;
  assertSynchronized(document, server, content);
  return content[0].content.map((node) => [
    node.text,
    Object.fromEntries(Object.entries(node.marks?.[0]?.attrs ?? {}).filter(([, value]) => value !== null))
  ]);
}

test("another text colour keeps the font", () => {
  assert.deepEqual(
    stylesAfter([["hello", { color: red, ...georgia }]], [["he", red], ["llo", green]]),
    [["he", { color: red, ...georgia }], ["llo", { color: green, ...georgia }]]
  );
});

test("removing the text colour keeps the font", () => {
  assert.deepEqual(stylesAfter([["hello", { color: red, ...georgia }]], [["hello"]]), [["hello", georgia]]);
  assert.deepEqual(stylesAfter([["hello", { color: red }]], [["hello"]]), [["hello", {}]]);
});

test("a font without a colour survives edits and takes a colour", () => {
  const runs = [["font", georgia], [" none"]];
  assert.deepEqual(stylesAfter(runs, [["font none!"]]), [["font", georgia], [" none!", {}]]);
  assert.deepEqual(
    stylesAfter(runs, [["font", green], [" none"]]),
    [["font", { color: green, ...georgia }], [" none", {}]]
  );
});

test("text gets a font only where it was put inside of it", () => {
  const caret = (offset) => ({ caret: { textBlockID: "p", offset } });
  const runs = [["ab", georgia], ["c"]];
  assert.deepEqual(stylesAfter(runs, [["axbc"]], caret(2)), [["axb", georgia], ["c", {}]]);
  assert.deepEqual(stylesAfter(runs, [["abxc"]], caret(3)), [["ab", georgia], ["xc", {}]]);
});

test("a colour given to one text does not give its font to another", () => {
  stylesAfter([["a", { color: red, ...georgia }]], [["a", green]]);
  assert.deepEqual(stylesAfter([["b"]], [["b", green]]), [["b", { color: green }]]);
  assert.deepEqual(stylesAfter([["b", { color: red }]], [["b"]]), [["b", {}]]);
});
