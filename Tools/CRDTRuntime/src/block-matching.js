import { itemOrigins, replacementOrigins } from "./text-alignment.js";
import { InlineNodeNumbers, TextBlock, nativeLook } from "./text-block.js";

// Works out which text blocks of the shared page the text blocks of the edited page came from.
//
// IDs decide wherever both pages have them. Blocks with two different IDs are never matched, unless
// their text shows that one was split off the other or joined to it.

/**
 * Returns the edited page's text blocks, each with its `sources`: the old text and where each
 * character came from. Several sources mean that they cannot be told apart.
 *
 * `edit` holds what the native editor knows about the edit. See NativeEditorCRDTEditDetails.
 */
export function matchTextBlocks(current, next, edit = {}) {
  const inlineNodeNumbers = new InlineNodeNumbers();
  const before = collectTextBlocks(current, inlineNodeNumbers);
  const after = collectTextBlocks(next, inlineNodeNumbers);
  identify(before, after, edit);
  if (edit.caret && isSameSequence(before, after)) {
    before.forEach((block, index) => pair(block, after[index]));
  } else {
    pairByID(before, after);
    if (after.some((block) => !block.partner) || before.some((block) => !block.partner)) {
      pairByOrder(before, after);
      findSplits(after);
      findJoins(before);
    }
  }

  for (const block of after) {
    if (block.sources.length === 0 && block.partner) {
      block.sources = [{ text: block.partner, isWhole: true }];
    }
  }
  return after;
}

function collectTextBlocks(document, inlineNodeNumbers) {
  const result = [];
  document.descendants((node) => {
    if (node.isTextblock) result.push(new TextBlock(node, inlineNodeNumbers));
    return !node.isTextblock;
  });
  return result;
}

function identify(before, after, edit) {
  const generated = new Set(edit.generatedTextBlockIDs ?? []);
  const renamed = new Map(Object.entries(edit.renamedTextBlockIDs ?? {}));
  const idOf = (block) => {
    const id = block.node.attrs.id ?? null;
    return generated.has(id) ? null : id;
  };
  for (const block of before) block.id = idOf(block);
  for (const block of after) {
    const id = idOf(block);
    block.id = renamed.get(id) ?? id;
  }

  // Blocks that have no ID in the shared page have had one in the editor all along.
  const previousIDs = edit.previousTextBlockIDs ?? [];
  const describesPage = previousIDs.length === before.length &&
    before.every(({ node }, index) => (node.attrs.id ?? null) === null || node.attrs.id === previousIDs[index]);
  if (!describesPage) return;
  before.forEach((block, index) => {
    if (!generated.has(previousIDs[index])) block.id ??= previousIDs[index];
  });
}

/** Typing changes the text of one block and leaves the others where they are. */
function isSameSequence(before, after) {
  return before.length === after.length &&
    before.every((block, index) => block.id === null || block.id === after[index].id);
}

function pairByID(before, after) {
  const beforeByID = uniqueByID(before);
  for (const [id, block] of uniqueByID(after)) {
    if (beforeByID.has(id)) pair(beforeByID.get(id), block);
  }
}

function uniqueByID(blocks) {
  return uniqueByKey(blocks, blocks.map((block) => block.id), (block) => block.id === null);
}

function uniqueByKey(items, keys, isLeftOut) {
  const result = new Map();
  const repeated = new Set();
  items.forEach((item, index) => {
    if (isLeftOut(item)) return;
    if (result.has(keys[index])) repeated.add(keys[index]);
    result.set(keys[index], item);
  });
  for (const key of repeated) result.delete(key);
  return result;
}

function pair(source, block) {
  source.partner = block;
  block.partner = source;
}

function pairByOrder(before, after) {
  const beforeIDs = new Set(before.map((block) => block.id));
  const afterIDs = new Set(after.map((block) => block.id));
  const key = (block, isBefore) => {
    const isShared = block.id !== null && (isBefore ? afterIDs : beforeIDs).has(block.id);
    if (isShared) return `id ${block.id}`;
    // An old ID that is gone belongs to a block that is gone. A new one may be the first ID of a
    // block that had none.
    return isBefore && block.id !== null ? `gone ${block.id}` : `look ${nativeLook(block.node)}`;
  };

  matchByOrder(before, after, {
    beforeKeys: before.map((block) => key(block, true)),
    afterKeys: after.map((block) => key(block, false)),
    isTaken: (block) => Boolean(block.partner),
    canPair: (source, block) => source.id === null && !beforeIDs.has(block.id) &&
      (source.node.type === block.node.type || (isProse(source.node) && isProse(block.node))),
    pair,
    chooseFrom: (sources, block) => {
      block.sources = sources.map((source) => ({ text: source, isWhole: true }));
      for (const source of sources) source.isAccountedFor = true;
    }
  });
}

function isProse(node) {
  return node.type.name === "paragraph" || node.type.name === "heading";
}

/**
 * Pairs the remaining items of two lists: first equal ones that kept their order, then equal ones
 * that moved, then changed ones if equally many stand between the same neighbours. Calls
 * `chooseFrom` for an item that equals several old ones and is certain to be one of them.
 */
export function matchByOrder(before, after, { beforeKeys, afterKeys, isTaken, canPair, pair, chooseFrom }) {
  const numbers = new Map();
  const number = (key) => {
    if (!numbers.has(key)) numbers.set(key, numbers.size);
    return numbers.get(key);
  };
  const itemsFrom = itemOrigins(beforeKeys.map(number), afterKeys.map(number));

  const anchors = [];
  after.forEach((item, index) => {
    const origin = itemsFrom[index];
    if (!origin || origin.inserted || origin.from.length === 0) return;
    if (origin.from.length > 1) {
      if (!isTaken(item)) chooseFrom(origin.from.map((position) => before[position]), item);
      return;
    }
    anchors.push([origin.from[0], index]);
    if (!isTaken(item) && !isTaken(before[origin.from[0]])) pair(before[origin.from[0]], item);
  });

  const movedItems = uniqueByKey(before, beforeKeys, isTaken);
  for (const [key, item] of uniqueByKey(after, afterKeys, isTaken)) {
    if (movedItems.has(key)) pair(movedItems.get(key), item);
  }

  let beforeStart = 0;
  let afterStart = 0;
  for (const [beforeEnd, afterEnd] of [...anchors, [before.length, after.length]]) {
    const removed = before.slice(beforeStart, beforeEnd).filter((item) => !isTaken(item));
    const added = after.slice(afterStart, afterEnd).filter((item) => !isTaken(item));
    if (removed.length === added.length) {
      removed.forEach((item, index) => {
        if (canPair(item, added[index])) pair(item, added[index]);
      });
    } else if (removed.length > 0 && added.length > 0 && canPair(removed[0], added[0])) {
      // One block became two, or two became one. The caller checks that their text agrees.
      if (removed.length + added.length === 3 && isSplitOrJoin(removed, added)) pair(removed[0], added[0]);
    }
    beforeStart = beforeEnd + 1;
    afterStart = afterEnd + 1;
  }
}

function isSplitOrJoin(removed, added) {
  if (!(removed[0] instanceof TextBlock)) return false;
  return removed.length === 1
    ? isSplit(removed[0], added[0], added[1])
    : isJoin(removed[0], removed[1], added[0]);
}

/** A split puts the end of a block, or nothing, into a new one after it. */
function findSplits(after) {
  let shortened = null;
  for (const block of after) {
    if (block.partner) {
      if (!hasSameText(block.partner, block)) shortened = block;
      continue;
    }
    if (block.sources.length > 0 || !shortened || !isSplit(shortened.partner, shortened, block)) continue;

    const source = shortened.partner;
    shortened.sources = [{ text: source, origins: shiftedOrigins(shortened, 0) }];
    block.sources = [{ text: source, origins: shiftedOrigins(block, source.points.length - block.points.length) }];
    shortened = null;
  }
}

function isSplit(source, head, tail) {
  return head.points.length + tail.points.length <= source.points.length &&
    startsWith(source.points, head.points) &&
    endsWith(source.points, tail.points);
}

/** A join puts a whole block at the end of the one before it. */
function findJoins(before) {
  let extended = null;
  for (const block of before) {
    if (block.partner) {
      if (!hasSameText(block, block.partner)) extended = block;
      continue;
    }
    if (block.isAccountedFor || !extended || !isJoin(extended, block, extended.partner)) continue;

    const joined = extended.partner;
    joined.sources = [{
      text: extended.followedBy(block),
      origins: replacementOrigins(
        extended.points.length + block.points.length,
        joined.points.length,
        extended.points.length,
        block.points.length
      )
    }];
    extended = null;
  }
}

function isJoin(head, tail, joined) {
  return tail.points.length > 0 &&
    joined.points.length >= head.points.length + tail.points.length &&
    startsWith(joined.points, head.points) &&
    endsWith(joined.points, tail.points);
}

function shiftedOrigins(block, shift) {
  return block.points.map((_, index) => ({ from: [index + shift] }));
}

function hasSameText(left, right) {
  return left.points.length === right.points.length && startsWith(left.points, right.points);
}

function startsWith(points, start) {
  return start.every((point, index) => point === points[index]);
}

function endsWith(points, end) {
  const shift = points.length - end.length;
  return end.every((point, index) => point === points[index + shift]);
}
