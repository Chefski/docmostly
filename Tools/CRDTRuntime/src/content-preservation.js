import { Fragment } from "@tiptap/pm/model";
import { UnsupportedContentError } from "./strict-mapping.js";

// The native editor sends back the whole page on every edit, without the attributes it does not
// model. Diffed as is, that reads as the user removing them everywhere. preserveContent copies
// them from the shared document onto the matching parts of the edited one before the diff. When a
// node attribute could belong to more than one edited node it throws instead of guessing.

/** Mark attributes the native editor reads and writes. It drops every other one. */
const nativeMarkAttributes = {
  link: ["href", "internal"],
  highlight: ["color", "colorName"],
  textStyle: ["color"],
  comment: ["commentId", "resolved"]
};

export function preserveContent(current, next) {
  if (!hasDroppedContent(current)) return;

  const matches = { textBlocks: new Set(), unchanged: new Set() };
  matchNodes(current, next, matches);
  preserveMovedTextBlocks(current, next, matches.textBlocks);
  preserveRemainingMarks(current, next, matches.unchanged);
}

function hasDroppedContent(node) {
  if (hasUndeclaredAttributes(node)) return true;
  if (node.isText) return node.marks.some(isDroppedMark);
  return someChild(node, hasDroppedContent);
}

function hasUndeclaredAttributes(node) {
  return undeclaredAttributes(node).length > 0;
}

function undeclaredAttributes(node) {
  return Object.keys(node.attrs).filter((key) => !(key in node.type.attrs));
}

function isDroppedMark(mark) {
  return isInvisibleMark(mark) || Object.keys(mark.attrs).some((key) => isDroppedMarkAttribute(mark, key));
}

function isDroppedMarkAttribute(mark, key) {
  const value = mark.attrs[key];
  if (value === null || value === undefined) return false;
  if (mark.type.name === "link" && key === "internal") return value === false;
  return !(nativeMarkAttributes[mark.type.name] ?? []).includes(key);
}

/** Marks the native editor cannot show, such as a tel: link, so their absence is not an edit. */
function isInvisibleMark(mark) {
  if (mark.type.name === "link") {
    return !/^(https?:|mailto:|\/|#)/i.test(String(mark.attrs.href ?? ""));
  }
  if (mark.type.name === "highlight") {
    return typeof mark.attrs.color !== "string" && typeof mark.attrs.colorName !== "string";
  }
  return false;
}

// Matching

function matchNodes(current, next, matches, isUnchanged = false) {
  if (current.type === next.type) preserveNodeAttributes(current, next);
  if (current.isTextblock && next.isTextblock) {
    matches.textBlocks.add(current).add(next);
    if (isUnchanged) {
      next.content = current.content;
      matches.unchanged.add(next);
    } else {
      preserveInlineContent(current, next);
    }
    return;
  }

  const currentChildren = children(current);
  const nextChildren = children(next);
  const match = (left, right, isUnchanged) => matchNodes(left, right, matches, isUnchanged);
  while (currentChildren.length && nextChildren.length && looksSame(currentChildren[0], nextChildren[0])) {
    match(currentChildren.shift(), nextChildren.shift(), true);
  }
  while (currentChildren.length && nextChildren.length && looksSame(currentChildren.at(-1), nextChildren.at(-1))) {
    match(currentChildren.pop(), nextChildren.pop(), true);
  }

  const nextByID = nodesByID(nextChildren);
  const currentByID = nodesByID(currentChildren);
  for (const [id, currentNode] of currentByID) {
    const nextNode = nextByID.get(id);
    if (!nextNode) continue;
    match(currentNode, nextNode);
    currentChildren.splice(currentChildren.indexOf(currentNode), 1);
    nextChildren.splice(nextChildren.indexOf(nextNode), 1);
  }

  for (const type of new Set(currentChildren.map((node) => node.type))) {
    const removed = currentChildren.filter((node) => node.type === type);
    const added = nextChildren.filter((node) => node.type === type);
    if (removed.length === added.length) {
      removed.forEach((node, index) => match(node, added[index]));
    } else if (added.length > 0) {
      requireNoLostAttributes(removed, added);
    }
  }
}

function nodesByID(nodes) {
  const result = new Map();
  const repeated = new Set();
  for (const node of nodes) {
    const id = node.attrs.id;
    if (id === null || id === undefined) continue;
    if (result.has(id)) repeated.add(id);
    result.set(id, node);
  }
  for (const id of repeated) result.delete(id);
  return result;
}

function requireNoLostAttributes(removed, added) {
  const remaining = countedAttributes(added);
  for (const [key, count] of countedAttributes(removed)) {
    if ((remaining.get(key) ?? 0) < count) {
      throw new UnsupportedContentError([JSON.parse(key).slice(0, 2).join(".")]);
    }
  }
}

function countedAttributes(nodes) {
  const counts = new Map();
  const visit = (node) => {
    for (const name of undeclaredAttributes(node)) {
      const key = JSON.stringify([node.type.name, name, node.attrs[name]]);
      counts.set(key, (counts.get(key) ?? 0) + 1);
    }
    node.forEach(visit);
  };
  nodes.forEach(visit);
  return counts;
}

/** Whether two nodes are equal as far as the native editor can tell. */
function looksSame(current, next) {
  if (current.type !== next.type || !hasSameNativeAttributes(current, next)) return false;
  if (current.isTextblock) {
    return current.content.eq(next.content) ||
      JSON.stringify(nativeRuns(current)) === JSON.stringify(nativeRuns(next));
  }
  if (current.childCount !== next.childCount) return false;
  return children(current).every((child, index) => looksSame(child, next.child(index)));
}

function hasSameNativeAttributes(current, next) {
  return Object.keys(current.type.attrs).every((key) => {
    const left = current.attrs[key] ?? null;
    const right = next.attrs[key] ?? null;
    if (key === "id" && left === null) return true;
    if (key === "textAlign" && (left ?? "left") === (right ?? "left")) return true;
    return left === right || JSON.stringify(left) === JSON.stringify(right);
  });
}

function nativeRuns(textBlock) {
  const runs = [];
  textBlock.forEach((node) => {
    if (!node.isText) {
      runs.push([node.type.name, declaredAttributes(node)]);
      return;
    }
    const marks = node.marks.filter((mark) => !isInvisibleMark(mark)).map(nativeMarkKey).sort().join();
    const previous = runs.at(-1);
    if (previous?.length === 3 && previous[1] === marks) {
      previous[2] += node.text;
    } else {
      runs.push(["text", marks, node.text]);
    }
  });
  return runs;
}

function declaredAttributes(node) {
  return Object.keys(node.type.attrs).map((key) => node.attrs[key] ?? null);
}

function nativeMarkKey(mark) {
  const attributes = Object.keys(mark.attrs)
    .filter((key) => (mark.attrs[key] ?? null) !== null && !isDroppedMarkAttribute(mark, key))
    .sort()
    .map((key) => [key, mark.attrs[key]]);
  return JSON.stringify([mark.type.name, attributes]);
}

// Preserving

function preserveNodeAttributes(current, next) {
  const missing = undeclaredAttributes(current).filter((key) => (next.attrs[key] ?? null) === null);
  if (missing.length === 0) return;

  next.attrs = Object.assign(Object.create(null), next.attrs);
  for (const key of missing) next.attrs[key] = current.attrs[key];
}

function preserveInlineContent(current, next) {
  const ranges = [];
  current.forEach((node, offset) => {
    if (!node.isText) {
      if (hasUndeclaredAttributes(node)) ranges.push({ from: offset, to: offset + 1, node });
      return;
    }
    for (const mark of node.marks.filter(isDroppedMark)) {
      ranges.push({ from: offset, to: offset + node.nodeSize, mark });
    }
  });
  if (ranges.length === 0) return;

  const moved = movedRange(inlineText(current), inlineText(next));
  for (const { from, to, node, mark } of ranges) {
    const start = moved.start(from);
    const end = moved.end(to);
    if (start >= end) continue;
    if (node) {
      preserveInlineNodeAttributes(node, next, start);
    } else if (isInvisibleMark(mark)) {
      addMark(mark, next, start, end);
    } else {
      const key = nativeMarkKey(mark);
      replaceMarks(next, (candidate, child, offset) =>
        candidate === key && offset < end && offset + child.nodeSize > start ? mark : undefined);
    }
  }
}

function inlineText(textBlock) {
  let text = "";
  textBlock.forEach((node) => { text += node.isText ? node.text : "￼".repeat(node.nodeSize); });
  return text;
}

/** Maps positions in `before` to `after`, given that one stretch between them was replaced. */
function movedRange(before, after) {
  const shortest = Math.min(before.length, after.length);
  let prefix = 0;
  while (prefix < shortest && before[prefix] === after[prefix]) prefix += 1;
  let suffix = 0;
  while (
    suffix < shortest - prefix &&
    before[before.length - suffix - 1] === after[after.length - suffix - 1]
  ) suffix += 1;

  const editEnd = before.length - suffix;
  const shift = after.length - before.length;
  return {
    start: (position) => {
      if (position < prefix) return position;
      return position >= editEnd ? position + shift : editEnd + shift;
    },
    end: (position) => {
      if (position <= prefix) return position;
      return position >= editEnd ? position + shift : prefix;
    }
  };
}

function preserveInlineNodeAttributes(node, textBlock, position) {
  textBlock.forEach((child, offset) => {
    if (offset === position && child.type === node.type) preserveNodeAttributes(node, child);
  });
}

function addMark(mark, textBlock, start, end) {
  const pieces = [];
  textBlock.forEach((child, offset) => {
    const from = Math.max(start - offset, 0);
    const to = Math.min(end - offset, child.nodeSize);
    if (!child.isText || from >= to || child.marks.some((other) => other.type === mark.type)) {
      pieces.push(child);
      return;
    }
    if (from > 0) pieces.push(child.cut(0, from));
    pieces.push(child.cut(from, to).mark(mark.addToSet(child.marks)));
    if (to < child.nodeSize) pieces.push(child.cut(to));
  });
  textBlock.content = Fragment.fromArray(pieces);
}

/** Swaps marks for the shared document's own version of them. `find` gets a mark's native key. */
function replaceMarks(textBlock, find) {
  textBlock.forEach((child, offset) => {
    if (!child.isText || child.marks.length === 0) return;
    let isChanged = false;
    const marks = child.marks.map((mark) => {
      const replacement = isDroppedMark(mark) ? undefined : find(nativeMarkKey(mark), child, offset);
      isChanged ||= Boolean(replacement);
      return replacement ?? mark;
    });
    if (isChanged) child.marks = marks;
  });
}

/** Text blocks that changed parent, for example when a list changes kind, still match by ID. */
function preserveMovedTextBlocks(current, next, matchedTextBlocks) {
  const currentByID = nodesByID(textBlocks(current));
  for (const [id, nextBlock] of nodesByID(textBlocks(next))) {
    const currentBlock = currentByID.get(id);
    if (!currentBlock || matchedTextBlocks.has(currentBlock) || matchedTextBlocks.has(nextBlock)) continue;
    if (currentBlock.type === nextBlock.type) preserveNodeAttributes(currentBlock, nextBlock);
    preserveInlineContent(currentBlock, nextBlock);
  }
}

/** Covers text that moved between blocks, such as the second half of a split paragraph. */
function preserveRemainingMarks(current, next, unchanged) {
  const marks = new Map();
  for (const textBlock of textBlocks(current)) {
    textBlock.forEach((node) => {
      for (const mark of node.marks.filter(isDroppedMark)) {
        const key = nativeMarkKey(mark);
        if (!marks.has(key)) marks.set(key, mark);
      }
    });
  }
  if (marks.size === 0) return;
  for (const textBlock of textBlocks(next)) {
    if (!unchanged.has(textBlock)) replaceMarks(textBlock, (key) => marks.get(key));
  }
}

function textBlocks(node) {
  const result = [];
  node.descendants((child) => {
    if (child.isTextblock) result.push(child);
    return !child.isTextblock;
  });
  return result;
}

function children(node) {
  const result = [];
  node.forEach((child) => result.push(child));
  return result;
}

function someChild(node, predicate) {
  for (let index = 0; index < node.childCount; index += 1) {
    if (predicate(node.child(index))) return true;
  }
  return false;
}
