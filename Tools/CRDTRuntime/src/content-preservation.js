import { preserveBlockAttributes } from "./attribute-preservation.js";
import { matchTextBlocks } from "./block-matching.js";
import { preserveInlineContent } from "./mark-preservation.js";
import { isDroppedMark } from "./native-marks.js";
import { undeclaredAttributes } from "./text-block.js";

// The native editor sends back the whole page on every edit, without the marks and attributes it
// does not model. Diffed as is, that reads as the user removing them everywhere. preserveContent
// copies them from the shared document onto the text and nodes they belong to before the diff.
//
// It first works out which text block became which, then where each character came from, and only
// then moves marks. A mark is dropped rather than put on text that may never have had it, and an
// attribute that could belong to several nodes makes the edit fail rather than guess.

/**
 * Changes `next` to include what the native editor drops. `edit` holds what that editor knows about
 * the edit. See NativeEditorCRDTEditDetails.
 */
export function preserveContent(current, next, edit) {
  if (!hasDroppedContent(current)) return;

  const textBlocks = matchTextBlocks(current, next, edit);
  preserveBlockAttributes(current, next, textBlocks);
  for (const block of textBlocks) {
    const isEdited = edit?.caret && block.node.attrs.id === edit.caret.textBlockID;
    preserveInlineContent(block, isEdited ? block.pointAt(edit.caret.offset) : null);
  }
}

/** Answers for blocks of the shared page, whose nodes stay the same until the block changes. */
const knownAnswers = new WeakMap();

function hasDroppedContent(node) {
  if (node.isText) return node.marks.some(isDroppedMark);
  if (!knownAnswers.has(node)) {
    let answer = undeclaredAttributes(node).length > 0;
    for (let index = 0; !answer && index < node.childCount; index += 1) answer = hasDroppedContent(node.child(index));
    knownAnswers.set(node, answer);
  }
  return knownAnswers.get(node);
}
