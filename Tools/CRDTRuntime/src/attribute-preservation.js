import { matchByOrder } from "./block-matching.js";
import { assignMissingAttributes, refuseIfUndeclared } from "./mark-preservation.js";
import { nativeAttributes, nativeLook, undeclaredAttributes } from "./text-block.js";

// Gives block nodes back the attributes the native editor dropped. The text blocks inside a list or
// table show which one it is. When an attribute could belong to several nodes the edit is refused.

export function preserveBlockAttributes(current, next, textBlocks) {
  if (!hasUndeclaredBlockAttributes(current)) return;

  const origins = new Map();
  for (const block of textBlocks) {
    if (block.partner) origins.set(block.node, block.partner.node);
  }
  assignMissingAttributes(current, next);
  matchChildren([current], [next], origins);
}

function hasUndeclaredBlockAttributes(node) {
  if (!node.isInline && undeclaredAttributes(node).length > 0) return true;
  if (node.isTextblock) return false;
  for (let index = 0; index < node.childCount; index += 1) {
    if (hasUndeclaredBlockAttributes(node.child(index))) return true;
  }
  return false;
}

/** Matches the children of nodes that are known to belong together. */
function matchChildren(currentParents, nextParents, origins) {
  const before = childrenOf(currentParents);
  const after = childrenOf(nextParents);
  if (before.length === 0 || after.length === 0) return;

  const groups = groupByText(before, after, origins);
  for (const group of groups) {
    assignWithinGroup(group);
    matchChildren(group.before.map((item) => item.node), group.after.map((item) => item.node), origins);
  }

  matchWithoutText(before, after, origins);
}

function childrenOf(parents) {
  return parents.flatMap((parent) => {
    const items = [];
    if (!parent.isTextblock) parent.forEach((node) => items.push({ node, partner: null, group: null }));
    return items;
  });
}

/** Groups the old and new nodes that share text blocks, and counts them for those of the same type. */
function groupByText(before, after, origins) {
  const ownerOf = new Map();
  for (const item of before) forEachTextBlock(item.node, (block) => ownerOf.set(block, item));

  const groups = new Set();
  for (const item of after) {
    forEachTextBlock(item.node, (block) => {
      const source = ownerOf.get(origins.get(block));
      if (!source) return;
      const group = mergedGroup(groups, source, item);
      if (source.node.type !== item.node.type) return;
      const shared = group.shared.get(source) ?? new Map();
      shared.set(item, (shared.get(item) ?? 0) + 1);
      group.shared.set(source, shared);
    });
  }
  return groups;
}

function mergedGroup(groups, source, item) {
  if (source.group && source.group === item.group) return source.group;

  const parts = [source.group ?? newGroup([source], []), item.group ?? newGroup([], [item])]
    .sort((left, right) => size(right) - size(left));
  const [group, other] = parts;
  for (const member of other.before) group.before.push(member);
  for (const member of other.after) group.after.push(member);
  for (const [key, value] of other.shared) group.shared.set(key, value);
  for (const member of [...other.before, ...other.after, source, item]) member.group = group;
  groups.delete(other);
  groups.add(group);
  return group;
}

function newGroup(before, after) {
  return { before, after, shared: new Map() };
}

function size(group) {
  return group.before.length + group.after.length;
}

function assignWithinGroup(group) {
  const bestAfter = new Map(group.before.map((item) => [item, most(group.shared.get(item))]));
  const sharedByAfter = new Map(group.after.map((item) => [item, new Map()]));
  for (const [source, shared] of group.shared) {
    for (const [item, count] of shared) sharedByAfter.get(item).set(source, count);
  }

  const owners = new Map();
  for (const item of group.after) {
    const source = most(sharedByAfter.get(item));
    // Splitting a list leaves two that both come from the first. Each keeps its attributes.
    if (source && (bestAfter.get(source) === item || sharedByAfter.get(item).size === 1)) {
      owners.set(item, source);
      assignMissingAttributes(source.node, item.node);
    }
  }

  // The others were joined to a node, or cannot be told apart.
  const assigned = new Set(owners.values());
  refuseIfUndeclared([...group.shared.keys()].filter((source) => !assigned.has(source)).map((source) => source.node));
}

/** The key with the highest count, or null if two share it. */
function most(counts) {
  let best = null;
  let highest = 0;
  for (const [key, count] of counts ?? []) {
    if (count > highest) [best, highest] = [key, count];
    else if (count === highest) best = null;
  }
  return best;
}

/** Images, empty cells and other nodes that no text block identifies. */
function matchWithoutText(before, after, origins) {
  const beforeKeys = before.map((item, index) => item.group ? `text ${index}` : key(item.node));
  const groupPosition = new Map();
  before.forEach((item, index) => {
    if (item.group && !groupPosition.has(item.group)) groupPosition.set(item.group, index);
  });
  const usedGroups = new Set();
  const afterKeys = after.map((item, index) => {
    if (!item.group) return key(item.node);
    if (usedGroups.has(item.group)) return `new ${index}`;
    usedGroups.add(item.group);
    return `text ${groupPosition.get(item.group)}`;
  });

  matchByOrder(before, after, {
    beforeKeys,
    afterKeys,
    isTaken: (item) => Boolean(item.group || item.partner),
    canPair: (source, item) => source.node.type === item.node.type &&
      (source.node.attrs.id ?? null) === (item.node.attrs.id ?? source.node.attrs.id ?? null),
    pair: (source, item) => {
      source.partner = item;
      item.partner = source;
      assignMissingAttributes(source.node, item.node);
      matchChildren([source.node], [item.node], origins);
    },
    chooseFrom: (sources, item) => {
      const values = new Set(sources.map((source) => JSON.stringify(attributesInside(source.node))));
      if (values.size > 1) refuseIfUndeclared(sources.map((source) => source.node));
      assignMissingAttributes(sources[0].node, item.node);
      matchChildren([sources[0].node], [item.node], origins);
      for (const source of sources) source.partner = item;
      item.partner = sources[0];
    }
  });

  for (const type of new Set(before.map((item) => item.node.type))) {
    const isLeft = (item) => !item.group && !item.partner && item.node.type === type;
    if (after.some(isLeft)) refuseIfUndeclared(before.filter(isLeft).map((item) => item.node));
  }
}

function key(node) {
  const id = node.isTextblock ? null : node.attrs.id ?? null;
  return id !== null ? `${node.type.name} ${id}` :
    JSON.stringify([node.type.name, nativeAttributes(node), nativeLook(node)]);
}

function attributesInside(node) {
  const result = [undeclaredAttributes(node).sort().map((name) => [name, node.attrs[name]])];
  node.forEach((child) => result.push(attributesInside(child)));
  return result;
}

function forEachTextBlock(node, action) {
  if (node.isTextblock) {
    action(node);
    return;
  }
  node.descendants((child) => {
    if (child.isTextblock) action(child);
    return !child.isTextblock;
  });
}
