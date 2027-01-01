// Scrolling opens the iPhone Duo. Small screens and reduced motion keep the two still pictures.
(() => {
  const section = document.getElementById('fold');
  const wide = matchMedia('(min-width: 821px) and (min-height: 600px) and (prefers-reduced-motion: no-preference)');
  const clamp = v => Math.max(0, Math.min(1, v)), ease = v => (v = clamp(v)) * v * (3 - 2 * v), HALF = .7;
  let waiting = false;
  function update() {
    waiting = false;
    if (!wide.matches) return;
    const box = section.getBoundingClientRect(), p = clamp(-box.top / (box.height - innerHeight));
    // Folded, then a pause at half open, then flat. The app changes its layout as the phone lies flat.
    const open = HALF * ease((p - .1) / .3) + (1 - HALF) * ease((p - .6) / .24);
    section.style.setProperty('--open', open.toFixed(4));
    section.style.setProperty('--flat', ease((open - .86) / .12).toFixed(3));
    section.dataset.pose = open < .3 ? 'folded' : open < .92 ? 'half' : 'open';
  }
  const ask = () => { if (!waiting) { waiting = true; requestAnimationFrame(update); } };
  const set = () => { section.classList.toggle('moves', wide.matches); ask(); };
  wide.addEventListener('change', set); addEventListener('scroll', ask, { passive: true }); addEventListener('resize', ask);
  set();
})();
