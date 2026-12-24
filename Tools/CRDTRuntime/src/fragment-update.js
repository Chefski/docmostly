import { Fragment, Mark } from "@tiptap/pm/model";
import { updateYFragment } from "y-prosemirror";
import * as Y from "yjs";
import { mappedText, strictMappingFor } from "./strict-mapping.js";
import { editAtCaret } from "./text-alignment.js";

/**
 * Writes `next` to the shared document.
 *
 * updateYFragment takes a mark without attributes for equal to one that is missing. It would not
 * write a link on text that was bold before, for example when two paragraphs with the same text
 * trade places. This finds and writes those marks.
 *
 * `caret` is where an edit to the text of one block ended, if that is known.
 */
export function updateFragment(ydoc, fragment, next, mappingState, { origin, caret }) {
  const target = { transact: (operation) => ydoc.transact(operation, origin) };
  const { mapping } = mappingState;
  next = reusingEqualBlocks(mappingState.doc, next);
  ydoc.transact(() => {
    if (caret) editTextAtCaret(fragment, mappingState.doc, next, caret.offset);
    updateYFragment(target, fragment, next, mappingState);
    const texts = textsWithOtherMarks(fragment, next, mapping);
    if (texts.length === 0) return;

    // Without any marks these texts differ from `next` in a way updateYFragment does see.
    for (const text of texts) {
      const keys = text.toDelta().flatMap((run) => Object.keys(run.attributes ?? {}));
      text.format(0, text.length, Object.fromEntries(keys.map((key) => [key, null])));
    }
    updateYFragment(target, fragment, next, strictMappingFor(fragment));
  }, origin);
}

/**
 * `next` with the blocks of `current` where both pages start or end alike. updateYFragment skips
 * them without reading them again.
 */
function reusingEqualBlocks(current, next) {
  const blocks = [];
  next.forEach((block) => blocks.push(block));
  const limit = Math.min(current.childCount, blocks.length);
  let start = 0;
  for (; start < limit && blocks[start].eq(current.child(start)); start += 1) blocks[start] = current.child(start);
  for (let end = 1; start + end <= limit; end += 1) {
    const block = current.child(current.childCount - end);
    if (!blocks[blocks.length - end].eq(block)) break;
    blocks[blocks.length - end] = block;
  }
  return next.copy(Fragment.fromArray(blocks));
}

/**
 * Changes the text where the user did. Deleting either half of "foofoo" looks the same afterwards,
 * and updateYFragment takes the last one. Somebody who deletes that one at the same time would then
 * delete the same letters, and the other half would stay.
 *
 * Does nothing where the place is not certain. updateYFragment then writes the whole change.
 */
function editTextAtCaret(parent, current, next, offset) {
  if (current.type !== next.type || (current.isTextblock && parent.length !== 1)) return;
  if (!current.isTextblock) {
    const index = onlyChangedChild(current, next);
    if (index === null || parent.length !== current.childCount) return;
    editTextAtCaret(parent.get(index), current.child(index), next.child(index), offset);
    return;
  }

  const text = parent.get(0);
  if (!(text instanceof Y.XmlText) || !hasOnlyText(current) || !hasOnlyText(next)) return;
  // By characters, so that an emoji is never cut in half.
  const before = [...current.textContent];
  const after = [...next.textContent];
  const edit = editAtCaret(before, after, [...next.textContent.slice(0, offset)].length);
  if (!edit) return;

  const start = before.slice(0, edit.start).join("").length;
  const removed = before.slice(edit.start, edit.end).join("");
  const inserted = after.slice(edit.start, edit.newEnd).join("");
  if (removed) text.delete(start, removed.length);
  if (inserted) text.insert(start, inserted);
}

/** Null if there is none or more than one. */
function onlyChangedChild(current, next) {
  if (current.childCount !== next.childCount) return null;
  let result = null;
  for (let index = 0; index < next.childCount; index += 1) {
    if (hasSameText(current.child(index), next.child(index))) continue;
    if (result !== null) return null;
    result = index;
  }
  return result;
}

/** Whether two blocks differ at most in attributes. The native editor gives an ID to every block without one. */
function hasSameText(current, next) {
  if (current === next || current.content === next.content) return true;
  if (current.type !== next.type || current.childCount !== next.childCount) return false;
  if (current.isTextblock) return current.content.eq(next.content);
  for (let index = 0; index < next.childCount; index += 1) {
    if (!hasSameText(current.child(index), next.child(index))) return false;
  }
  return true;
}

function hasOnlyText(node) {
  for (let index = 0; index < node.childCount; index += 1) {
    if (!node.child(index).isText) return false;
  }
  return true;
}

function textsWithOtherMarks(parent, node, mapping) {
  const groups = [];
  node.forEach((child) => {
    if (child.isText && Array.isArray(groups.at(-1))) groups.at(-1).push(child);
    else groups.push(child.isText ? [child] : child);
  });
  const children = parent.toArray();
  return groups.flatMap((group, index) => {
    if (mapping.isOriginal(children[index], group)) return [];
    if (!Array.isArray(group)) return textsWithOtherMarks(children[index], group, mapping);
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
