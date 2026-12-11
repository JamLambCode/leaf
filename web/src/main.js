import { Crepe } from '@milkdown/crepe';
import { defaultHighlightStyle, syntaxHighlighting } from '@codemirror/language';
import { oneDark } from '@codemirror/theme-one-dark';
import { EditorView } from '@codemirror/view';
import { changesPlugin, clearChanges, markChanges, viewOf } from './changes.js';
import '@milkdown/crepe/theme/common/style.css';
import '@milkdown/crepe/theme/frame.css';
import './style.css';

const native = window.webkit?.messageHandlers?.leaf;
const post = (msg) => native?.postMessage(msg);

const $ = (id) => document.getElementById(id);

function showBanner(message) {
  const banner = $('banner');
  banner.textContent = message;
  banner.hidden = false;
}

window.addEventListener('error', (e) => post({ type: 'error', message: String(e.message) }));
window.addEventListener('unhandledrejection', (e) => post({ type: 'error', message: String(e.reason?.stack || e.reason) }));
const editorRoot = $('editor');
const source = $('source');
const findbar = $('findbar');
const findInput = $('find');

// `saved` is what is on disk. `text` is the exact markdown the editor was last built from.
// Milkdown re-serializes on output (list markers, escapes, table padding), so until the user
// edits in the rich view we hand back `text` byte-for-byte: opening a file never rewrites it.
const darkQuery = window.matchMedia('(prefers-color-scheme: dark)');
const lightCode = [EditorView.theme({ '&': { backgroundColor: 'transparent' } }), syntaxHighlighting(defaultHighlightStyle)];

// `seen` is the doc (as JSON) the reader last acknowledged; live reloads highlight what
// differs from it, so changes from several agent writes accumulate until cleared.
const state = { saved: '', text: '', touched: false, baseline: '', mode: 'rich', dirty: false, crepe: null, seen: null };
const changes = { count: 0, index: -1 };

function current() {
  if (state.mode === 'source') return source.value;
  return state.touched ? state.crepe.getMarkdown() : state.text;
}

function updateDirty() {
  const dirty = current() !== state.saved;
  if (dirty !== state.dirty) {
    state.dirty = dirty;
    post({ type: 'dirty', value: dirty });
  }
}

async function buildRich(markdown) {
  if (state.crepe) await state.crepe.destroy();
  editorRoot.replaceChildren();
  const crepe = new Crepe({
    root: editorRoot,
    defaultValue: markdown,
    features: { [Crepe.Feature.AI]: false, [Crepe.Feature.TopBar]: false },
    featureConfigs: {
      [Crepe.Feature.Placeholder]: { text: 'Start writing…' },
      [Crepe.Feature.CodeMirror]: { theme: darkQuery.matches ? oneDark : lightCode },
    },
  });
  crepe.editor.use(changesPlugin);
  crepe.on((listener) => {
    listener.markdownUpdated((_ctx, md) => {
      if (crepe !== state.crepe) return;
      state.touched = md !== state.baseline;
      updateDirty();
    });
  });
  await crepe.create();
  state.crepe = crepe;
  state.text = markdown;
  state.baseline = crepe.getMarkdown();
  state.touched = false;
  const view = viewOf(crepe);
  if (state.seen) showChanges(markChanges(view, state.seen));
  else state.seen = view.state.doc.toJSON();
}

function showChanges(count) {
  changes.count = count;
  changes.index = -1;
  $('changes-count').textContent = count === 1 ? '1 change' : `${count} changes`;
  $('changes').hidden = count === 0;
}

function clearMarks() {
  if (state.mode === 'rich' && state.crepe) {
    const view = viewOf(state.crepe);
    state.seen = view.state.doc.toJSON();
    clearChanges(view);
  } else {
    state.seen = null;
  }
  showChanges(0);
}

function jumpToChange(step) {
  const marks = [...editorRoot.querySelectorAll('.leaf-changed')];
  if (!marks.length) return;
  changes.index = (changes.index + step + marks.length) % marks.length;
  const el = marks[changes.index];
  el.scrollIntoView({ block: 'center', behavior: 'smooth' });
  el.classList.remove('leaf-flash');
  void el.offsetWidth;
  el.classList.add('leaf-flash');
  $('changes-count').textContent = `${changes.index + 1} of ${marks.length}`;
}

function setBase(dirURL) {
  let base = document.querySelector('base');
  if (!dirURL) return base?.remove();
  if (!base) {
    base = document.createElement('base');
    document.head.prepend(base);
  }
  base.href = dirURL.endsWith('/') ? dirURL : dirURL + '/';
}

async function load(markdown, dirURL, keepScroll = false) {
  const y = window.scrollY;
  setBase(dirURL);
  state.saved = markdown;
  state.dirty = false;
  $('banner').hidden = true;
  if (!keepScroll) {
    state.seen = null;
    showChanges(0);
  }
  if (state.mode === 'rich') {
    try {
      await buildRich(markdown);
    } catch (err) {
      post({ type: 'error', message: String(err?.stack || err) });
      showBanner(`Could not render this file (${err?.message || err}). Showing the raw markdown.`);
      state.mode = 'source';
      editorRoot.hidden = true;
      source.hidden = false;
    }
  }
  if (state.mode === 'source') {
    source.value = markdown;
    state.text = markdown;
    autosize();
  }
  window.scrollTo(0, keepScroll ? y : 0);
}

async function toggleSource() {
  if (state.mode === 'rich') {
    source.value = current();
    state.mode = 'source';
    editorRoot.hidden = true;
    source.hidden = false;
    $('changes').hidden = true;
    autosize();
    source.focus();
    source.setSelectionRange(0, 0);
  } else {
    const md = source.value;
    state.mode = 'rich';
    source.hidden = true;
    editorRoot.hidden = false;
    await buildRich(md);
  }
  updateDirty();
}

// The code block theme is fixed at editor creation, so a system appearance switch rebuilds.
darkQuery.addEventListener('change', () => {
  if (state.mode !== 'rich' || !state.crepe) return;
  const touched = state.touched;
  buildRich(current()).then(() => {
    state.touched = touched;
  });
});

function markSaved(markdown) {
  state.saved = markdown;
  state.text = markdown;
  updateDirty();
  clearMarks();
}

function autosize() {
  source.style.height = 'auto';
  source.style.height = source.scrollHeight + 'px';
}

source.addEventListener('input', () => {
  autosize();
  updateDirty();
});

function find(backwards = false) {
  const term = findInput.value;
  if (!term) return;
  // window.find is non-standard but WebKit supports it, and it walks contenteditable text.
  const hit = window.find(term, false, backwards, true, false, false, false);
  findInput.classList.toggle('miss', !hit);
}

function openFind() {
  findbar.hidden = false;
  const sel = window.getSelection()?.toString();
  if (sel && !sel.includes('\n')) findInput.value = sel;
  findInput.focus();
  findInput.select();
}

function closeFind() {
  findbar.hidden = true;
  findInput.classList.remove('miss');
}

findInput.addEventListener('keydown', (e) => {
  if (e.key === 'Enter') {
    e.preventDefault();
    find(e.shiftKey);
  } else if (e.key === 'Escape') {
    closeFind();
  }
});

// Fallbacks for a plain browser; inside the app the menu items own these keys.
document.addEventListener('keydown', (e) => {
  if (!e.metaKey && !e.ctrlKey) return;
  if (e.key === '/') {
    e.preventDefault();
    toggleSource();
  } else if (e.key === 'f') {
    e.preventDefault();
    openFind();
  } else if (e.key === 'g') {
    e.preventDefault();
    find(e.shiftKey);
  } else if (e.code === 'KeyJ') {
    e.preventDefault();
    if (e.altKey) clearMarks();
    else jumpToChange(e.shiftKey ? -1 : 1);
  }
});

// Links in a contenteditable never navigate; cmd+click opens them like Typora.
document.addEventListener('click', (e) => {
  const a = e.target.closest?.('a[href]');
  if (!a || !e.metaKey) return;
  e.preventDefault();
  const href = a.getAttribute('href');
  if (href.startsWith('#')) {
    const id = decodeURIComponent(href.slice(1));
    document.getElementById(id)?.scrollIntoView({ behavior: 'smooth' });
    return;
  }
  post({ type: 'open', url: new URL(href, document.baseURI).href });
});

$('changes-next').addEventListener('click', () => jumpToChange(1));
$('changes-prev').addEventListener('click', () => jumpToChange(-1));
$('changes-clear').addEventListener('click', clearMarks);

window.leaf = {
  load,
  getMarkdown: current,
  markSaved,
  toggleSource,
  find: openFind,
  findNext: () => find(false),
  findPrevious: () => find(true),
  isDirty: () => state.dirty,
  nextChange: () => jumpToChange(1),
  previousChange: () => jumpToChange(-1),
  clearChanges: clearMarks,
};

if (native) {
  post({ type: 'ready' });
} else {
  const demo = new URLSearchParams(location.search).get('demo');
  (demo ? fetch(demo).then((r) => r.text()) : Promise.resolve('')).then((md) => load(md));
}
