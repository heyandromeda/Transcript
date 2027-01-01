// Scrolling opens the iPhone Duo. Small screens and reduced motion keep the two still pictures.
(() => {
  const section = document.getElementById('fold');
  const wide = matchMedia('(min-width: 821px) and (min-height: 600px) and (prefers-reduced-motion: no-preference)');
  const clamp = v => Math.max(0, Math.min(1, v));
  let waiting = false;
  function update() {
    waiting = false;
    if (!wide.matches) return;
    const box = section.getBoundingClientRect(), p = clamp(-box.top / (box.height - innerHeight));
    const v = clamp((p - .14) / .62), open = v * v * (3 - 2 * v);
    section.style.setProperty('--open', open.toFixed(4));
    section.classList.toggle('opened', open > .5);
  }
  const ask = () => { if (!waiting) { waiting = true; requestAnimationFrame(update); } };
  const set = () => { section.classList.toggle('moves', wide.matches); ask(); };
  wide.addEventListener('change', set); addEventListener('scroll', ask, { passive: true }); addEventListener('resize', ask);
  set();
})();
