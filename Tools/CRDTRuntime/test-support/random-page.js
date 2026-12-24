// A small model of the native editor. It knows where every character really came from, which the
// runtime has to work out from the result.

/** Mulberry32: small, fast and the same everywhere. */
export function randomSource(seed) {
  let state = seed >>> 0;
  const next = () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let value = Math.imul(state ^ (state >>> 15), state | 1);
    value ^= value + Math.imul(value ^ (value >>> 7), value | 61);
    return ((value ^ (value >>> 14)) >>> 0) / 4294967296;
  };
  const below = (limit) => Math.floor(next() * limit);
  return { below, chance: (probability) => next() < probability, pick: (list) => list[below(list.length)] };
}

const vocabulary = ["foo", "foo", "bar", "Call", "o", "ll", " ", " ", " ", ".", "\u{1F600}", "\u{1F601}", "é"];
const pageURL = "https://a.b";

export class RandomPage {
  #serial = 0;
  #identity = 0;

  constructor(random, { hasUnknownAttributes, hasIDs }) {
    this.random = random;
    this.hasUnknownAttributes = hasUnknownAttributes;
    this.blocks = Array.from({ length: 2 + random.below(5) }, () => {
      const block = this.#newBlock(random.pick(["paragraph", "paragraph", "heading", "item", "item"]));
      block.stored = { type: block.kind === "heading" ? "heading" : "paragraph", id: hasIDs ? `id${block.serial}` : null };
      block.characters = this.#text(random.below(7));
      return block;
    });
    this.#nameLists();
  }

  #newBlock(kind) {
    this.#serial += 1;
    return { serial: this.#serial, kind, stored: null, characters: [] };
  }

  #text(wordCount) {
    const { random } = this;
    const characters = [];
    for (let word = 0; word < wordCount; word += 1) {
      const link = random.chance(0.4) ? this.#randomLink() : null;
      if (random.chance(0.08)) {
        characters.push(this.#atom());
        continue;
      }
      for (const value of random.pick(vocabulary)) {
        characters.push({ identity: this.#nextIdentity(), value, link, isBold: random.chance(0.1) });
      }
    }
    return characters;
  }

  /** Stays with a character through every edit. */
  #nextIdentity() {
    this.#identity += 1;
    return this.#identity;
  }

  #randomLink() {
    const { random } = this;
    return random.chance(0.6)
      ? { href: `tel:${random.below(3)}`, target: null }
      : { href: pageURL, target: null, ...(random.chance(0.6) && { title: `title${random.below(3)}` }) };
  }

  #atom() {
    return {
      identity: this.#nextIdentity(),
      atom: { text: this.random.pick(["Done", "Ship"]), color: "green" },
      unknown: this.hasUnknownAttributes && this.random.chance(0.7) ? this.random.below(1000) : null
    };
  }

  #nameLists() {
    for (const list of this.lists()) {
      const unknown = this.hasUnknownAttributes && this.random.chance(0.5) ? this.random.below(1000) : null;
      for (const block of list) block.listAttribute = unknown;
    }
  }

  lists() {
    const lists = [];
    this.blocks.forEach((block, index) => {
      if (block.kind !== "item") return;
      if (this.blocks[index - 1]?.kind !== "item") lists.push([]);
      lists.at(-1).push(block);
    });
    return lists;
  }

  // Encoding

  idOf(block) {
    const type = block.kind === "heading" ? "heading" : "paragraph";
    return block.stored?.type === type && block.stored.id ? block.stored.id : `made${block.serial}`;
  }

  /** The page as the server has it, or as the native editor sends it. */
  document({ isNative }) {
    const content = [];
    let list = null;
    for (const block of this.blocks) {
      const isHeading = block.kind === "heading";
      const id = isNative ? this.idOf(block) : block.stored?.id;
      const node = {
        type: isHeading ? "heading" : "paragraph",
        attrs: { ...(id && { id }), indent: 0, ...(isHeading && { level: 2 }) },
        content: encodedText(block.characters, isNative)
      };
      if (block.kind !== "item") {
        list = null;
        content.push(node);
        continue;
      }
      if (!list) {
        list = { type: "bulletList", attrs: {}, content: [] };
        if (!isNative && block.listAttribute !== null) list.attrs.unknown = block.listAttribute;
        content.push(list);
      }
      list.content.push({ type: "listItem", content: [node] });
    }
    return { type: "doc", content };
  }

  // Edits. Each returns what the native editor tells the runtime about it.

  edit() {
    const before = this.blocks.map((block) => ({ ...block, characters: [...block.characters] }));
    const previousIDs = this.blocks.map((block) => this.idOf(block));

    const name = this.random.pick([
      "type", "type", "type", "erase", "erase", "replace", "split", "split", "join", "move", "remove",
      "insertBlock", "format", "link", "changeKind", "replaceAll", "undo"
    ]);
    const details = this[`_${name}`]() ?? {};
    this.previous = before;
    return {
      name,
      before,
      details: details.caret ? details : { previousTextBlockIDs: previousIDs, ...details },
      isExact: name !== "replaceAll" && name !== "undo"
    };
  }

  /** The runtime refused the edit, so the editor shows the page as it was. */
  revert(before) {
    this.blocks = before;
    this.previous = null;
  }

  /** Opens the page again: the editor then has the IDs the edits before this gave out. */
  reopen() {
    for (const block of this.blocks) {
      block.stored = { type: block.kind === "heading" ? "heading" : "paragraph", id: this.idOf(block) };
    }
    this.previous = null;
  }

  _type() {
    const block = this.random.pick(this.blocks);
    return this.#replaceRange(block, this.random.below(block.characters.length + 1), 0, this.random.pick(vocabulary));
  }

  _erase() {
    const block = this.random.pick(this.blocks);
    const start = this.random.below(block.characters.length + 1);
    return this.#replaceRange(block, start, this.random.below(Math.min(block.characters.length - start, 5) + 1), "");
  }

  _replace() {
    const block = this.random.pick(this.blocks);
    const start = this.random.below(block.characters.length + 1);
    const count = this.random.below(Math.min(block.characters.length - start, 5) + 1);
    return this.#replaceRange(block, start, count, this.random.pick(vocabulary) + this.random.pick(vocabulary));
  }

  #replaceRange(block, start, count, value) {
    const inserted = this.#replacement(block.characters, start, count, value);
    block.characters = block.characters.toSpliced(start, count, ...inserted);
    const offset = block.characters.slice(0, start + inserted.length)
      .reduce((length, character) => length + (character.value?.length ?? 1), 0);
    return { caret: { textBlockID: this.idOf(block), offset } };
  }

  #replacement(characters, start, count, value) {
    const removed = characters.slice(start, start + count);
    // New text takes the visible formatting of what it replaces or follows, as in the text view.
    const neighbour = [removed[0], characters[start - 1], characters[start + count]]
      .find((character) => character && !character.atom);
    const link = neighbour?.link && !neighbour.link.href.startsWith("tel:") ? neighbour.link : null;
    // Replacing "C" with "Call" cannot be told from typing "all" after it, nor "l" with "all" from "a" before it.
    let same = 0;
    while (same < count && removed[same].value === [...value][same]) same += 1;
    let sameAtEnd = 0;
    while (same + sameAtEnd < count && removed.at(-1 - sameAtEnd).value === [...value].at(-1 - sameAtEnd)) sameAtEnd += 1;
    return [...value].map((character) => ({
      identity: this.#nextIdentity(),
      value: character,
      link: link && { href: link.href, target: null },
      isBold: neighbour?.isBold ?? false,
      // What the runtime may give it: the link it continues, replaces or stands inside of, and the
      // hidden link of an equal character it replaced, which nothing can tell from one that stayed.
      mayHave: [
        ...(link ? [link] : []),
        ...removed.filter((other) => other.value === character || (link && other.link?.href === link.href))
          .map((other) => other.link),
        ...surrounding(characters, start - 1 + same, start + count - sameAtEnd)
      ].filter(Boolean)
    }));
  }

  _split() {
    const index = this.random.below(this.blocks.length);
    const block = this.blocks[index];
    const start = this.random.below(block.characters.length + 1);
    const count = this.random.chance(0.3) ? this.random.below(Math.min(block.characters.length - start, 4) + 1) : 0;
    const continuation = this.#newBlock(block.kind);
    continuation.characters = block.characters.slice(start + count);
    block.characters = block.characters.slice(0, start);
    this.blocks.splice(index + 1, 0, continuation);
  }

  _join() {
    if (this.blocks.length < 2) return;
    const index = 1 + this.random.below(this.blocks.length - 1);
    const [block] = this.blocks.splice(index, 1);
    this.blocks[index - 1].characters.push(...block.characters);
  }

  _move() {
    const [block] = this.blocks.splice(this.random.below(this.blocks.length), 1);
    this.blocks.splice(this.random.below(this.blocks.length + 1), 0, block);
  }

  _remove() {
    if (this.blocks.length > 1) this.blocks.splice(this.random.below(this.blocks.length), 1);
  }

  _insertBlock() {
    const block = this.#newBlock(this.random.pick(["paragraph", "item"]));
    this.blocks.splice(this.random.below(this.blocks.length + 1), 0, block);
  }

  _format() {
    this.#changeRange((character) => { character.isBold = !character.isBold; });
  }

  /** Shows a new link, or removes the visible one. Links the editor cannot show stay hidden. */
  _link() {
    const link = this.random.chance(0.5) ? { href: "https://new.link", target: null } : null;
    this.#changeRange((character) => {
      if (link || !character.link?.href.startsWith("tel:")) character.link = link;
    });
  }

  #changeRange(change) {
    const block = this.random.pick(this.blocks);
    const start = this.random.below(block.characters.length + 1);
    const end = start + this.random.below(6);
    block.characters = block.characters.map((character, index) => {
      if (index < start || index >= end || character.atom) return character;
      const changed = { ...character };
      change(changed);
      return changed;
    });
  }

  _changeKind() {
    const block = this.random.pick(this.blocks);
    const id = this.idOf(block);
    block.kind = this.random.pick(["paragraph", "heading", "item"]);
    return { renamedTextBlockIDs: this.idOf(block) === id ? {} : { [this.idOf(block)]: id } };
  }

  _replaceAll() {
    const [word, replacement] = this.random.pick([["foo", "bar"], ["o", "0"], ["foo", ""], ["ll", "l"], ["bar", "foo foo"]]);
    for (const block of this.blocks) {
      const original = block.characters;
      block.characters = [];
      for (let index = 0; index < original.length;) {
        if ([...word].every((value, offset) => original[index + offset]?.value === value)) {
          block.characters.push(...this.#replacement(original, index, word.length, replacement));
          index += word.length;
        } else {
          block.characters.push(original[index]);
          index += 1;
        }
      }
    }
  }

  /** Goes back to the page before the last edit. */
  _undo() {
    if (!this.previous) return;
    const ids = new Map(this.blocks.map((block) => [block.serial, this.idOf(block)]));
    this.blocks = this.previous;
    return { renamedTextBlockIDs: Object.fromEntries(this.blocks
      .filter((block) => ids.has(block.serial) && ids.get(block.serial) !== this.idOf(block))
      .map((block) => [this.idOf(block), ids.get(block.serial)])) };
  }
}

/** Links that new text put between two characters is inside of. */
function surrounding(characters, left, right) {
  const between = characters.slice(Math.max(left, 0), right + 1);
  const [first] = between;
  if (left < 0 || right >= characters.length || !first.link) return [];
  return between.every((character) => character.link && sameLink(character.link, first.link)) ? [first.link] : [];
}

export function sameLink(left, right) {
  return (left?.href ?? null) === (right?.href ?? null) && (left?.title ?? null) === (right?.title ?? null);
}

function encodedText(characters, isNative) {
  const nodes = [];
  for (const character of characters) {
    if (character.atom) {
      const unknown = !isNative && character.unknown !== null ? { unknown: character.unknown } : {};
      nodes.push({ type: "status", attrs: { ...character.atom, ...unknown } });
      continue;
    }
    const marks = [];
    if (character.isBold) marks.push({ type: "bold" });
    const { link } = character;
    if (link && !isNative) marks.push({ type: "link", attrs: { ...link } });
    if (link && isNative && !link.href.startsWith("tel:")) marks.push({ type: "link", attrs: { href: link.href } });
    const last = nodes.at(-1);
    if (last?.type === "text" && JSON.stringify(last.marks ?? []) === JSON.stringify(marks)) {
      last.text += character.value;
    } else {
      nodes.push({ type: "text", text: character.value, ...(marks.length > 0 && { marks }) });
    }
  }
  return nodes;
}
