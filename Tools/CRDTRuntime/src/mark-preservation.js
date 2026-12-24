import { Fragment, Mark } from "@tiptap/pm/model";
import { invisiblePart, isDroppedMark, nativeMarkKey, withInvisiblePart } from "./native-marks.js";
import { UnsupportedContentError } from "./strict-mapping.js";
import { origins } from "./text-alignment.js";
import { nativeLook, undeclaredAttributes } from "./text-block.js";

// Gives the marks and inline attributes that the native editor dropped back to the text they were
// on. Where a character may have come from several places, it only gets what all of them had.

/** `caret` is the point in the edited block where the edit ended, if that is known. */
export function preserveInlineContent(block, caret) {
  if (block.sources.length === 0) return;

  const [{ text, isWhole }] = block.sources;
  if (block.sources.length === 1 && isWhole && looksSame(text.node, block.node)) {
    block.node.content = text.node.content;
    return;
  }
  if (!block.sources.some((source) => hasDroppedInlineContent(source.text))) return;

  const histories = block.sources.map((source) => ({
    text: source.text,
    origins: likelyOrigins(source.text, block, source.origins ?? origins(source.text.points, block.points, caret))
  }));
  preserveInlineAttributes(block, histories);
  preserveMarks(block, histories);
}

/** Of several places a character may have come from, keeps those where it had the same formatting. */
function likelyOrigins(text, block, history) {
  return history.map((origin, index) => {
    if (!origin || origin.from.length < 2) return origin;
    const from = origin.from.filter((position) => text.looks[position] === block.looks[index]);
    return from.length > 0 ? { ...origin, from } : origin;
  });
}

function looksSame(current, next) {
  return current.content.eq(next.content) || nativeLook(current) === nativeLook(next);
}

function hasDroppedInlineContent(text) {
  return text.nodes.some((node) => node && undeclaredAttributes(node).length > 0) ||
    text.runs.some((runs) => runs.some((run) => isDroppedMark(run.mark)));
}

// Marks

function preserveMarks(block, histories) {
  const continuedRuns = new Map();
  const continuedRunFor = (key) => {
    if (!continuedRuns.has(key)) continuedRuns.set(key, rememberingLast(continuedRun(key)));
    return continuedRuns.get(key);
  };
  const pieces = [];
  let index = 0;
  block.node.forEach((child) => {
    if (!child.isText) {
      pieces.push(child);
      index += 1;
      return;
    }

    const visibleMarks = child.marks
      .filter((mark) => !isDroppedMark(mark))
      .map((mark) => ({ mark, key: nativeMarkKey(mark), findForNew: continuedRunFor(nativeMarkKey(mark)) }));
    let start = 0;
    let offset = 0;
    let marks = null;
    for (const character of child.text) {
      const nextMarks = marksAt(block, child, visibleMarks, histories, index);
      if (marks !== null && !Mark.sameSet(marks, nextMarks)) {
        pieces.push(child.cut(start, offset).mark(marks));
        start = offset;
      }
      marks = nextMarks;
      offset += character.length;
      index += 1;
    }
    pieces.push(child.cut(start).mark(marks));
  });
  block.node.content = Fragment.fromArray(joiningEqualText(pieces));
}

function marksAt(block, child, visibleMarks, histories, index) {
  let marks = child.marks;
  for (const { mark, key, findForNew } of visibleMarks) {
    const original = sharedMark(histories, index, (runs) => runs.find((run) => run.key === key), findForNew);
    if (original && !original.eq(mark)) {
      marks = marks.map((other) => other === mark ? original : other);
    }
  }

  for (const hidden of hiddenMarks(histories, index)) {
    if (!block.node.type.allowsMarkType(hidden.type)) continue;
    marks = marks.some((mark) => mark.type === hidden.type)
      ? marks.map((mark) => withInvisiblePart(mark, hidden))
      : hidden.addToSet(marks);
  }
  return marks;
}

/** The invisible marks, or parts of marks, a character had wherever it may have come from. */
function hiddenMarks(histories, index) {
  const [{ text, origins: history }] = histories;
  const origin = history[index];
  if (!origin) return [];

  const position = origin.from[0] ?? origin.inserted.left;
  return (text.runs[position] ?? [])
    .filter((run) => invisiblePart(run.mark))
    .map((run) => sharedMark(
      histories,
      index,
      (runs) => runs.find((other) => other.mark.eq(run.mark)),
      surroundingRun(run.mark)
    ))
    .filter(Boolean)
    .map(invisiblePart);
}

/**
 * The mark that `find` returns for every place the character may have come from, if it is the same
 * one everywhere. `findForNew` answers for the possibility that the character is new.
 */
function sharedMark(histories, index, find, findForNew) {
  let result = null;
  for (const { text, origins: history } of histories) {
    const origin = history[index];
    if (!origin) return null;
    const runs = origin.from.map((position) => find(text.runs[position]));
    if (origin.inserted) runs.push(findForNew(text, origin.inserted));
    for (const run of runs) {
      if (!run || (result && !result.eq(run.mark))) return null;
      result = run.mark;
    }
  }
  return result;
}

/** New text belongs to an invisible mark only when it was put inside it. */
function surroundingRun(mark) {
  return (text, { left, right }) =>
    text.runs[left]?.find((run) => run.mark.eq(mark) && run.end > right);
}

/** New text that shows a mark continues it, as typing does: the replaced one, or its neighbour's. */
function continuedRun(key) {
  return (text, { left, right, replaced }) => {
    const find = (first, last) => text.runs[first]?.find((run) => run.key === key && run.end > last);
    if (replaced === 0 && right > left + 1) return find(Math.max(left, 0), right - 1);

    const runs = runsBetween(text, left + 1, right).filter((run) => run.key === key);
    if (runs.length > 0) return runs.every((run) => run.mark.eq(runs[0].mark)) ? runs[0] : undefined;
    return find(left, left) ?? find(right, right);
  };
}

/** Characters inserted together ask the same question, and answering it can mean reading all that they replaced. */
function rememberingLast(find) {
  let last = null;
  return (text, inserted) => {
    if (last?.inserted !== inserted || last.text !== text) last = { text, inserted, run: find(text, inserted) };
    return last.run;
  };
}

/** The different runs that touch a range of the text. */
function runsBetween(text, start, end) {
  const result = new Set();
  for (let position = start; position < end;) {
    const runs = text.runs[position];
    for (const run of runs) result.add(run);
    position = Math.max(position + 1, ...(runs.length > 0 ? [Math.min(...runs.map((run) => run.end))] : []));
  }
  return [...result];
}

function joiningEqualText(nodes) {
  const result = [];
  for (const node of nodes) {
    const last = result.at(-1);
    if (last?.isText && node.isText && Mark.sameSet(last.marks, node.marks)) {
      result[result.length - 1] = last.withText(last.text + node.text);
    } else {
      result.push(node);
    }
  }
  return result;
}

// Inline nodes

function preserveInlineAttributes(block, histories) {
  const unplaced = [];
  const placed = new Set();
  block.nodes.forEach((node, index) => {
    if (!node) return;
    const candidates = histories.flatMap(({ text, origins: history }) => {
      const origin = history[index];
      if (!origin) return [null];
      return [...origin.from.map((position) => text.nodes[position]), ...(origin.inserted ? [null] : [])];
    });
    if (candidates.every((candidate) => candidate === null)) {
      unplaced.push(node);
      return;
    }
    for (const candidate of candidates) placed.add(candidate);
    const [first] = candidates;
    if (!candidates.every((candidate) => hasSameUndeclaredAttributes(candidate, first))) refuse(candidates);
    assignMissingAttributes(first, node);
  });

  // A mention or status that was edited looks like a new one in place of the old.
  const removed = histories[0].text.nodes.filter((node) => node && !placed.has(node));
  for (const type of new Set(removed.map((node) => node.type))) {
    const old = removed.filter((node) => node.type === type);
    const added = unplaced.filter((node) => node.type === type);
    if (old.length === 1 && added.length === 1) {
      assignMissingAttributes(old[0], added[0]);
    } else if (added.length > 0) {
      refuseIfUndeclared(old);
    }
  }
}

function hasSameUndeclaredAttributes(left, right) {
  const values = (node) => node === null ? "[]" :
    JSON.stringify(undeclaredAttributes(node).sort().map((key) => [key, node.attrs[key]]));
  return values(left) === values(right);
}

export function assignMissingAttributes(source, node) {
  if (!source || source.type !== node.type) return;
  const missing = undeclaredAttributes(source).filter((key) => (node.attrs[key] ?? null) === null);
  if (missing.length === 0) return;

  node.attrs = Object.assign(Object.create(null), node.attrs);
  for (const key of missing) node.attrs[key] = source.attrs[key];
}

/** It is unclear which node an attribute belongs to, and dropping it would change the page. */
export function refuseIfUndeclared(nodes) {
  if (nodes.some((node) => node && undeclaredAttributes(node).length > 0)) refuse(nodes);
}

function refuse(nodes) {
  const names = nodes.filter(Boolean)
    .flatMap((node) => undeclaredAttributes(node).map((key) => `${node.type.name}.${key}`));
  throw new UnsupportedContentError([...new Set(names)].sort());
}
