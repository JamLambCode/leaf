import { editorViewCtx } from '@milkdown/kit/core';
import { computeDocDiff } from '@milkdown/kit/plugin/diff';
import { Node } from '@milkdown/kit/prose/model';
import { Plugin, PluginKey } from '@milkdown/kit/prose/state';
import { Decoration, DecorationSet } from '@milkdown/kit/prose/view';
import { $prose } from '@milkdown/kit/utils';

const key = new PluginKey('leaf-changes');
const REMOVED_PREVIEW = 140;

export const changesPlugin = $prose(
  () =>
    new Plugin({
      key,
      state: {
        init: () => DecorationSet.empty,
        apply: (tr, set) => tr.getMeta(key) ?? set.map(tr.mapping, tr.doc),
      },
      props: { decorations: (state) => key.getState(state) },
    }),
);

export const viewOf = (crepe) => crepe.editor.action((ctx) => ctx.get(editorViewCtx));

function removedWidget(text, betweenBlocks) {
  return () => {
    const el = document.createElement('del');
    el.className = betweenBlocks ? 'leaf-del leaf-del-block' : 'leaf-del';
    el.textContent = text.length > REMOVED_PREVIEW ? text.slice(0, REMOVED_PREVIEW) + '…' : text;
    el.title = text;
    el.contentEditable = 'false';
    return el;
  };
}

const LCS_LIMIT = 250000;

// Aligns top-level blocks by exact content, then pairs leftover blocks of the same type so an
// edit inside a list next to an inserted paragraph diffs as an edit, not a replaced list.
function alignBlocks(oldKids, newKids) {
  const ok = oldKids.map((n) => JSON.stringify(n.toJSON()));
  const nk = newKids.map((n) => JSON.stringify(n.toJSON()));
  let head = 0;
  while (head < ok.length && head < nk.length && ok[head] === nk[head]) head++;
  let tail = 0;
  while (tail < ok.length - head && tail < nk.length - head && ok[ok.length - 1 - tail] === nk[nk.length - 1 - tail]) tail++;
  const a = ok.slice(head, ok.length - tail);
  const b = nk.slice(head, nk.length - tail);
  const same = [];
  if (a.length * b.length <= LCS_LIMIT) {
    const dp = Array.from({ length: a.length + 1 }, () => new Uint32Array(b.length + 1));
    for (let i = a.length - 1; i >= 0; i--)
      for (let j = b.length - 1; j >= 0; j--)
        dp[i][j] = a[i] === b[j] ? dp[i + 1][j + 1] + 1 : Math.max(dp[i + 1][j], dp[i][j + 1]);
    for (let i = 0, j = 0; i < a.length && j < b.length; ) {
      if (a[i] === b[j]) same.push([head + i++, head + j++]);
      else if (dp[i + 1][j] >= dp[i][j + 1]) i++;
      else j++;
    }
  }
  same.push([ok.length - tail, nk.length - tail]);
  const gaps = [];
  let oi = head;
  let ni = head;
  for (const [o, n] of same) {
    const olds = [];
    const news = [];
    for (let i = oi; i < o; i++) olds.push(i);
    for (let j = ni; j < n; j++) news.push(j);
    if (olds.length || news.length) gaps.push({ olds, news, at: n });
    oi = o + 1;
    ni = n + 1;
  }
  return gaps;
}

function offsets(node) {
  const out = [];
  node.forEach((_child, offset) => out.push(offset));
  out.push(node.content.size);
  return out;
}

// Marks what differs between `seen` (a doc as JSON, possibly from an older editor instance)
// and the doc on screen. Returns the number of top-level blocks touched.
export function markChanges(view, seen) {
  const doc = view.state.doc;
  let old;
  try {
    old = Node.fromJSON(doc.type.schema, seen);
  } catch {
    return 0;
  }
  const oldKids = [];
  const newKids = [];
  old.forEach((n) => oldKids.push(n));
  doc.forEach((n) => newKids.push(n));
  const newPos = offsets(doc);
  const decos = [];
  const touched = new Set();
  const removed = (pos, text, betweenBlocks) => {
    text = text.trim();
    if (text) decos.push(Decoration.widget(pos, removedWidget(text, betweenBlocks), { side: -1, ignoreSelection: true }));
  };
  const inserted = (from, to) => {
    decos.push(Decoration.inline(from, to, { class: 'leaf-ins' }));
    doc.nodesBetween(from, to, (node, pos) => {
      if (node.isBlock && node.isAtom && pos >= from && pos + node.nodeSize <= to) {
        decos.push(Decoration.node(pos, pos + node.nodeSize, { class: 'leaf-ins-block' }));
      }
    });
  };

  for (const { olds, news, at } of alignBlocks(oldKids, newKids)) {
    const pending = [...olds];
    for (const j of news) {
      const k = pending.findIndex((i) => oldKids[i].type === newKids[j].type);
      const base = newPos[j];
      if (k < 0) {
        touched.add(j);
        inserted(base, base + newKids[j].nodeSize);
        continue;
      }
      for (const i of pending.splice(0, k)) removed(base, oldKids[i].textContent, true);
      const i = pending.shift();
      const a = doc.type.create(null, [oldKids[i]]);
      const b = doc.type.create(null, [newKids[j]]);
      let changes;
      try {
        changes = computeDocDiff(a, b, { ignoreAttrs: { heading: ['id'] } });
      } catch {
        changes = [{ fromA: 0, toA: a.content.size, fromB: 0, toB: b.content.size }];
      }
      if (changes.length) touched.add(j);
      for (const c of changes) {
        if (c.toB > c.fromB) inserted(base + c.fromB, base + c.toB);
        if (c.toA > c.fromA) removed(base + c.fromB, a.textBetween(c.fromA, c.toA, ' ', ' '), b.resolve(c.fromB).depth === 0);
      }
    }
    for (const i of pending) removed(newPos[at] ?? doc.content.size, oldKids[i].textContent, true);
    if (!news.length && newKids.length) touched.add(Math.min(at, newKids.length - 1));
  }
  for (const j of touched) {
    decos.push(Decoration.node(newPos[j], newPos[j] + newKids[j].nodeSize, { class: 'leaf-changed' }));
  }
  view.dispatch(view.state.tr.setMeta(key, DecorationSet.create(doc, decos)).setMeta('addToHistory', false));
  return touched.size;
}

export function clearChanges(view) {
  view.dispatch(view.state.tr.setMeta(key, DecorationSet.empty).setMeta('addToHistory', false));
}
