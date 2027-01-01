(() => {
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const { rate, levels, lines } = RECORDING;
  const length = levels.length / rate;
  const $ = id => document.getElementById(id);
  const clock = t => `${Math.floor(t / 60)}:${String(Math.floor(t % 60)).padStart(2, '0')}`;

  /* The voice: fine threads that carry the recording's real loudness.
     Sound arrives from the right, is heard at the centre, and settles as it leaves. */
  const canvas = $('wave'), ctx = canvas.getContext('2d');
  let W = 0, H = 0, threads = 0, swell = 0;

  const levelAt = t => {
    t = ((t % length) + length) % length;
    const p = t * rate, i = Math.floor(p), a = levels[i % levels.length], b = levels[(i + 1) % levels.length];
    return a + (b - a) * (p - i);
  };
  // A little smoothing across time turns syllables into swells.
  const soft = t => (levelAt(t - .09) + 2 * levelAt(t - .04) + 3 * levelAt(t) + 2 * levelAt(t + .04) + levelAt(t + .09)) / 9;

  function size() {
    const ratio = Math.min(devicePixelRatio || 1, 1.75), box = canvas.getBoundingClientRect();
    W = box.width; H = box.height; threads = W < 700 ? 16 : 30;
    canvas.width = W * ratio; canvas.height = H * ratio;
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
  }

  function draw(t, clockTime) {
    ctx.clearRect(0, 0, W, H);
    const mid = W / 2, y0 = H / 2, seconds = W < 700 ? 3.4 : 6, step = W < 700 ? 3 : 6, height = W < 700 ? .3 : .43;
    const now = soft(t);
    swell += (now - swell) * .16;

    ctx.globalCompositeOperation = 'lighter';
    const halo = ctx.createRadialGradient(0, 0, 0, 0, 0, 1);
    halo.addColorStop(0, `rgba(120,255,232,${.07 + swell * .15})`); halo.addColorStop(.4, `rgba(31,199,176,${.03 + swell * .06})`); halo.addColorStop(1, 'rgba(31,199,176,0)');
    ctx.save(); ctx.translate(mid, y0); ctx.scale(W * .34, H * .46); ctx.fillStyle = halo; ctx.fillRect(-1, -1, 2, 2); ctx.restore();

    const ink = ctx.createLinearGradient(0, 0, W, 0);
    ink.addColorStop(0, 'rgba(31,199,176,0)'); ink.addColorStop(.2, 'rgba(31,170,170,.34)'); ink.addColorStop(.44, 'rgba(110,240,220,.6)');
    ink.addColorStop(.5, 'rgba(240,255,251,.95)'); ink.addColorStop(.57, 'rgba(98,226,214,.55)'); ink.addColorStop(.82, 'rgba(20,140,160,.26)'); ink.addColorStop(1, 'rgba(7,144,154,0)');
    ctx.strokeStyle = ink;

    // Shared across threads, so the recording is only read once per point.
    const points = [];
    for (let x = -step; x <= W + step; x += step) {
      const u = (x - mid) / mid, heard = soft(t + u * seconds / 2);
      const focus = Math.exp(-u * u * 7), settle = u < 0 ? .22 + .78 * Math.exp(u * 3.2) : .34 + .66 * Math.exp(-u * 1.5);
      points.push([x, u, (heard * (.3 + .7 * focus) * settle + .018) * H * height]);
    }
    for (let k = 0; k < threads; k++) {
      const v = k / (threads - 1) * 2 - 1, drift = clockTime * (.5 + .16 * Math.sin(k * 1.7));
      ctx.globalAlpha = .2 + .5 * (1 - Math.abs(v)) ** 1.6;
      ctx.lineWidth = Math.abs(v) < .08 ? 1.7 : .9;
      ctx.beginPath();
      points.forEach(([x, u, a], i) => {
        const bend = Math.sin(u * 9 + drift * 1.6 + v * 2.1) * .55 + Math.sin(u * 21 - drift * 2.3 + v * 3.4) * .3 + Math.sin(u * 3.1 + drift + k) * .15;
        const y = y0 + a * (v * .72 + bend * (1 - Math.abs(v) * .35));
        i ? ctx.lineTo(x, y) : ctx.moveTo(x, y);
      });
      ctx.stroke();
    }
    ctx.globalAlpha = 1; ctx.globalCompositeOperation = 'source-over';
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
  if (still) { swell = .7; draw(1.35, 2); } else {
    gsap.ticker.add((_, delta) => {
      if (!playing || !inView) return;
      t += Math.min(delta, 60) / 1000;
      if (t >= length + .6) { t = 0; shown = -1; }
      draw(t, gsap.ticker.time); speak(Math.min(t, length));
    });
    new IntersectionObserver(([e]) => { inView = e.isIntersecting; }).observe(canvas);
    $('motion').onclick = e => {
      playing = !playing;
      e.currentTarget.classList.toggle('off', !playing);
      e.currentTarget.querySelector('span').textContent = playing ? 'Pause' : 'Play';
    };
  }
  let resizing; addEventListener('resize', () => { clearTimeout(resizing); resizing = setTimeout(() => { size(); if (still || !playing) draw(still ? 1.35 : t, 2); }, 120); });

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
