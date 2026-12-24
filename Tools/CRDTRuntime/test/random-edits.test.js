import assert from "node:assert/strict";
import test from "node:test";
import { RandomPage, randomSource, sameLink } from "../test-support/random-page.js";
import { assertSynchronized, edit, openedFromJSON } from "../test-support/page.js";

// Set RANDOM_EDITS_SEED to repeat one failing page, or RANDOM_EDITS_PAGES to try more of them.
const firstSeed = Number(process.env.RANDOM_EDITS_SEED ?? 20261223);
const pageCount = Number(process.env.RANDOM_EDITS_PAGES ?? (process.env.RANDOM_EDITS_SEED ? 1 : 400));
const editsPerPage = 12;

for (const [name, hasUnknownAttributes] of [["hidden marks", false], ["hidden marks and unknown attributes", true]]) {
  test(`random edits never move or lose what the editor cannot show: ${name}`, () => {
    const totals = { edits: 0, refused: {}, kept: 0, dropped: 0 };
    for (let seed = firstSeed; seed < firstSeed + pageCount; seed += 1) {
      const log = [];
      try {
        editRandomPage(randomSource(seed), hasUnknownAttributes, totals, log);
      } catch (error) {
        throw new Error(`Failed with RANDOM_EDITS_SEED=${seed} after: ${log.join(", ")}`, { cause: error });
      }
    }

    if (!hasUnknownAttributes) assert.deepEqual(totals.refused, {});
    if (process.env.RANDOM_EDITS_STATISTICS) console.log(name, totals);
    // Dropping every mark would never be wrong either, so check that most of the unclear ones stay.
    assert.ok(totals.dropped * 20 < totals.kept, JSON.stringify(totals));
  });
}

function editRandomPage(random, hasUnknownAttributes, totals, log) {
  const page = new RandomPage(random, { hasUnknownAttributes, hasIDs: random.chance(0.7) });
  const { document, server } = openedFromJSON(page.document({ isNative: false }));

  for (let count = 0; count < editsPerPage; count += 1) {
    if (random.chance(0.15)) page.reopen();
    const old = {
      characters: new Map(page.blocks.flatMap((block) => block.characters.map((character) => [character.identity, { ...character }]))),
      lists: new Map(page.lists().flatMap((list) => list.map((block) => [block.serial, block.listAttribute])))
    };
    const change = page.edit();
    log.push(change.name);
    totals.edits += 1;

    const stateBefore = document.encodeStateAsUpdate("AA==");
    try {
      edit(document, page.document({ isNative: true }), change.details);
    } catch (error) {
      if (error.name !== "DocmostlyUnsupportedContentError") throw error;
      assert.equal(document.encodeStateAsUpdate("AA=="), stateBefore);
      totals.refused[change.name] = (totals.refused[change.name] ?? 0) + 1;
      page.revert(change.before);
      continue;
    }
    compare(page, document.currentSnapshot().document, old, change, totals);
  }
  assertSynchronized(document, server, document.currentSnapshot().document.content);
}

/** Checks the page against its true history, then takes over what the runtime kept. */
function compare(page, document, old, { name, isExact }, totals) {
  const nodes = document.content.flatMap((node) => node.type !== "bulletList" ? [{ node }] :
    node.content.map((item) => ({ node: item.content[0], list: node })));
  assert.equal(nodes.length, page.blocks.length);

  page.blocks.forEach((block, index) => {
    const actual = charactersOf(nodes[index].node);
    assert.equal(actual.map(describe).join(""), block.characters.map(describe).join(""));
    block.characters = block.characters.map((character, position) => {
      const before = old.characters.get(character.identity);
      const found = actual[position];
      const where = `${name}: "${describe(character)}" at ${position} of block ${index}`;
      if (character.atom) {
        assert.equal(found.unknown, before?.unknown ?? null, where);
        return { ...character, unknown: found.unknown };
      }
      assert.equal(found.isBold, character.isBold, `${where}: bold`);

      const shown = character.link && !character.link.href.startsWith("tel:") ? { href: character.link.href } : null;
      if (before) {
        const isSameLink = shown ? before.link?.href === shown.href : before.link?.href.startsWith("tel:");
        const expected = isSameLink ? before.link : shown;
        const isKept = sameLink(found.link, expected);
        if (!sameLink(expected, shown)) totals[isKept ? "kept" : "dropped"] += 1;
        if (isExact || !sameLink(found.link, shown)) {
          assert.ok(isKept, `${where} has ${JSON.stringify(found.link)}, not ${JSON.stringify(expected)}`);
        }
      } else if (!sameLink(found.link, shown) && name !== "undo") {
        assert.ok(
          character.mayHave.some((link) => sameLink(link, found.link)),
          `${where} is new but has ${JSON.stringify(found.link)}`
        );
      }
      return { ...character, link: found.link, mayHave: [] };
    });
  });

  page.lists().forEach((list) => {
    const actual = nodes[page.blocks.indexOf(list[0])].list.attrs?.unknown ?? null;
    const origins = new Set(list.filter((block) => old.lists.has(block.serial)).map((block) => old.lists.get(block.serial)));
    if (origins.size === 1) assert.equal(actual, [...origins][0], `${name}: list attribute`);
    if (actual !== null && name !== "undo") assert.ok(origins.has(actual), `${name}: list gained an attribute`);
    for (const block of list) block.listAttribute = actual;
  });
}

function charactersOf(textBlock) {
  return (textBlock.content ?? []).flatMap((node) => {
    if (node.type === "status") {
      return [{ atom: { text: node.attrs.text, color: node.attrs.color }, unknown: node.attrs.unknown ?? null }];
    }
    const link = node.marks?.find((mark) => mark.type === "link")?.attrs ?? null;
    const isBold = node.marks?.some((mark) => mark.type === "bold") ?? false;
    return [...node.text].map((value) => ({ value, link, isBold }));
  });
}

function describe(character) {
  return character.atom ? `[${character.atom.text}]` : character.value;
}
