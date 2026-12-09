// Twine for Figma: copies the selected layers so Twine can paste them.
//
// Each layer is described as Twine builds it (frames, groups, shapes,
// vectors, text), with its absolute transform, so Twine can place it in
// whatever holds it. What Twine cannot hold is flattened here, while Figma
// can still draw it: as a picture Figma renders (mixed text styles, italics,
// diamond gradients, picture filters and the like), or as Figma's own SVG
// (vectors whose regions are painted differently). Skewed layers travel as
// they are: Twine holds skew. Picture
// fills travel with the copy, once each. The whole copy is one line of JSON
// on the clipboard, which Twine recognises by its `format`.
//
// Written for Figma's plugin sandbox, without a build step: plain modern
// JavaScript, no optional chaining.

const FORMAT = "twine.figma";
const VERSION = 1;
// Pictures Figma draws, at twice their size, so they stay sharp.
const PICTURE_SCALE = 2;

figma.showUI(__html__, { width: 339, height: 380, themeColors: false });

// The panel's preview: at most this many layers drawn, each at most this
// many pixels on its longer side (twice the size shown, so it stays sharp).
const PREVIEW_LAYERS = 12;
const PREVIEW_PIXELS = 480;

/// What the panel shows of the selection: its name, its size (the box
/// around all of it) and how many layers it holds.
function selectionInfo() {
  const selection = figma.currentPage.selection;
  if (selection.length === 0) return { type: "selection", count: 0, name: "" };
  const box = bounds(selection);
  return {
    type: "selection",
    count: selection.length,
    name: selection.length === 1 ? selection[0].name : selection.length + " layers",
    width: Math.round(box.width),
    height: Math.round(box.height),
    layers: selection.reduce(function (sum, node) { return sum + count(node); }, 0),
  };
}

function bounds(nodes) {
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
  for (const node of nodes) {
    const b = node.absoluteBoundingBox;
    if (!b) continue;
    minX = Math.min(minX, b.x); minY = Math.min(minY, b.y);
    maxX = Math.max(maxX, b.x + b.width); maxY = Math.max(maxY, b.y + b.height);
  }
  if (minX === Infinity) return { x: 0, y: 0, width: 0, height: 0 };
  return { x: minX, y: minY, width: maxX - minX, height: maxY - minY };
}

/// A picture of the selection for the panel: each layer drawn by Figma,
/// with where it sits in the box around them all, back to front, so the
/// panel lays them out as the canvas does. A newer selection wins: a
/// picture still being drawn for an older one is dropped.
let previewToken = 0;
async function sendPreview() {
  const token = ++previewToken;
  const selection = sortedBack(figma.currentPage.selection.slice()).slice(-PREVIEW_LAYERS);
  if (selection.length === 0) return;
  const box = bounds(selection);
  const longest = Math.max(box.width, box.height, 1);
  const scale = Math.min(PREVIEW_PIXELS / longest, 2);
  const parts = [];
  for (const node of selection) {
    const b = node.absoluteBoundingBox;
    if (!b || b.width <= 0 || b.height <= 0) continue;
    try {
      const bytes = await node.exportAsync({ format: "PNG", constraint: { type: "SCALE", value: scale } });
      if (token !== previewToken) return;
      parts.push({ png: figma.base64Encode(bytes), x: (b.x - box.x) / longest, y: (b.y - box.y) / longest,
                   width: b.width / longest, height: b.height / longest });
    } catch (error) {
      // A layer Figma cannot draw is left out of the picture.
    }
  }
  if (token !== previewToken) return;
  figma.ui.postMessage({ type: "preview", aspect: box.width / Math.max(box.height, 1), parts: parts });
}

function selectionChanged() {
  figma.ui.postMessage(selectionInfo());
  sendPreview();
}

figma.on("selectionchange", selectionChanged);
selectionChanged();

figma.ui.onmessage = async function (message) {
  if (message.type !== "copy") return;
  const selection = figma.currentPage.selection.slice();
  if (selection.length === 0) return;
  try {
    const payload = await copy(selection);
    figma.ui.postMessage({ type: "payload", text: JSON.stringify(payload), warnings: payload.warnings });
  } catch (error) {
    figma.ui.postMessage({ type: "error", message: String(error && error.message ? error.message : error) });
  }
};

// MARK: The copy

async function copy(selection) {
  const context = {
    done: 0,
    total: 1,
    lastReported: -1,
    images: {},
    warnings: [],
  };
  context.total = selection.reduce(function (sum, node) { return sum + count(node); }, 0);
  // Back to front, as Figma's layers panel lists them from the bottom.
  const ordered = sortedBack(selection);
  const nodes = [];
  for (const node of ordered) {
    const made = await describe(node, context);
    if (made) nodes.push(made);
  }
  const hashes = Object.keys(context.images);
  context.total += hashes.length;
  for (const hash of hashes) {
    const image = figma.getImageByHash(hash);
    if (image) {
      const bytes = await image.getBytesAsync();
      context.images[hash] = figma.base64Encode(bytes);
    } else {
      delete context.images[hash];
    }
    step(context);
  }
  return { format: FORMAT, version: VERSION, nodes: nodes, images: context.images, warnings: context.warnings };
}

/// Layers and everything inside them, for the progress count.
function count(node) {
  let n = 1;
  if ("children" in node && !isFlattened(node)) for (const child of node.children) n += count(child);
  return n;
}

function step(context) {
  context.done += 1;
  const percent = Math.min(99, Math.floor((context.done / Math.max(context.total, 1)) * 100));
  // Pictures join the count once the layers are read, which can pull the
  // share back a little; the panel only ever counts up.
  if (percent > context.lastReported) {
    context.lastReported = percent;
    figma.ui.postMessage({ type: "progress", percent: percent });
  }
}

/// A selection in the order its layers are stacked: siblings by their
/// place in their parent, others by where they come in the page.
function sortedBack(nodes) {
  function path(node) {
    const out = [];
    let current = node;
    while (current && current.parent) {
      out.unshift(current.parent.children.indexOf(current));
      current = current.parent;
    }
    return out;
  }
  const paths = new Map(nodes.map(function (n) { return [n, path(n)]; }));
  return nodes.slice().sort(function (a, b) {
    const pa = paths.get(a), pb = paths.get(b);
    for (let i = 0; i < Math.min(pa.length, pb.length); i++) if (pa[i] !== pb[i]) return pa[i] - pb[i];
    return pa.length - pb.length;
  });
}

// MARK: One layer

async function describe(node, context) {
  step(context);
  const base = {
    name: node.name,
    visible: node.visible,
    locked: node.locked,
    opacity: "opacity" in node ? node.opacity : 1,
    blend: "blendMode" in node ? node.blendMode : "NORMAL",
    transform: flat(node.absoluteTransform),
    width: node.width,
    height: node.height,
  };
  if ("isMask" in node && node.isMask) {
    base.isMask = true;
    base.maskType = node.maskType || "ALPHA";
  }

  const flattening = flattenAs(node);
  if (flattening === "skip") return null;
  if (flattening === "picture") return await picture(node, base, context);
  if (flattening === "svg") return await svg(node, base, context);

  switch (node.type) {
    case "FRAME":
    case "COMPONENT":
    case "COMPONENT_SET":
    case "INSTANCE":
    case "SECTION":
      return await container(node, base, "frame", context);
    case "GROUP":
      return await container(node, base, "group", context);
    case "RECTANGLE":
      return Object.assign(base, { kind: "rectangle", radii: radii(node), smoothing: node.cornerSmoothing || undefined }, look(node, context));
    case "ELLIPSE":
      return Object.assign(base, {
        kind: "ellipse",
        arc: { start: node.arcData.startingAngle, end: node.arcData.endingAngle, inner: node.arcData.innerRadius },
      }, look(node, context));
    case "POLYGON":
      return Object.assign(base, { kind: "polygon", count: node.pointCount, radii: [number(node.cornerRadius)] }, look(node, context));
    case "STAR":
      return Object.assign(base, {
        kind: "star", count: node.pointCount, inner: node.innerRadius, radii: [number(node.cornerRadius)],
      }, look(node, context));
    case "LINE":
      return Object.assign(base, { kind: "line" }, look(node, context));
    case "VECTOR":
      return Object.assign(base, {
        kind: "vector",
        paths: node.vectorPaths.map(function (p) { return { rule: p.windingRule, d: p.data }; }),
        corners: vectorCorners(node),
      }, look(node, context));
    case "BOOLEAN_OPERATION":
      return Object.assign(base, {
        kind: "vector",
        paths: node.fillGeometry.map(function (p) { return { rule: p.windingRule, d: p.data }; }),
      }, look(node, context));
    case "TEXT":
      return Object.assign(base, { kind: "text", text: text(node) }, look(node, context));
    default:
      return await picture(node, base, context);
  }
}

async function container(node, base, kind, context) {
  const children = [];
  for (const child of node.children) {
    const made = await describe(child, context);
    if (made) children.push(made);
  }
  const out = Object.assign(base, { kind: kind, children: children }, effectsOf(node));
  if (kind === "frame") {
    Object.assign(out, look(node, context), { radii: radii(node), smoothing: node.cornerSmoothing || undefined, clips: node.type === "SECTION" ? false : !!node.clipsContent });
    // A frame is not flattened, or what it holds would be too; a paint
    // Twine lacks is left out instead, and said so.
    const lacking = (node.fills === figma.mixed ? [] : node.fills).concat(node.strokes).filter(function (p) {
      return p.visible !== false && DRAWN_PAINTS.indexOf(p.type) < 0;
    });
    if (lacking.length) {
      const drawn = function (p) { return DRAWN_PAINTS.indexOf(p.type) >= 0; };
      if (out.fills) out.fills = out.fills.filter(drawn);
      if (out.strokes) out.strokes = out.strokes.filter(drawn);
      context.warnings.push(node.name + " is painted with a gradient Twine lacks, which was left out.");
    }
    if (hasUnevenBorder(node)) {
      delete out.strokes;
      context.warnings.push(node.name + " has a different border on each side, which was left out.");
    }
  }
  return out;
}

// MARK: What Twine cannot hold

/// The paints Twine draws as they are: everything else (diamond gradients,
/// video) makes a layer a picture, or is left out of a frame.
const DRAWN_PAINTS = ["SOLID", "GRADIENT_LINEAR", "GRADIENT_RADIAL", "GRADIENT_ANGULAR", "GRADIENT_DIAMOND", "IMAGE"];

/// "picture" for what Figma must draw, "svg" for vectors Figma writes out,
/// "skip" for what draws nothing, or nothing for a layer Twine can build.
function flattenAs(node) {
  if (node.type === "SLICE") return "skip";
  const known = ["FRAME", "COMPONENT", "COMPONENT_SET", "INSTANCE", "SECTION", "GROUP", "RECTANGLE", "ELLIPSE",
    "POLYGON", "STAR", "LINE", "VECTOR", "BOOLEAN_OPERATION", "TEXT"];
  if (known.indexOf(node.type) < 0) return "picture";
  const isContainer = ["FRAME", "COMPONENT", "COMPONENT_SET", "INSTANCE", "SECTION", "GROUP"].indexOf(node.type) >= 0;
  if (node.type === "TEXT") return textFits(node) ? null : "picture";
  if (!isContainer && paintsNeedPicture(node)) return "picture";
  if (node.type === "VECTOR") {
    const rules = node.vectorPaths.map(function (p) { return p.windingRule; }).filter(function (r) { return r !== "NONE"; });
    if (rules.some(function (r) { return r !== rules[0]; })) return "svg";
    const regions = node.vectorNetwork && node.vectorNetwork.regions;
    if (regions && regions.some(function (r) { return r.fills && r.fills.length; })) return "svg";
  }
  return null;
}

function isFlattened(node) {
  const as = flattenAs(node);
  return as === "picture" || as === "svg";
}

/// Paints Twine draws: solid colours, linear, radial and angular gradients, and
/// pictures without filters, turned in quarters. A shape's or frame's fill
/// keeps its own blend mode; a stroke's or a text's needs a picture.
function paintsNeedPicture(node) {
  const lists = [];
  const fills = "fills" in node && node.fills !== figma.mixed ? keptPaints(node.fills) : null;
  if (fills) lists.push(fills);
  if ("strokes" in node) lists.push(node.strokes);
  for (const list of lists) {
    const blends = list === fills && node.type !== "TEXT";
    for (const p of list) {
      if (p.visible === false) continue;
      if (DRAWN_PAINTS.indexOf(p.type) < 0) return true;
      if (!blends && p.blendMode && p.blendMode !== "NORMAL" && p.blendMode !== "PASS_THROUGH") return true;
      if (p.type === "IMAGE") {
        if ((p.rotation || 0) % 90 !== 0) return true;
      }
    }
  }
  if ("strokes" in node && node.strokes.some(function (p) { return p.visible !== false && p.type === "IMAGE"; })) return true;
  return false;
}

function hasUnevenBorder(node) {
  if (!("strokeTopWeight" in node) || node.strokeWeight !== figma.mixed) return false;
  return true;
}

const SEGMENT_FIELDS = ["fontName", "fontSize", "fills", "letterSpacing", "lineHeight", "textDecoration", "textCase",
  "listOptions", "indentation"];
const TEXT_PAINTS = ["SOLID", "GRADIENT_LINEAR", "GRADIENT_RADIAL", "GRADIENT_ANGULAR", "GRADIENT_DIAMOND"];

function segmentsOf(node) {
  return node.getStyledTextSegments ? node.getStyledTextSegments(SEGMENT_FIELDS) : [];
}

/// Text Twine can set: stretches of different fonts, sizes, colours and
/// decorations, lists, one colour or gradient for the whole of it or a
/// solid colour a stretch, and at most one solid stroke.
function textFits(node) {
  const segments = segmentsOf(node);
  const mixed = [node.fontName, node.fontSize, node.fills, node.letterSpacing, node.textDecoration, node.textCase]
    .some(function (v) { return v === figma.mixed; });
  if (mixed && segments.length < 2) return false;
  if (node.fills === figma.mixed) {
    // Each stretch its own colour: solid ones only.
    const solid = segments.every(function (s) {
      const fills = (s.fills || []).filter(function (p) { return p.visible !== false; });
      return fills.length <= 1 && fills.every(function (p) { return p.type === "SOLID"; });
    });
    if (!solid) return false;
  } else {
    const fills = node.fills.filter(function (p) { return p.visible !== false; });
    if (fills.length > 1 || (fills.length === 1 && TEXT_PAINTS.indexOf(fills[0].type) < 0)) return false;
  }
  // Small capitals are a font feature, set for the whole text or not at all.
  const small = segments.filter(function (s) { return /SMALL_CAPS/.test(s.textCase || ""); }).length;
  if (small && small !== segments.length) return false;
  // One solid stroke is Twine's; more, or a gradient, is not.
  const strokes = node.strokes.filter(function (p) { return p.visible !== false; });
  if (strokes.length > 1 || (strokes.length === 1 && strokes[0].type !== "SOLID")) return false;
  if (strokes.length && node.strokeWeight === figma.mixed) return false;
  return true;
}

async function picture(node, base, context) {
  // A hidden layer draws nothing to flatten.
  if (!node.visible) return null;
  const bounds = node.absoluteRenderBounds || node.absoluteBoundingBox;
  if (!bounds || bounds.width <= 0 || bounds.height <= 0) return null;
  let bytes;
  try {
    bytes = await node.exportAsync({ format: "PNG", constraint: { type: "SCALE", value: PICTURE_SCALE } });
  } catch (error) {
    context.warnings.push(node.name + " could not be drawn, and was left out.");
    return null;
  }
  return {
    kind: "picture", name: base.name, visible: base.visible, locked: base.locked,
    isMask: base.isMask, maskType: base.maskType,
    transform: base.transform, width: base.width, height: base.height,
    png: figma.base64Encode(bytes), bounds: [bounds.x, bounds.y, bounds.width, bounds.height],
  };
}

async function svg(node, base, context) {
  const bounds = node.absoluteRenderBounds || node.absoluteBoundingBox;
  if (!bounds) return null;
  let text;
  try {
    text = await node.exportAsync({ format: "SVG_STRING", svgIdAttribute: true, svgOutlineText: true });
  } catch (error) {
    return await picture(node, base, context);
  }
  return Object.assign(base, { kind: "svg", svg: text, bounds: [bounds.x, bounds.y, bounds.width, bounds.height] });
}

// MARK: Parts

function flat(t) {
  return [t[0][0], t[1][0], t[0][1], t[1][1], t[0][2], t[1][2]];
}

function number(v) {
  return typeof v === "number" ? v : 0;
}

/// A vector's rounded points as [x, y, radius] in its own space: Figma keeps
/// the radius on the network's vertices (or one for the whole vector), not
/// in `vectorPaths`, which are drawn sharp. Twine matches them by place.
function vectorCorners(node) {
  const vertices = node.vectorNetwork && node.vectorNetwork.vertices;
  if (!vertices) return undefined;
  const all = number(node.cornerRadius);
  const corners = [];
  for (const v of vertices) {
    const r = typeof v.cornerRadius === "number" ? v.cornerRadius : all;
    if (r > 0) corners.push([v.x, v.y, r]);
  }
  return corners.length ? corners : undefined;
}

function radii(node) {
  if ("topLeftRadius" in node) {
    return [node.topLeftRadius, node.topRightRadius, node.bottomRightRadius, node.bottomLeftRadius];
  }
  return [number(node.cornerRadius)];
}

function look(node, context) {
  const out = effectsOf(node);
  if ("fills" in node && node.fills !== figma.mixed) out.fills = paints(node.fills, context);
  if ("strokes" in node && node.strokes.length) {
    out.strokes = paints(node.strokes, context);
    out.strokeWeight = node.strokeWeight === figma.mixed ? 0 : node.strokeWeight;
    if (hasUnevenBorder(node)) {
      out.strokeSides = [node.strokeTopWeight, node.strokeRightWeight, node.strokeBottomWeight, node.strokeLeftWeight];
    }
    out.strokeAlign = node.strokeAlign;
    out.dash = node.dashPattern && node.dashPattern.length ? node.dashPattern.slice() : undefined;
    out.cap = node.strokeCap === figma.mixed ? "NONE" : node.strokeCap;
    // Heads on a line's ends. A vector keeps them on its points (sent by
    // place); a line with one cap has it on both ends, and a line whose
    // ends differ is taken to be Figma's arrow: a head on its end.
    const HEADS = ["ARROW_LINES", "ARROW_EQUILATERAL", "TRIANGLE_FILLED", "CIRCLE_FILLED", "DIAMOND_FILLED"];
    const vertices = node.vectorNetwork && node.vectorNetwork.vertices;
    if (vertices) {
      const caps = [], names = [];
      for (const v of vertices) {
        if (HEADS.indexOf(v.strokeCap) >= 0) { caps.push([v.x, v.y]); names.push(v.strokeCap); }
      }
      if (caps.length) { out.caps = caps; out.capNames = names; }
    } else if (node.type === "LINE") {
      if (HEADS.indexOf(node.strokeCap) >= 0) { out.startCap = node.strokeCap; out.endCap = node.strokeCap; }
      else if (node.strokeCap === figma.mixed) out.endCap = "ARROW_LINES";
    }
    out.join = node.strokeJoin === figma.mixed ? "MITER" : node.strokeJoin;
  }
  return out;
}

/// A layer's fills, every picture among them (until 9 December 2026 only
/// the topmost was copied).
function keptPaints(list) {
  return list;
}

function paints(list, context) {
  if (!list || list === figma.mixed) return [];
  return keptPaints(list).map(function (p) {
    const out = { type: p.type, visible: p.visible !== false, opacity: p.opacity === undefined ? 1 : p.opacity };
    if (p.blendMode && p.blendMode !== "NORMAL" && p.blendMode !== "PASS_THROUGH") out.blend = p.blendMode;
    if (p.type === "SOLID") out.color = { r: p.color.r, g: p.color.g, b: p.color.b, a: 1 };
    if (p.type === "GRADIENT_LINEAR" || p.type === "GRADIENT_RADIAL" || p.type === "GRADIENT_ANGULAR" || p.type === "GRADIENT_DIAMOND") {
      out.stops = p.gradientStops.map(function (s) {
        return { position: s.position, color: { r: s.color.r, g: s.color.g, b: s.color.b, a: s.color.a } };
      });
      out.transform = flat(p.gradientTransform);
    }
    if (p.type === "IMAGE" && p.imageHash) {
      context.images[p.imageHash] = true;
      out.image = p.imageHash;
      out.scaleMode = p.scaleMode;
      if (p.imageTransform) out.imageTransform = flat(p.imageTransform);
      if (p.scalingFactor !== undefined) out.scalingFactor = p.scalingFactor;
      if (p.rotation !== undefined) out.rotation = p.rotation;
      // Colour adjustments, each -1 to 1, only those set.
      const f = p.filters || {};
      const set = {};
      let any = false;
      ["exposure", "contrast", "saturation", "temperature", "tint", "highlights", "shadows"].forEach(function (k) {
        if (typeof f[k] === "number" && f[k] !== 0) { set[k] = f[k]; any = true; }
      });
      if (any) out.filters = set;
    }
    return out;
  });
}

function effectsOf(node) {
  if (!("effects" in node)) return {};
  const effects = node.effects.filter(function (e) {
    return ["DROP_SHADOW", "INNER_SHADOW", "LAYER_BLUR", "BACKGROUND_BLUR", "GLASS", "NOISE", "TEXTURE"].indexOf(e.type) >= 0;
  }).map(function (e) {
    const out = { type: e.type, visible: e.visible !== false, radius: e.radius };
    if (e.type === "GLASS") {
      // Glass's frost is its radius; the rest are its own (Splay once the API has it).
      ["lightIntensity", "lightAngle", "refraction", "depth", "dispersion", "splay"].forEach(function (key) {
        if (typeof e[key] === "number") out[key] = e[key];
      });
    }
    // A progressive blur: Figma's start radius and its two points.
    if (e.blurType === "PROGRESSIVE" && e.startOffset && e.endOffset) {
      out.startRadius = e.startRadius || 0;
      out.rampStart = [e.startOffset.x, e.startOffset.y];
      out.rampEnd = [e.endOffset.x, e.endOffset.y];
    }
    if (e.type === "NOISE" || e.type === "TEXTURE") {
      out.noiseType = e.noiseType;
      out.noiseSize = typeof e.noiseSize === "number" ? e.noiseSize : e.noiseSize && e.noiseSize.x;
      if (typeof e.density === "number") out.density = e.density;
      if (typeof e.opacity === "number") out.opacity = e.opacity;
      if (typeof e.clipToShape === "boolean") out.clipToShape = e.clipToShape;
      if (e.secondaryColor) out.secondaryColor = { r: e.secondaryColor.r, g: e.secondaryColor.g, b: e.secondaryColor.b, a: e.secondaryColor.a };
    }
    if (e.color) out.color = { r: e.color.r, g: e.color.g, b: e.color.b, a: e.color.a };
    if (e.offset) out.offset = { x: e.offset.x, y: e.offset.y };
    if (e.spread !== undefined) out.spread = e.spread;
    return out;
  });
  return effects.length ? { effects: effects } : {};
}

/// The OpenType features set by hand, as Twine keeps them: 1 on, 0 off.
function features(node) {
  const set = node.openTypeFeatures;
  if (!set || set === figma.mixed) return undefined;
  const out = {};
  let any = false;
  for (const tag in set) {
    out[tag.toLowerCase()] = set[tag] ? 1 : 0;
    any = true;
  }
  return any ? out : undefined;
}

function spacingOf(spacing, size) {
  if (!spacing) return undefined;
  return spacing.unit === "PERCENT" ? spacing.value / 100 * size : spacing.value;
}

function text(node) {
  const segments = segmentsOf(node);
  const first = segments[0] || {};
  function own(value, key) { return value === figma.mixed || value === undefined ? first[key] : value; }
  const font = own(node.fontName, "fontName");
  const size = own(node.fontSize, "fontSize");
  const height = own(node.lineHeight, "lineHeight");
  const out = {
    characters: node.characters,
    family: font.family,
    style: font.style,
    size: size,
    letterSpacing: spacingOf(own(node.letterSpacing, "letterSpacing"), size),
    lineHeight: !height || height.unit === "AUTO" ? undefined : height.unit === "PERCENT" ? height.value / 100 * size : height.value,
    align: node.textAlignHorizontal,
    autoResize: node.textAutoResize,
    features: features(node),
    decoration: own(node.textDecoration, "textDecoration"),
    textCase: own(node.textCase, "textCase"),
    paragraphSpacing: node.paragraphSpacing || undefined,
    paragraphIndent: node.paragraphIndent || undefined,
    alignVertical: node.textAlignVertical,
  };
  if (node.textTruncation === "ENDING" || node.textAutoResize === "TRUNCATE") {
    out.truncates = true;
    if (typeof node.maxLines === "number") out.maxLines = node.maxLines;
  }
  const listed = segments.some(function (s) { return s.listOptions && s.listOptions.type !== "NONE"; });
  if (segments.length > 1 || listed) {
    out.segments = segments.map(function (s) {
      const part = { start: s.start, end: s.end };
      if (s.fontName) { part.family = s.fontName.family; part.style = s.fontName.style; }
      if (typeof s.fontSize === "number") part.size = s.fontSize;
      part.letterSpacing = spacingOf(s.letterSpacing, s.fontSize || size);
      part.decoration = s.textDecoration;
      part.textCase = s.textCase;
      if (s.listOptions) part.list = s.listOptions.type;
      if (typeof s.indentation === "number") part.indentation = s.indentation;
      const fill = (s.fills || []).filter(function (p) { return p.visible !== false; })[0];
      if (fill && fill.type === "SOLID") {
        part.color = { r: fill.color.r, g: fill.color.g, b: fill.color.b, a: fill.opacity === undefined ? 1 : fill.opacity };
      }
      return part;
    });
  }
  return out;
}
