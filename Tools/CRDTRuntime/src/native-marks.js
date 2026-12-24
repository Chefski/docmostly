// What the native editor does to marks: it drops some completely, and some attributes of others.

/** Mark attributes the native editor reads and writes. It drops every other one. */
const nativeMarkAttributes = {
  link: ["href", "internal"],
  highlight: ["color", "colorName"],
  textStyle: ["color"],
  comment: ["commentId", "resolved"]
};

/** Marks the native editor drops, or sends back without some of their attributes. */
export function isDroppedMark(mark) {
  return isInvisibleMark(mark) || Object.keys(mark.attrs).some((key) => isDroppedMarkAttribute(mark, key));
}

/** Marks the native editor cannot show, such as a tel: link, so their absence is not an edit. */
export function isInvisibleMark(mark) {
  if (mark.type.name === "link") {
    return !/^(https?:|mailto:|\/|#)/i.test(String(mark.attrs.href ?? ""));
  }
  if (mark.type.name === "highlight") {
    return typeof mark.attrs.color !== "string" && typeof mark.attrs.colorName !== "string";
  }
  if (mark.type.name === "textStyle") return typeof mark.attrs.color !== "string";
  return false;
}

/**
 * What stays of a mark when the user removes all of it that the native editor shows. A text style
 * holds unrelated properties: without its colour, the font is still there. Other marks go completely.
 */
export function invisiblePart(mark) {
  if (isInvisibleMark(mark)) return mark;
  if (mark.type.name !== "textStyle" || !isDroppedMark(mark)) return null;
  return withInvisiblePart(mark.type.create(), mark);
}

/** A text style with the properties of another one that the native editor drops. Other marks stay as they are. */
export function withInvisiblePart(mark, source) {
  if (mark.type.name !== "textStyle" || source.type !== mark.type) return mark;
  const missing = Object.keys(source.attrs)
    .filter((key) => isDroppedMarkAttribute(source, key) && (mark.attrs[key] ?? null) === null);
  if (missing.length === 0) return mark;

  // Without attributes, create returns an instance that everyone shares.
  const result = mark.type.create(mark.attrs);
  Object.assign(result.attrs, mark.attrs);
  for (const key of missing) result.attrs[key] = source.attrs[key];
  return result;
}

/** Equal for marks that the native editor cannot tell apart. */
export function nativeMarkKey(mark) {
  const attributes = Object.keys(mark.attrs)
    .filter((key) => (mark.attrs[key] ?? null) !== null && !isDroppedMarkAttribute(mark, key))
    .sort()
    .map((key) => [key, mark.attrs[key]]);
  return JSON.stringify([mark.type.name, attributes]);
}

function isDroppedMarkAttribute(mark, key) {
  const value = mark.attrs[key];
  if (value === null || value === undefined) return false;
  if (mark.type.name === "link" && key === "internal") return value === false;
  return !(nativeMarkAttributes[mark.type.name] ?? []).includes(key);
}
