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
 * Returns whether the page has anything the native editor drops. `edit` holds what that editor
 * knows about the edit. See NativeEditorCRDTEditDetails.
 */
export function preserveContent(current, next, edit) {
  if (!hasDroppedContent(current)) return false;

  const textBlocks = matchTextBlocks(current, next, edit);
  preserveBlockAttributes(current, next, textBlocks);
  for (const block of textBlocks) {
    const isEdited = edit?.caret && block.node.attrs.id === edit.caret.textBlockID;
    preserveInlineContent(block, isEdited ? block.pointAt(edit.caret.offset) : null);
  }
  return true;
}

function hasDroppedContent(node) {
  if (undeclaredAttributes(node).length > 0) return true;
  if (node.isText) return node.marks.some(isDroppedMark);
  for (let index = 0; index < node.childCount; index += 1) {
    if (hasDroppedContent(node.child(index))) return true;
  }
  return false;
}
