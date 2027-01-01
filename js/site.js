(() => {
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const { rate, levels, lines } = RECORDING;
  const length = levels.length / rate;
  const $ = id => document.getElementById(id);
  const clock = t => `${Math.floor(t / 60)}:${String(Math.floor(t % 60)).padStart(2, '0')}`;

  /* The voice, between the app icon's own quote marks. Flat shapes, layered like glass.
     The marks stay still; only the waveform moves.
     Bars carry the recording's real loudness: they wait small, then spring up when heard. */
  const canvas = $('wave'), ctx = canvas.getContext('2d');
  const MARK = new Path2D('M898 440A264 264 0 1 0 570.6 696.3C581.2 735.7 554.8 777.9 502 809.6C470.3 829.4 483.5 870.3 523.1 866.4C744.9 846.6 898 667 898 440Z');
  const loop = length + .6, count = Math.round(loop / .085), gap = loop / count;
  let W = 0, H = 0;

  const levelAt = t => {
    t = ((t % loop) + loop) % loop;
    const p = t * rate, i = Math.floor(p), a = levels[i] || 0, b = levels[i + 1] || 0;
    return a + (b - a) * (p - i);
  };
  const soft = t => (levelAt(t - .05) + 2 * levelAt(t) + levelAt(t + .05)) / 4;
  const clamp = v => Math.max(0, Math.min(1, v)), ease = v => (v = clamp(v)) * v * (3 - 2 * v);

  function size() {
    const ratio = Math.min(devicePixelRatio || 1, 2), box = canvas.getBoundingClientRect();
    W = box.width; H = box.height;
    canvas.width = W * ratio; canvas.height = H * ratio;
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
  }

  function draw(t) {
    ctx.clearRect(0, 0, W, H);
    const room = H - 180, y0 = H / 2 + 6, edge = Math.min(80, Math.max(20, W * .05));
    const r = Math.min(room * .26, W * .082), half = r * 1.46;
    const left = edge + half, right = W - edge - half;
    const pitch = Math.max(9, Math.min(19, W / 66)), thick = pitch * .6, tall = Math.min(room * .46, r * 1.7);
    const heard = left + (right - left) * .7;

    const bars = [];
    for (let k = Math.ceil((t - (heard - left) / pitch * gap) / gap); ; k++) {
      const x = heard + (k * gap - t) / gap * pitch;
      if (x > right) break;
      const age = t - k * gap, pop = age < 0 ? 0 : 1 - Math.exp(-7 * age) * Math.cos(15 * age);
      const fit = .34 + .66 * ease((Math.min(x - left, right - x) - r * 1.1) / (r * 1.5));
      const h = Math.max(thick / 2, soft(k * gap) * tall * fit * (.3 + .7 * pop));
      bars.push([x, h, clamp(age * 9), clamp(1 - age * 2.2)]);
    }
    const ink = ctx.createLinearGradient(0, y0 - tall, 0, y0 + tall);
    ink.addColorStop(0, '#b4f2e6'); ink.addColorStop(1, '#1fc7b0');
    const drawBars = () => {
      for (const [x, h, on, fresh] of bars) {
        ctx.beginPath(); ctx.roundRect(x - thick / 2, y0 - h, thick, h * 2, thick / 2);
        ctx.fillStyle = '#1b7f84'; ctx.globalAlpha = 1; ctx.fill();
        if (on) { ctx.fillStyle = ink; ctx.globalAlpha = on; ctx.fill(); }
        if (on && fresh) { ctx.fillStyle = '#fff'; ctx.globalAlpha = on * fresh; ctx.fill(); }
      }
      ctx.globalAlpha = 1;
    };
    drawBars();

    for (const side of [-1, 1]) {
      const x = side < 0 ? left : right, s = r / 264;
      ctx.save();
      ctx.translate(x, y0);
      if (side < 0) ctx.rotate(Math.PI);
      ctx.scale(s, s);
      ctx.translate(-512, -440);

      // The mark behind: clear glass, which enlarges the bars passing under it.
      ctx.save(); ctx.translate(-244, 0); ctx.clip(MARK);
      ctx.globalCompositeOperation = 'destination-out'; ctx.fill(MARK); ctx.globalCompositeOperation = 'source-over';
      ctx.fillStyle = '#5fa9a8'; ctx.fill(MARK);
      ctx.save();
      const turn = side < 0 ? -1 : 1, lens = 1.28 / s;
      ctx.translate(634, 440); ctx.scale(lens * turn, lens * turn);
      ctx.translate(-(x - side * 122 * s), -y0); ctx.globalAlpha = 1; drawBars(); ctx.restore();
      ctx.fillStyle = 'rgba(214,247,241,.5)'; ctx.fill(MARK);
      // The front mark's shadow, kept crisp.
      ctx.save(); ctx.translate(226, 10 * turn); ctx.fillStyle = 'rgba(4,70,76,.26)'; ctx.fill(MARK); ctx.restore();
      rim(.95, turn); ctx.restore();

      const face = ctx.createLinearGradient(0, turn > 0 ? 176 : 866, 0, turn > 0 ? 866 : 176);
      face.addColorStop(0, '#fff'); face.addColorStop(1, '#c9f5ec');
      ctx.save(); ctx.clip(MARK); ctx.fillStyle = face; ctx.fill(MARK); rim(1, turn); ctx.restore();
      ctx.restore();
    }
  }
  // Light from above catches the upper edge of each mark.
  function rim(strength, turn) {
    const light = ctx.createLinearGradient(0, turn > 0 ? 176 : 866, 0, turn > 0 ? 866 : 176);
    light.addColorStop(0, `rgba(255,255,255,${strength})`); light.addColorStop(.45, 'rgba(255,255,255,0)'); light.addColorStop(1, `rgba(255,255,255,${strength * .6})`);
    ctx.strokeStyle = light; ctx.lineWidth = 20; ctx.stroke(MARK);
  }

  /* The words: each appears at the moment it was spoken. */
  const words = $('words'), time = $('time');
  let shown = -1, spans = [], next = 0, leaving = false;

  function setLine(i) {
    shown = i; next = 0; leaving = false;
    gsap.killTweensOf(words); gsap.set(words, { autoAlpha: 1, y: 0, filter: 'blur(0px)' });
    words.textContent = '';
    spans = lines[i].w.map(([text]) => {
      const s = document.createElement('span'); s.className = 'w'; s.textContent = text; s.style.opacity = 0;
      words.append(s, ' '); return s;
    });
    time.textContent = clock(lines[i].t);
  }

  function speak(t) {
    let i = lines.length - 1;
    while (i > 0 && lines[i].w[0][1] > t + .05) i--;
    if (i !== shown) setLine(i);
    while (next < spans.length && lines[i].w[next][1] <= t) {
      gsap.fromTo(spans[next], { opacity: 0, y: '.28em', filter: 'blur(9px)', color: '#7df8e2' }, { opacity: 1, y: 0, filter: 'blur(0px)', duration: .55, ease: 'expo.out' });
      gsap.to(spans[next], { color: '#eef7f4', duration: 1.1, delay: .25 });
      next++;
    }
    // Clear the finished line just before the next one starts.
    const until = i + 1 < lines.length ? lines[i + 1].w[0][1] : length;
    if (!leaving && next === spans.length && until - t < .3) {
      leaving = true; gsap.to(words, { autoAlpha: 0, y: '-.35em', filter: 'blur(6px)', duration: .26, ease: 'power2.in' });
    }
  }

  size();
  let playing = !still, inView = true, t = 0;
  if (still) { draw(1.35); } else {
    gsap.ticker.add((_, delta) => {
      if (!playing || !inView) return;
      t += Math.min(delta, 60) / 1000;
      if (t >= length + .6) { t = 0; shown = -1; }
      draw(t); speak(Math.min(t, length));
    });
    new IntersectionObserver(([e]) => { inView = e.isIntersecting; }).observe(canvas);
    $('motion').onclick = e => {
      playing = !playing;
      e.currentTarget.classList.toggle('off', !playing);
      e.currentTarget.querySelector('span').textContent = playing ? 'Pause' : 'Play';
    };
  }
  let resizing; addEventListener('resize', () => { clearTimeout(resizing); resizing = setTimeout(() => { size(); if (still || !playing) draw(still ? 1.35 : t); }, 120); });

  /* The first buttons start the download, then show how to install it. */
  document.querySelectorAll('[data-steps]').forEach(a => a.addEventListener('click', () => {
    setTimeout(() => $(a.dataset.steps).scrollIntoView(), 700);
  }));

  /* Exports, in the formats the apps write. */
  const ends = [3.12, 6.08, 9.68, 13.92, 15.44, 18.8, 23.76, 25.52, 28.56, 32.08, 34.64];
  const cues = lines.map((l, i) => ({ a: l.t, b: ends[i], s: l.w.map(w => w[0]).join(' ') }));
  const stamp = (s, mark) => { const m = Math.round(s * 1000), p = (n, d = 2) => String(n).padStart(d, '0'); return `${p(Math.floor(m / 36e5))}:${p(Math.floor(m / 6e4) % 60)}:${p(Math.floor(m / 1000) % 60)}${mark}${p(m % 1000, 3)}`; };
  const all = cues.map(c => c.s).join(' ');
  const formats = {
    txt: all, md: `# Grandma’s bread\n\n**0:00** ${all}`,
    srt: cues.map((c, i) => `${i + 1}\n${stamp(c.a, ',')} --> ${stamp(c.b, ',')}\n${c.s}\n`).join('\n'),
    vtt: 'WEBVTT\n\n' + cues.map(c => `${stamp(c.a, '.')} --> ${stamp(c.b, '.')}\n${c.s}\n`).join('\n'),
  };
  const tabs = [...document.querySelectorAll('[role=tab]')], text = $('text');
  function choose(tab, focus) {
    const kind = tab.id.slice(2);
    tabs.forEach(b => { const on = b === tab; b.setAttribute('aria-selected', on); b.tabIndex = on ? 0 : -1; });
    $('sheet').setAttribute('aria-labelledby', tab.id);
    const fill = () => { text.textContent = formats[kind]; text.className = kind === 'txt' ? '' : 'code'; $('file').textContent = `Grandma’s bread.${kind}`; };
    if (focus) tab.focus();
    if (still || !text.textContent) return fill();
    gsap.timeline().to(text, { opacity: 0, filter: 'blur(5px)', duration: .14, ease: 'power1.in' }).add(fill).fromTo(text, { y: 14 }, { opacity: 1, y: 0, filter: 'blur(0px)', duration: .6, ease: 'expo.out' });
  }
  tabs.forEach((b, i) => {
    b.onclick = () => choose(b);
    b.onkeydown = e => { const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key]; if (d) choose(tabs[(i + d + tabs.length) % tabs.length], true); };
  });
  choose(tabs[0]);
  // Fade the bottom of the page only when the text runs past it.
  const sheet = $('sheet'), fade = new ResizeObserver(() => {
    const end = parseFloat(getComputedStyle(sheet).paddingTop) + $('file').offsetHeight + text.offsetHeight;
    sheet.classList.toggle('cut-off', end > sheet.clientHeight);
  });
  fade.observe(sheet); fade.observe(text);

  if (still) return;
  gsap.registerPlugin(ScrollTrigger);
  const media = gsap.matchMedia();

  /* The three devices share one stage: together, then each in turn. */
  media.add('(min-width: 821px) and (min-height: 600px)', () => {
    const section = document.querySelector('.devices');
    section.classList.add('staged');
    const phone = '.duo', slab = '.slab', book = '.book', vw = n => () => innerWidth * n / 100, vh = n => () => innerHeight * n / 100;
    const says = ['.iphone .say', '.android .say', '.mac .say'];
    gsap.set(says, { autoAlpha: 0, y: 50 });
    gsap.set(book, { x: 0, y: vh(17), z: -260, scale: .74 });
    gsap.set(phone, { x: vw(-31), y: vh(20), scale: .74, rotationY: 16, zIndex: 2 });
    gsap.set(slab, { x: vw(31), y: vh(20), scale: .74, rotationY: -16, zIndex: 2 });
    gsap.set('.android', { zIndex: 2 }); gsap.set('.iphone', { zIndex: 3 }); gsap.set('.mac', { zIndex: 1 });

    const tl = gsap.timeline({ defaults: { ease: 'power2.inOut', duration: 1 },
      scrollTrigger: { trigger: '.stage', pin: true, scrub: .7, start: 'top top', end: '+=420%', invalidateOnRefresh: true } });
    const show = (s, at) => tl.to(s, { autoAlpha: 1, y: 0, duration: .55, ease: 'power3.out' }, at);
    const hide = (s, at) => tl.to(s, { autoAlpha: 0, y: -50, duration: .45, ease: 'power2.in' }, at);

    // iPhone
    tl.to('.devices-title', { autoAlpha: 0, y: -60, duration: .5 }, .25)
      .to(phone, { x: vw(16), y: 0, scale: 1.12, rotationY: -9 }, .3)
      .to(slab, { x: vw(47), y: vh(8), scale: .66, rotationY: -38 }, .3)
      .to(book, { x: vw(-6), y: vh(4), z: -900, scale: .6 }, .3)
      .to(book, { autoAlpha: 0, duration: .45, ease: 'none' }, .35);
    show(says[0], .95);
    tl.to(phone, { rotationY: 5, duration: .9, ease: 'none' }, 1.3);
    // Android swings in as the iPhone turns away behind it
    hide(says[0], 2.1);
    tl.to('.sky', { backgroundColor: '#9fe8d9' }, 2.2)
      .set('.android', { zIndex: 4 }, 2.6)
      .to(phone, { x: vw(-4), y: vh(-3), scale: .62, rotationY: 58 }, 2.2)
      .to(phone, { autoAlpha: 0, duration: .4, ease: 'none' }, 2.3)
      .to(slab, { x: vw(17), y: 0, scale: 1.1, rotationY: 10 }, 2.2);
    show(says[1], 2.9);
    tl.to(slab, { rotationY: -6, duration: .9, ease: 'none' }, 3.2);
    // The Mac rises from below
    hide(says[1], 4.0);
    tl.to('.sky', { backgroundColor: '#07474c' }, 4.1)
      .to(slab, { x: vw(46), y: vh(-6), scale: .6, rotationY: -55 }, 4.1)
      .to(slab, { autoAlpha: 0, duration: .35, ease: 'none' }, 4.15)
      .fromTo(book, { x: vw(17), y: vh(85), z: 0, scale: .9, rotationX: 38, autoAlpha: 1 }, { x: vw(17), y: vh(1), scale: 1, rotationX: 0, immediateRender: false, ease: 'power3.out', duration: 1.2 }, 4.2);
    show(says[2], 4.95);
    tl.to(book, { y: vh(-1), duration: 1, ease: 'none' }, 5.4);
    return () => section.classList.remove('staged');
  });

  // On phones each device rises as it arrives, and turns to face you.
  media.add('(max-width: 820px), (max-height: 599px)', () => {
    gsap.utils.toArray('.device').forEach(d => gsap.fromTo(d, { y: 70, rotationX: 14, transformPerspective: 1100 }, { y: 0, rotationX: 0, ease: 'none', scrollTrigger: { trigger: d, start: 'top 100%', end: 'top 45%', scrub: .5 } }));
  });

  // The “um” is the last thing to be marked.
  gsap.fromTo('.quote em', { backgroundSize: '0% 74%' }, { backgroundSize: '100% 74%', duration: .9, ease: 'expo.inOut', scrollTrigger: { trigger: '.quote', start: 'top 55%' } });
})();
