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
    } catch {
      btn.querySelector('span').textContent = 'Press ⌘C';
      const range = document.createRange();
      range.selectNodeContents(pre);
      getSelection().removeAllRanges();
      getSelection().addRange(range);
    }
    setTimeout(() => {
      btn.classList.remove('done');
      btn.innerHTML = copyIcon + '<span>Copy</span>';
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
