import { Mark } from "@tiptap/pm/model";
import { updateYFragment } from "y-prosemirror";
import { mappedText, strictMappingFor } from "./strict-mapping.js";

/**
 * Writes `next` to the shared document.
 *
 * updateYFragment takes a mark without attributes for equal to one that is missing. It would not
 * write a link on text that was bold before, for example when two paragraphs with the same text
 * trade places. `verifiesMarks` finds and writes those marks. Pages without hidden content keep the
 * updates they always had.
 */
export function updateFragment(ydoc, fragment, next, mappingState, { origin, verifiesMarks }) {
  const target = { transact: (operation) => ydoc.transact(operation, origin) };
  ydoc.transact(() => {
    updateYFragment(target, fragment, next, mappingState);
    const texts = verifiesMarks ? textsWithOtherMarks(fragment, next) : [];
    if (texts.length === 0) return;

    // Without any marks these texts differ from `next` in a way updateYFragment does see.
    for (const text of texts) {
      const keys = text.toDelta().flatMap((run) => Object.keys(run.attributes ?? {}));
      text.format(0, text.length, Object.fromEntries(keys.map((key) => [key, null])));
    }
    updateYFragment(target, fragment, next, strictMappingFor(fragment));
  }, origin);
}

function textsWithOtherMarks(parent, node) {
  const groups = [];
  node.forEach((child) => {
    if (child.isText && Array.isArray(groups.at(-1))) groups.at(-1).push(child);
    else groups.push(child.isText ? [child] : child);
  });
  const children = parent.toArray();
  return groups.flatMap((group, index) => {
    if (!Array.isArray(group)) return textsWithOtherMarks(children[index], group);
    return hasMarksOf(children[index], group) ? [] : [children[index]];
  });
}

function hasMarksOf(text, nodes) {
  const actual = mappedText(text, { isOMark: new Map() });
  const expected = [];
  for (const node of nodes) {
    const last = expected.at(-1);
    if (last && Mark.sameSet(last.marks, node.marks)) {
      expected[expected.length - 1] = last.withText(last.text + node.text);
    } else {
      expected.push(node);
    }
  }
  return actual.length === expected.length && actual.every((run, index) => run.eq(expected[index]));
}
