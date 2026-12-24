import * as Y from "yjs";
import { Fragment, Mark } from "@tiptap/pm/model";
import { schema } from "./schema.js";

// y-prosemirror's own mapping builder deletes whatever the schema cannot build from the shared
// document. This one never writes to it: content that breaks a content rule is mapped as it is,
// undeclared attributes stay on the mapped node or mark, and unknown nodes and marks throw.

const hashedMarkName = /(.*)(--[a-zA-Z0-9+/=]{8})$/;

export class UnsupportedContentError extends Error {
  constructor(names) {
    super(`The shared document contains unsupported content: ${names.join(", ")}`);
    this.name = "DocmostlyUnsupportedContentError";
    this.unsupportedContent = names;
  }
}

/** `elements` are the elements mapped before that did not change since. See ElementMappings. */
export function strictMappingFor(fragment, elements = new WeakMap()) {
  const meta = { elements, isOMark: new Map() };
  const children = mappedChildren(fragment, meta);
  return {
    mapping: new Mapping(elements),
    isOMark: meta.isOMark,
    doc: schema.topNodeType.create(null, Fragment.fromArray(children))
  };
}

/**
 * The nodes that the elements of a shared document map to, kept until the element changes. Reading
 * a whole page again for every letter typed would take most of the time an edit needs.
 */
export class ElementMappings {
  constructor(ydoc) {
    this.elements = new WeakMap();
    this.isChanging = false;
    ydoc.on("beforeTransaction", () => { this.isChanging = true; });
    ydoc.on("afterTransaction", ({ changed }) => {
      this.isChanging = false;
      for (const type of changed.keys()) {
        for (let element = type; element; element = element.parent) this.elements.delete(element);
      }
    });
  }

  mappingFor(fragment) {
    // What changed is only known once a transaction ends.
    return this.isChanging ? strictMappingFor(fragment) : strictMappingFor(fragment, this.elements);
  }
}

/** The mapping y-prosemirror asks for. What it writes to it stays out of the kept elements. */
class Mapping {
  constructor(elements) {
    this.elements = elements;
    this.written = new Map();
  }

  get(type) {
    return this.written.has(type) ? this.written.get(type) : this.elements.get(type)?.node;
  }

  set(type, node) {
    this.written.set(type, node);
  }

  delete(type) {
    this.written.set(type, undefined);
  }

  /** Whether the element had exactly this node when the mapping was made. */
  isOriginal(type, node) {
    return this.elements.get(type)?.node === node;
  }
}

export function nodeFromNativeJSON(document) {
  const names = unsupportedContent(document);
  if (names.length > 0) throw new UnsupportedContentError(names);

  const node = schema.nodeFromJSON(document);
  copyUndeclaredAttributes(node, document);
  return node;
}

/** Names of the nodes and marks in ProseMirror JSON that the schema does not know. */
export function unsupportedContent(document) {
  const names = new Set();
  const visit = (node, isRoot) => {
    if (!isKnownNodeName(node.type) && !(isRoot && node.type === "doc") && node.type !== "text") {
      names.add(String(node.type));
    }
    if (node.type === "text" && typeof node.text !== "string") names.add("text");
    for (const mark of node.marks ?? []) {
      if (!schema.marks[mark.type]) names.add(String(mark.type));
    }
    for (const child of node.content ?? []) visit(child, false);
  };
  visit(document, true);
  return [...names].sort();
}

function isKnownNodeName(name) {
  const type = schema.nodes[name];
  return Boolean(type) && !type.isText && type !== schema.topNodeType;
}

function mappedChildren(parent, meta) {
  return parent.toArray().flatMap((child) => {
    if (child instanceof Y.XmlElement) return [mappedElement(child, meta)];
    if (child instanceof Y.XmlText) return mappedText(child, meta);
    throw new UnsupportedContentError([child?.constructor?.name ?? "content"]);
  });
}

function mappedElement(element, meta) {
  let mapped = meta.elements.get(element);
  if (!mapped) {
    const isOMark = new Map();
    mapped = { node: nodeFromElement(element, { ...meta, isOMark }), overlappingMarks: [...isOMark.keys()] };
    meta.elements.set(element, mapped);
  }
  for (const type of mapped.overlappingMarks) meta.isOMark.set(type, true);
  return mapped.node;
}

function nodeFromElement(element, meta) {
  if (!isKnownNodeName(element.nodeName)) throw new UnsupportedContentError([element.nodeName]);

  const type = schema.nodes[element.nodeName];
  const attributes = element.getAttributes();
  const node = type.create(attributes, mappedChildren(element, meta));
  assignUndeclaredAttributes(node.attrs, attributes);
  return node;
}

/** The text nodes of a shared text, with every mark and attribute it has. */
export function mappedText(text, meta) {
  return text.toDelta().map((run) => {
    if (typeof run.insert !== "string") throw new UnsupportedContentError(["embedded content"]);
    return schema.text(run.insert, mappedMarks(run.attributes, meta));
  });
}

function mappedMarks(attributes, meta) {
  return Object.keys(attributes ?? {}).map((key) => {
    const name = hashedMarkName.exec(key)?.[1] ?? key;
    if (!schema.marks[name]) throw new UnsupportedContentError([name]);

    // The document stores this mark in y-prosemirror's overlapping form. Writing it back in the
    // plain form would keep only one of several marks on the same text.
    if (name !== key) meta.isOMark.set(schema.marks[name], true);
    return markWithAttributes(schema.marks[name], attributes[key]);
  });
}

function markWithAttributes(type, attributes) {
  const mark = type.create(attributes ?? {});
  assignUndeclaredAttributes(mark.attrs, attributes);
  return mark;
}

function copyUndeclaredAttributes(node, json) {
  if (node.isText) {
    if (json.marks?.some((mark) => hasUndeclaredAttributes(schema.marks[mark.type], mark.attrs))) {
      node.marks = Mark.setFrom(
        json.marks.map((mark) => markWithAttributes(schema.marks[mark.type], mark.attrs))
      );
    }
    return;
  }

  if (hasUndeclaredAttributes(node.type, json.attrs)) assignUndeclaredAttributes(node.attrs, json.attrs);
  for (let index = 0; index < node.childCount; index += 1) {
    copyUndeclaredAttributes(node.child(index), json.content[index]);
  }
}

function hasUndeclaredAttributes(type, attributes) {
  for (const key in attributes) {
    if (!(key in type.attrs) && attributes[key] !== null) return true;
  }
  return false;
}

function assignUndeclaredAttributes(target, attributes) {
  for (const key in attributes) {
    if (!(key in target) && attributes[key] !== null && attributes[key] !== undefined) {
      target[key] = attributes[key];
    }
  }
}
