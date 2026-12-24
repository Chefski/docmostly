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
  return false;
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
