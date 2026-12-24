import { nativeMarkKey, isInvisibleMark } from "./native-marks.js";

/** Numbers inline nodes after the last Unicode code point, equal ones alike. */
export class InlineNodeNumbers {
  constructor() {
    this.numbers = new Map();
  }

  numberFor(node) {
    const key = JSON.stringify([node.type.name, declaredAttributes(node)]);
    if (!this.numbers.has(key)) this.numbers.set(key, 0x110000 + this.numbers.size);
    return this.numbers.get(key);
  }
}

/**
 * A block of text as a list of points: one number per Unicode code point or inline node. For each
 * point it knows the runs of marks around it and, for an inline node, the node.
 */
export class TextBlock {
  constructor(node, inlineNodeNumbers) {
    this.node = node;
    this.inlineNodeNumbers = inlineNodeNumbers;
    this.contentOrNull = null;
    this.id = null;
    /** The block it is matched with on the other side. */
    this.partner = null;
    this.sources = [];
  }

  get points() {
    return this.content.points;
  }

  get offsets() {
    return this.content.offsets;
  }

  get runs() {
    return this.content.runs;
  }

  /** For each point, the marks on it as the native editor shows them. */
  get looks() {
    return this.content.looks;
  }

  get nodes() {
    return this.content.nodes;
  }

  /** The point at an offset counted as ProseMirror does, or null if there is none. */
  pointAt(offset) {
    const index = this.offsets.indexOf(offset);
    if (index >= 0) return index;
    return offset === this.node.content.size ? this.points.length : null;
  }

  /** This text with another block's text after it. */
  followedBy(other) {
    const shift = this.points.length;
    const moved = new Map();
    const movedRun = (run) => {
      if (!moved.has(run)) moved.set(run, { ...run, start: run.start + shift, end: run.end + shift });
      return moved.get(run);
    };
    const movedRuns = new Map();
    return {
      points: [...this.points, ...other.points],
      nodes: [...this.nodes, ...other.nodes],
      looks: [...this.looks, ...other.looks],
      runs: [...this.runs, ...other.runs.map((runs) => {
        if (!movedRuns.has(runs)) movedRuns.set(runs, runs.map(movedRun));
        return movedRuns.get(runs);
      })]
    };
  }

  /** Read on first use, because most blocks of a page are untouched and never need it. */
  get content() {
    this.contentOrNull ??= readContent(this.node, this.inlineNodeNumbers);
    return this.contentOrNull;
  }
}

function readContent(textBlock, inlineNodeNumbers) {
  const content = { points: [], offsets: [], runs: [], looks: [], nodes: [] };
  let openRuns = [];
  textBlock.forEach((node, offset) => {
    const start = content.points.length;
    const look = visibleLook(node);
    if (!node.isText) {
      openRuns = [];
      addPoint(content, { point: inlineNodeNumbers.numberFor(node), offset, runs: openRuns, look, node });
      return;
    }
    openRuns = node.marks.map((mark) =>
      openRuns.find((run) => run.mark.eq(mark)) ?? { mark, key: nativeMarkKey(mark), start, end: start });
    let position = offset;
    for (const character of node.text) {
      addPoint(content, { point: character.codePointAt(0), offset: position, runs: openRuns, look, node: null });
      position += character.length;
    }
    for (const run of openRuns) run.end = content.points.length;
  });
  return content;
}

function addPoint(content, { point, offset, runs, look, node }) {
  content.points.push(point);
  content.offsets.push(offset);
  content.runs.push(runs);
  content.looks.push(look);
  content.nodes.push(node);
}

function visibleLook(node) {
  return node.marks.filter((mark) => !isInvisibleMark(mark)).map(nativeMarkKey).sort().join();
}

/** Equal for nodes whose content looks the same in the native editor. */
export function nativeLook(node) {
  if (node.isTextblock) return JSON.stringify(nativeRuns(node));

  const parts = [];
  node.forEach((child) => {
    parts.push([child.type.name, nativeAttributes(child), nativeLook(child)]);
  });
  return JSON.stringify(parts);
}

/** The attributes the native editor keeps, without the ones it fills in by itself. */
export function nativeAttributes(node) {
  return Object.keys(node.type.attrs).map((key) => {
    if (key === "id") return null;
    if (key === "textAlign" && node.attrs[key] === "left") return null;
    return node.attrs[key] ?? null;
  });
}

function nativeRuns(textBlock) {
  const runs = [];
  textBlock.forEach((node) => {
    if (!node.isText) {
      runs.push([node.type.name, declaredAttributes(node)]);
      return;
    }
    const marks = visibleLook(node);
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

/** Attributes the shared page has on a node and the runtime's schema does not know. */
export function undeclaredAttributes(node) {
  return Object.keys(node.attrs).filter((key) => !(key in node.type.attrs));
}
