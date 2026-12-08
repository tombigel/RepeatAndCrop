// Copy buttons on command blocks, the docs table of contents, and the homepage demo.

const copyIcon = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4" aria-hidden="true"><rect x="5" y="5" width="8.5" height="8.5" rx="1.8"/><path d="M10.5 5V3.8A1.8 1.8 0 0 0 8.7 2H3.8A1.8 1.8 0 0 0 2 3.8v4.9a1.8 1.8 0 0 0 1.8 1.8H5"/></svg>';
const pauseIcon = '<svg viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><rect x="4" y="3" width="3" height="10" rx="1"/><rect x="9" y="3" width="3" height="10" rx="1"/></svg>';
const playIcon = '<svg viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M5 3.2v9.6a.8.8 0 0 0 1.2.7l7.6-4.8a.8.8 0 0 0 0-1.4L6.2 2.5A.8.8 0 0 0 5 3.2z"/></svg>';
const doneIcon = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><path d="M3 8.5l3.2 3L13 4.5"/></svg>';

// Text to copy: the commands only, without prompts or "# comments".
function commandText(pre) {
  if (pre.dataset.copy) return pre.dataset.copy;
  const clone = pre.cloneNode(true);
  clone.querySelectorAll('.c, .p').forEach((n) => n.remove());
  return clone.textContent.split('\n').map((l) => l.trimEnd()).filter(Boolean).join('\n');
}

// Screen readers hear "Copied" through a polite live region (WCAG 4.1.3).
const copyStatus = document.createElement('p');
copyStatus.className = 'sr-only';
copyStatus.setAttribute('role', 'status');
document.body.appendChild(copyStatus);

document.querySelectorAll('.cmd').forEach((block) => {
  const pre = block.querySelector('pre');
  const btn = document.createElement('button');
  btn.type = 'button';
  btn.className = 'copy';
  btn.innerHTML = copyIcon + '<span>Copy</span>';
  btn.setAttribute('aria-label', 'Copy command');
  btn.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(commandText(pre));
      btn.classList.add('done');
      btn.innerHTML = doneIcon + '<span>Copied</span>';
      copyStatus.textContent = 'Copied';
    } catch {
      btn.querySelector('span').textContent = 'Press ⌘C';
      copyStatus.textContent = 'Press Command C to copy';
      const range = document.createRange();
      range.selectNodeContents(pre);
      getSelection().removeAllRanges();
      getSelection().addRange(range);
    }
    setTimeout(() => {
      btn.classList.remove('done');
      btn.innerHTML = copyIcon + '<span>Copy</span>';
      copyStatus.textContent = '';
    }, 1800);
  });
  block.appendChild(btn);
});

// Docs: highlight the section being read.
const tocLinks = [...document.querySelectorAll('.toc a[href^="#"]')];
if (tocLinks.length) {
  const targets = tocLinks.map((a) => document.getElementById(a.hash.slice(1))).filter(Boolean);
  const setActive = () => {
    let current = targets[0];
    for (const t of targets) if (t.getBoundingClientRect().top < 120) current = t;
    tocLinks.forEach((a) => a.classList.toggle('active', a.hash === '#' + current.id));
  };
  addEventListener('scroll', setActive, { passive: true });
  setActive();
}

// Home page demo: drop three designs, add bleed, add crop marks (page edges, then around
// each item), export. One loop is about 13.6 s; a Pause button stops it, and Reduce Motion shows the finished sheet.
const stage = document.querySelector('.stage');
if (stage) {
  const toggle = document.querySelector('.demo-toggle');
  const pop = stage.querySelector('.pop');
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  let run = 0;
  let paused = false;
  const at = (x, y) => { stage.style.setProperty('--cx', x); stage.style.setProperty('--cy', y); };
  // Points the cursor's tip at an element of the drawn window, whatever the stage's shape.
  const to = (sel) => {
    const s = stage.getBoundingClientRect(), r = stage.querySelector(sel).getBoundingClientRect();
    if (!s.width) return;   // its tab is hidden
    at(`${((r.left + r.width * 0.55 - s.left) / s.width) * 100}%`, `${((r.top + r.height * 0.55 - s.top) / s.height) * 100}%`);
  };
  const files = (x, y) => { stage.style.setProperty('--fx', x); stage.style.setProperty('--fy', y); };
  const set = (cls, on) => stage.classList.toggle(cls, on);
  const popup = (title, value) => { pop.querySelector('b').textContent = title; pop.querySelector('span').textContent = value; };

  function reset() {
    // Jump back to the start without animating the way back.
    stage.className = 'stage s-instant';
    delete stage.dataset.press;
    at('14%', '46%'); files('6%', '38%');
    void stage.offsetWidth;
    stage.classList.remove('s-instant');
  }
  function still() {
    stage.className = 'stage s-dropped s-bleed s-marks s-item';
    delete stage.dataset.press;
    at('86%', '60%');
  }
  async function click(id) {
    set('s-click', true); await sleep(150); if (id !== run) return false;
    set('s-click', false); return true;
  }
  async function play(id) {
    const step = async (ms) => { await sleep(ms); return id === run; };
    reset();
    if (!await step(200)) return;
    set('s-files', true);                                  // the files fade in
    if (!await step(600)) return;
    to('.sheet'); files('38%', '34%');                 // drag the files onto the sheet
    if (!await step(1100)) return;
    set('s-dropped', true);
    if (!await step(1300)) return;
    to('.b-bleed');                                    // to Bleed and spacing
    if (!await step(850)) return;
    if (!await click(id)) return;
    stage.dataset.press = 'bleed'; popup('Bleed', '3 mm'); set('s-pop', true); set('s-bleed', true);
    if (!await step(1300)) return;
    to('.b-marks');                                    // to Crop marks
    if (!await step(700)) return;
    if (!await click(id)) return;
    set('s-pop', false); stage.dataset.press = 'marks'; set('s-list', true); set('s-marks', true);   // page edges first
    if (!await step(1100)) return;
    to('.l-item');                                         // then around each item
    if (!await step(600)) return;
    set('s-hover', true);
    if (!await step(250)) return;
    if (!await click(id)) return;
    set('s-item', true);
    if (!await step(900)) return;
    set('s-list', false); set('s-hover', false); delete stage.dataset.press;
    to('.w-export');                                     // to Export
    if (!await step(850)) return;
    if (!await click(id)) return;
    set('s-export', true);
    if (!await step(3250)) return;                         // hold the finished sheet
    if (!paused) play(++run);
  }
  function setPaused(p) {
    paused = p;
    toggle.querySelector('span').textContent = p ? 'Play' : 'Pause';
    run++;
    if (p) still(); else play(run);
  }
  toggle?.addEventListener('click', () => setPaused(!paused));
  if (reduce.matches) { paused = true; toggle.querySelector('span').textContent = 'Play'; still(); } else play(run);
}

// Tabs (the home page's hero): click or arrow keys switch panels.
document.querySelectorAll('[data-tabs]').forEach((box) => {
  const tabs = [...box.querySelectorAll('[role="tab"]')];
  const select = (tab) => {
    tabs.forEach((t) => {
      const on = t === tab;
      t.setAttribute('aria-selected', on);
      t.tabIndex = on ? 0 : -1;
      const panel = document.getElementById(t.getAttribute('aria-controls'));
      panel.hidden = !on;
      panel.classList.remove('shown');
      if (on) { void panel.offsetWidth; panel.classList.add('shown'); }   // replay its entrance
    });
  };
  // A link to #mac, #web or #ai (or #agents) opens that tab.
  const fromHash = () => {
    const id = location.hash.slice(1) === 'agents' ? 'ai' : location.hash.slice(1);
    const tab = tabs.find((t) => t.getAttribute('aria-controls') === id);
    if (tab) select(tab);
  };
  addEventListener('hashchange', fromHash);
  fromHash();
  tabs.forEach((tab, i) => {
    tab.addEventListener('click', () => select(tab));
    tab.addEventListener('keydown', (e) => {
      const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
      if (!d) return;
      const next = tabs[(i + d + tabs.length) % tabs.length];
      select(next); next.focus(); e.preventDefault();
    });
  });
});

// Boxes that scroll sideways (long commands, wide tables) take keyboard focus,
// so they can be scrolled with the arrow keys (WCAG 2.1.1). Only while they overflow.
const scrollers = [...document.querySelectorAll('.cmd pre, .table-scroll')];
function markScrollers() {
  for (const el of scrollers) {
    if (el.scrollWidth > el.clientWidth + 1) {
      el.tabIndex = 0;
      if (el.classList.contains('table-scroll')) {
        el.setAttribute('role', 'region');
        const heading = el.closest('section')?.querySelector('h2');
        el.setAttribute('aria-label', (heading ? heading.textContent + ': ' : '') + 'table, scrolls sideways');
      }
    } else {
      el.removeAttribute('tabindex');
      if (el.classList.contains('table-scroll')) { el.removeAttribute('role'); el.removeAttribute('aria-label'); }
    }
  }
}
markScrollers();
addEventListener('resize', markScrollers);
