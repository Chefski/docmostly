import { Schema } from "@tiptap/pm/model";

// Adding a node, or a node attribute whose default is null, leaves existing update bytes alone.
// Mark attributes are different: y-prosemirror writes every declared one, nulls included, so
// declaring another changes the bytes of each mark written. Undeclared attributes such as the
// link mark's "internal" are carried by strict-mapping.js instead.
export const schema = new Schema({
  nodes: {
    doc: { content: "block+" },
    text: { group: "inline" },
    paragraph: textBlockAttrs(),
    heading: textBlockAttrs({ level: { default: 1 } }),
    blockquote: { group: "block", content: "block+" },
    codeBlock: {
      group: "block",
      content: "text*",
      marks: "",
      attrs: { language: { default: null } }
    },
    hardBreak: { inline: true, group: "inline", selectable: false },
    bulletList: { group: "block", content: "listItem+" },
    orderedList: {
      group: "block",
      content: "listItem+",
      attrs: { start: { default: 1 } }
    },
    listItem: { content: "paragraph block*" },
    taskList: { group: "block", content: "taskItem+" },
    taskItem: {
      content: "paragraph block*",
      attrs: { checked: { default: false } }
    },
    horizontalRule: { group: "block" },
    table: { group: "block", content: "tableRow+" },
    tableRow: { content: "(tableCell | tableHeader)+" },
    tableCell: {
      content: "block+",
      attrs: cellAttrs()
    },
    tableHeader: {
      content: "block+",
      attrs: cellAttrs()
    },
    callout: {
      group: "block",
      content: "block*",
      attrs: {
        type: { default: "info" },
        icon: { default: null }
      }
    },
    details: {
      group: "block",
      content: "detailsSummary detailsContent",
      attrs: { open: { default: false } }
    },
    detailsSummary: { content: "inline*" },
    detailsContent: { content: "block*" },
    columns: {
      group: "block",
      content: "column+",
      attrs: {
        layout: { default: "two_equal" },
        widthMode: { default: "normal" }
      }
    },
    column: {
      content: "block+",
      attrs: { width: { default: null } }
    },
    image: mediaNodeAttrs(),
    video: mediaNodeAttrs(),
    audio: mediaNodeAttrs(),
    pdf: leafBlockAttrs({
      src: { default: null },
      name: { default: null },
      attachmentId: { default: null },
      size: { default: null },
      width: { default: null },
      height: { default: null }
    }),
    attachment: leafBlockAttrs({
      url: { default: null },
      name: { default: null },
      mime: { default: null },
      size: { default: null },
      attachmentId: { default: null }
    }),
    base: leafBlockAttrs({
      pageId: { default: null },
      pendingKey: { default: null }
    }),
    pageBreak: leafBlockAttrs(),
    subpages: leafBlockAttrs(),
    embed: embedAttrs(),
    youtube: embedAttrs(),
    drawio: diagramAttrs(),
    excalidraw: diagramAttrs(),
    mathBlock: leafBlockAttrs({ text: { default: null } }),
    transclusionSource: {
      group: "block",
      content: "block*",
      attrs: { id: { default: null } }
    },
    transclusionReference: leafBlockAttrs({
      sourcePageId: { default: null },
      transclusionId: { default: null }
    }),
    mention: inlineAtomAttrs({
      id: { default: null },
      label: { default: null },
      entityType: { default: null },
      entityId: { default: null },
      slugId: { default: null },
      creatorId: { default: null },
      anchorId: { default: null }
    }),
    status: inlineAtomAttrs({
      text: { default: "" },
      color: { default: "gray" }
    }),
    mathInline: inlineAtomAttrs({ text: { default: "" } })
  },
  marks: {
    bold: {},
    italic: {},
    underline: {},
    strike: {},
    code: {},
    subscript: {},
    superscript: {},
    link: { attrs: { href: { default: null }, target: { default: null } } },
    highlight: {
      attrs: {
        color: { default: null },
        colorName: { default: null }
      }
    },
    textStyle: { attrs: { color: { default: null } } },
    comment: {
      attrs: {
        commentId: { default: null },
        resolved: { default: false }
      }
    }
  }
});

function leafBlockAttrs(attrs = {}) {
  return { group: "block", atom: true, attrs };
}

function textBlockAttrs(attrs = {}) {
  return {
    group: "block",
    content: "inline*",
    attrs: {
      id: { default: null },
      indent: { default: 0 },
      textAlign: { default: null },
      ...attrs
    }
  };
}

function inlineAtomAttrs(attrs = {}) {
  return { inline: true, group: "inline", atom: true, attrs };
}

function cellAttrs() {
  return {
    colspan: { default: 1 },
    rowspan: { default: 1 },
    colwidth: { default: null },
    backgroundColor: { default: null },
    backgroundColorName: { default: null }
  };
}

function mediaNodeAttrs() {
  return leafBlockAttrs({
    src: { default: null },
    alt: { default: null },
    title: { default: null },
    attachmentId: { default: null },
    size: { default: null },
    width: { default: null },
    height: { default: null },
    aspectRatio: { default: null },
    align: { default: null }
  });
}

function embedAttrs() {
  return leafBlockAttrs({
    src: { default: null },
    provider: { default: null },
    align: { default: null },
    width: { default: null },
    height: { default: null }
  });
}

function diagramAttrs() {
  return leafBlockAttrs({
    src: { default: null },
    title: { default: null },
    alt: { default: null },
    attachmentId: { default: null },
    size: { default: null },
    width: { default: null },
    height: { default: null },
    aspectRatio: { default: null },
    align: { default: null }
  });
}
