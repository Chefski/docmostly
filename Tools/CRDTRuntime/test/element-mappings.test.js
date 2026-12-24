import assert from "node:assert/strict";
import test from "node:test";
import * as Y from "yjs";
import { strictMappingFor } from "../src/strict-mapping.js";
import { edit, element, nativeProjection, opened, paragraph, text, updateFrom } from "../test-support/page.js";
import { randomSource } from "../test-support/random-page.js";

test("only what an edit touched is mapped again", () => {
  const { document } = opened([
    element("bulletList", {}, [element("listItem", {}, [paragraph("a", "One")]), element("listItem", {}, [paragraph("b", "Two")])]),
    paragraph("c", "Three")
  ]);
  const before = document.mappingState().doc;
  const next = nativeProjection(document);
  next.content[0].content[1].content[0].content[0].text = "Two!";

  edit(document, next);

  const after = document.mappingState().doc;
  assert.equal(after.child(1), before.child(1));
  assert.equal(after.child(0).child(0), before.child(0).child(0));
  assert.notEqual(after.child(0).child(1), before.child(0).child(1));
});

test("edits inside of one transaction see each other", () => {
  const { document } = opened([paragraph("a", "abc")]);
  const page = (value) => ({ type: "doc", content: [
    { type: "paragraph", attrs: { id: "a", indent: 0 }, content: [{ type: "text", text: value }] }
  ] });
  document.mappingState();

  document.ydoc.transact(() => {
    edit(document, page("abc!"));
    edit(document, page("abc"));
  });

  assert.equal(document.fragment.get(0).get(0).toString(), "abc");
  assert.equal(document.mappingState().doc.textContent, "abc");
});

test("kept mappings always match the shared document", () => {
  for (let seed = 1; seed <= 150; seed += 1) {
    const random = randomSource(seed);
    const { document, server } = opened([
      element("bulletList", {}, [element("listItem", {}, [paragraph("a", "One two")])]),
      element("table", {}, [element("tableRow", {}, [element("tableCell", { colspan: 1 }, [paragraph("b", "Cell")])])]),
      paragraph("c", "Three")
    ]);
    for (let step = 0; step < 12; step += 1) {
      if (random.chance(0.4)) {
        const next = nativeProjection(document);
        if (random.chance(0.5)) next.content.reverse();
        else next.content.push({ type: "paragraph", attrs: { id: `n${step}`, indent: 0 }, content: [{ type: "text", text: "New" }] });
        edit(document, next);
        for (const update of document.drainLocalUpdates()) Y.applyUpdate(server, Buffer.from(update, "base64"));
      } else {
        document.applyRemoteUpdate(updateFrom(server, (fragment) => changeRandomly(fragment, random)));
      }

      const kept = document.elementMappings.mappingFor(document.fragment);
      const fresh = strictMappingFor(document.fragment);
      assert.deepEqual(kept.doc.toJSON(), fresh.doc.toJSON(), `seed ${seed}, step ${step}`);
      assert.deepEqual([...kept.isOMark.keys()], [...fresh.isOMark.keys()], `seed ${seed}, step ${step}`);
    }
  }
});

function changeRandomly(fragment, random) {
  const texts = [];
  const elements = [];
  const visit = (parent) => {
    for (const child of parent.toArray()) {
      if (child instanceof Y.XmlText) texts.push(child);
      else {
        elements.push(child);
        visit(child);
      }
    }
  };
  visit(fragment);

  const target = random.pick(texts.length > 0 ? texts : [null]);
  const change = random.below(5);
  if (change === 0 && target) target.insert(random.below(target.length + 1), "x");
  else if (change === 1 && target?.length) target.delete(random.below(target.length), 1);
  else if (change === 2 && target?.length) {
    const comment = { commentId: `c${random.below(3)}`, resolved: false };
    target.format(0, 1 + random.below(target.length), { [random.pick(["bold", "comment--abcdefgh"])]: random.pick([comment, null]) });
  } else if (change === 3) random.pick(elements).setAttribute("future", String(random.below(9)));
  else fragment.insert(random.below(fragment.length + 1), [element("paragraph", { id: `r${random.below(99999)}` }, [text([{ insert: "Remote" }])])]);
}
