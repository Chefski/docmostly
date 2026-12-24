// Works out where each character of an edited text came from. Often one result has several possible
// histories: deleting either half of "foofoo" leaves "foo". Then every possible origin is reported,
// so that a caller can keep only what holds for all of them.
//
// A text is an array of numbers. An origin is one of
//   { from: [index, ...] }   the character was at one of these places in the old text
//   { from, inserted }       the same, or it is new
//   { from: [], inserted }   it is new
//   null                     unknown
// where `inserted` is { left, right, replaced }: the new text went somewhere between the old
// characters `left` and `right`, and took the place of `replaced` old ones starting after `left`.

/** Above this many pairs, comparing every word or character with every other takes too long. */
const maximumComparedPairs = 1_000_000;
/** Text with more possible origins than this, or further apart than this, is as good as unknown. */
const maximumCandidates = 64;
const maximumSearchedRange = 2_000;

/** `caret` is where the edit ended in `after`, if that is known. */
export function origins(before, after, caret = null) {
  if (isEqual(before, after)) return Array.from(after, (_, index) => ({ from: [index] }));
  const edit = editAtCaret(before, after, caret);
  if (!edit) return anyEditOrigins(before, after);
  return replacementOrigins(before.length, after.length, edit.start, before.length - edit.end);
}

/**
 * The range of `before` that was replaced to get `after`, and where its replacement ends there. Null
 * if the caret does not fit the change.
 *
 * The text behind the caret stayed, which tells the halves of "foofoo" apart when one is deleted.
 * So did what both texts share before and after the rest: the caret can also stand further on, for
 * example when an earlier word was corrected, and somebody else may be changing the text between.
 */
export function editAtCaret(before, after, caret) {
  if (caret === null) return null;
  const behind = after.length - caret;
  const limit = Math.min(caret, before.length - behind);
  if (limit < 0 || sharedSuffix(before, after, behind) < behind) return null;

  const start = sharedPrefix(before, after, limit);
  const suffix = sharedSuffix(before, after, behind + limit - start);
  return { start, end: before.length - suffix, newEnd: after.length - suffix };
}

/** The same for a list of blocks, each given as a number that is equal for blocks that look equal. */
export function itemOrigins(before, after) {
  if (isEqual(before, after)) return after.map((_, index) => ({ from: [index] }));
  if (before.length * after.length > maximumComparedPairs) return singleEditOrigins(before, after);

  const { candidates, skips } = commonSubsequence(before, after, after.map(() => 1));
  const places = placesOf(before);
  const newPlaces = placesOf(after);
  return candidates.map((from, index) => {
    if (from.length === 0 || skips[index]) return null;
    const copies = places.get(after[index]);
    if (copies.length === newPlaces.get(after[index]).length) return { from };
    return copies.length > maximumCandidates ? null : { from: copies };
  });
}

function placesOf(items) {
  const result = new Map();
  items.forEach((item, index) => {
    if (!result.has(item)) result.set(item, []);
    result.get(item).push(index);
  });
  return result;
}

/** Origins of a text that is `prefix` old characters, new text, then `suffix` old characters. */
export function replacementOrigins(beforeLength, afterLength, prefix, suffix) {
  const shift = beforeLength - afterLength;
  const right = beforeLength - suffix;
  const inserted = { left: prefix - 1, right, replaced: right - prefix };
  return Array.from({ length: afterLength }, (_, index) => {
    if (index < prefix) return { from: [index] };
    if (index >= afterLength - suffix) return { from: [index + shift] };
    return { from: [], inserted };
  });
}

// One edited range

function singleEditOrigins(before, after) {
  const shortest = Math.min(before.length, after.length);
  const prefix = sharedPrefix(before, after, shortest);
  const suffix = sharedSuffix(before, after, shortest);
  if (prefix + suffix < shortest) return replacementOrigins(before.length, after.length, prefix, suffix);

  // One stretch was added or removed, starting anywhere between these two places.
  const added = Math.max(after.length - before.length, 0);
  const first = shortest - suffix;
  const last = prefix;
  return added > 0
    ? additionOrigins(after.length, added, first, last)
    : removalOrigins(after.length, before.length - after.length, first, last);
}

function removalOrigins(length, removed, first, last) {
  return Array.from({ length }, (_, index) => {
    if (index < first) return { from: [index] };
    return { from: index < last ? [index, index + removed] : [index + removed] };
  });
}

function additionOrigins(length, added, first, last) {
  return Array.from({ length }, (_, index) => {
    const from = [];
    if (index < last) from.push(index);
    if (index - added >= first) from.push(index - added);

    const earliest = Math.max(first, index - added + 1);
    const latest = Math.min(last, index);
    if (earliest > latest) return { from };
    return { from, inserted: { left: earliest - 1, right: latest, replaced: 0 } };
  });
}

// Any number of edits

function anyEditOrigins(before, after) {
  return embeddedOrigins(before, after) ?? rewrittenOrigins(before, after);
}

/** Origins of a text that was only added to or only removed from, in any number of places. */
function embeddedOrigins(before, after) {
  if (after.length <= before.length) {
    const positions = embeddings(after, before);
    return positions && after.map((value, index) =>
      originAmong(before, value, positions.first[index], positions.last[index]));
  }

  const positions = embeddings(before, after);
  if (!positions) return null;
  // How many old characters must, and how many can, stand before each new one or be the new one.
  let certain = 0;
  let certainOrSame = 0;
  let possible = 0;
  let possibleOrSame = 0;
  return after.map((value, index) => {
    while (positions.last[certain] < index) certain += 1;
    while (positions.last[certainOrSame] <= index) certainOrSame += 1;
    while (positions.first[possible] < index) possible += 1;
    while (positions.first[possibleOrSame] <= index) possibleOrSame += 1;

    const origin = originAmong(before, value, certain, possibleOrSame - 1);
    if (!origin || certainOrSame > possible) return origin;
    return { ...origin, inserted: { left: certainOrSame - 1, right: possible, replaced: 0 } };
  });
}

/** The first and last place each item of `part` can have in `whole`, or null if it does not fit. */
function embeddings(part, whole) {
  const first = [];
  for (let index = 0; index < whole.length && first.length < part.length; index += 1) {
    if (whole[index] === part[first.length]) first.push(index);
  }
  if (first.length < part.length) return null;

  const last = new Array(part.length);
  let remaining = part.length;
  for (let index = whole.length - 1; remaining > 0; index -= 1) {
    if (whole[index] !== part[remaining - 1]) continue;
    remaining -= 1;
    last[remaining] = index;
  }
  return { first, last };
}

function originAmong(before, value, first, last) {
  if (last - first > maximumSearchedRange) return null;
  const from = [];
  for (let index = first; index <= last; index += 1) {
    if (before[index] === value) from.push(index);
  }
  return { from };
}

/** Finds the words that must have stayed, then looks at the characters between them. */
function rewrittenOrigins(before, after) {
  const beforeWords = words(before);
  const afterWords = words(after);
  if (beforeWords.length * afterWords.length > maximumComparedPairs) return singleEditOrigins(before, after);

  const { candidates, skips } = commonSubsequence(
    beforeWords.map((word) => word.key),
    afterWords.map((word) => word.key),
    afterWords.map((word) => word.end - word.start)
  );
  const kept = [];
  afterWords.forEach((word, index) => {
    if (candidates[index].length !== 1 || skips[index]) return;
    const source = beforeWords[candidates[index][0]];
    const last = kept.at(-1);
    if (last && last.end === source.start && last.newEnd === word.start) {
      last.end = source.end;
      last.newEnd = word.end;
    } else {
      kept.push({ start: source.start, end: source.end, newStart: word.start, newEnd: word.end });
    }
  });

  const texts = [searchable(before), searchable(after)];
  const result = [];
  let beforeStart = 0;
  let afterStart = 0;
  for (const { start, end, newStart, newEnd } of kept) {
    addStretch(result, before.slice(beforeStart, start), after.slice(afterStart, newStart), beforeStart);
    const starts = possibleStarts(texts, start, end);
    for (let offset = 0; offset < end - start; offset += 1) {
      result.push(starts && { from: starts.map((position) => position + offset) });
    }
    beforeStart = end;
    afterStart = newEnd;
  }
  addStretch(result, before.slice(beforeStart), after.slice(afterStart), beforeStart);
  return result;
}

/**
 * Where a kept stretch of the old text may have been. As many copies before as after means that all
 * of them stayed. Otherwise it could be any copy.
 */
function possibleStarts([before, after], start, end) {
  const stretch = before.text.slice(before.offsets[start], before.offsets[end]);
  const starts = occurrences(before.text, stretch);
  if (starts.length === occurrences(after.text, stretch).length) return [start];
  if (starts.length > maximumCandidates) return null;
  return starts.map((offset) => before.offsets.indexOf(offset));
}

function occurrences(text, part) {
  const result = [];
  for (let offset = text.indexOf(part); offset >= 0; offset = text.indexOf(part, offset + 1)) result.push(offset);
  return result;
}

/** The text as a string, with inline nodes as private characters. */
function searchable(points) {
  const offsets = [0];
  let text = "";
  for (const point of points) {
    text += String.fromCodePoint(point > 0x10ffff ? 0xf0000 + (point - 0x110000) % 0xfffe : point);
    offsets.push(text.length);
  }
  return { text, offsets };
}

function addStretch(result, before, after, shift) {
  // Characters inserted together share one description, which callers rely on to look it up once.
  const moved = new Map();
  const movedInserted = (inserted) => {
    if (!moved.has(inserted)) {
      const { left, right, replaced } = inserted;
      moved.set(inserted, { left: left + shift, right: right + shift, replaced });
    }
    return moved.get(inserted);
  };
  for (const origin of stretchOrigins(before, after)) {
    result.push(origin && {
      from: origin.from.map((position) => position + shift),
      ...(origin.inserted && { inserted: movedInserted(origin.inserted) })
    });
  }
}

/** Origins of a stretch in which no word is certain to have stayed. */
function stretchOrigins(before, after) {
  if (before.length === 0 || after.length === 0) return replacementOrigins(before.length, after.length, 0, 0);
  const embedded = embeddedOrigins(before, after);
  if (embedded) return embedded;
  if (before.length * after.length > maximumComparedPairs) return after.map(() => null);

  // Letters that new and old text happen to share do not make them the same text. Only the ends of
  // a rewritten stretch count, and only where nothing else in it could be meant.
  const { candidates, skips } = commonSubsequence(before, after, after.map(() => 1));
  const shortest = Math.min(before.length, after.length);
  const prefix = sharedPrefix(before, after, shortest);
  const suffix = sharedSuffix(before, after, shortest - prefix);
  return replacementOrigins(before.length, after.length, prefix, suffix).map((origin, index) => {
    if (origin.inserted) return origin;
    const isCertain = candidates[index].length === 1 && !skips[index] && candidates[index][0] === origin.from[0];
    return isCertain ? origin : null;
  });
}

/**
 * Matches two lists in order with as much weight as possible, in every way that reaches the most.
 * `candidates` are the old items a new one is matched with in some of them, and `skips` says whether
 * some leave it out.
 */
function commonSubsequence(before, after, weights) {
  const width = after.length + 1;
  const ending = new Float64Array((before.length + 1) * width);
  const starting = new Float64Array((before.length + 1) * width);
  for (let left = 0; left < before.length; left += 1) {
    for (let right = 0; right < after.length; right += 1) {
      const cell = (left + 1) * width + right + 1;
      const matched = before[left] === after[right] ? ending[cell - width - 1] + weights[right] : 0;
      ending[cell] = Math.max(ending[cell - width], ending[cell - 1], matched);
    }
  }
  for (let left = before.length - 1; left >= 0; left -= 1) {
    for (let right = after.length - 1; right >= 0; right -= 1) {
      const cell = left * width + right;
      const matched = before[left] === after[right] ? starting[cell + width + 1] + weights[right] : 0;
      starting[cell] = Math.max(starting[cell + width], starting[cell + 1], matched);
    }
  }

  const best = starting[0];
  const candidates = [];
  const skips = [];
  for (let right = 0; right < after.length; right += 1) {
    const from = [];
    let isSkipped = false;
    for (let left = 0; left <= before.length; left += 1) {
      const cell = left * width + right;
      isSkipped ||= ending[cell] + starting[cell + 1] === best;
      if (left < before.length && before[left] === after[right] &&
        ending[cell] + weights[right] + starting[cell + width + 1] === best) from.push(left);
    }
    candidates.push(from);
    skips.push(isSkipped);
  }
  return { candidates, skips };
}

function words(text) {
  const result = [];
  let start = 0;
  for (let index = 1; index <= text.length; index += 1) {
    if (index < text.length && isWordCharacter(text[index - 1]) && isWordCharacter(text[index])) continue;
    result.push({ start, end: index, key: text.slice(start, index).join() });
    start = index;
  }
  return text.length === 0 ? [] : result;
}

/**
 * Letters and digits. Everything else stands alone, as do characters of scripts that put no spaces
 * between words, because a whole line would count as one word otherwise.
 */
function isWordCharacter(value) {
  if (value < 128) return (value >= 48 && value <= 57) || (value >= 65 && value <= 90) || (value >= 97 && value <= 122);
  if (value > 0x10ffff) return false;
  const character = String.fromCodePoint(value);
  return /[\p{L}\p{M}\p{N}]/u.test(character) &&
    !/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}\p{Script=Lao}\p{Script=Khmer}\p{Script=Myanmar}]/u.test(character);
}

function isEqual(left, right) {
  return left.length === right.length && sharedPrefix(left, right, left.length) === left.length;
}

function sharedPrefix(left, right, limit) {
  let length = 0;
  while (length < limit && left[length] === right[length]) length += 1;
  return length;
}

function sharedSuffix(left, right, limit) {
  let length = 0;
  while (length < limit && left[left.length - length - 1] === right[right.length - length - 1]) length += 1;
  return length;
}
