(() => {
  const roll = document.querySelector('[data-roll]');
  const track = roll.querySelector('.staff-track');
  const fin = roll.querySelector('.fin');
  const toggle = document.querySelector('[data-roll-toggle]');
  const speed = 30;

  if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
    roll.classList.add('rolling');
    document.querySelector('[data-roll-controls]').hidden = false;
    let y = 0, playing = true, held = false, last = 0;
    const end = () => Math.max(0, track.scrollHeight - roll.clientHeight);
    const show = (on) => { playing = on; toggle.textContent = on ? toggle.dataset.pause : toggle.dataset.play; };
    const frame = (time) => {
      const dt = last ? Math.min(time - last, 50) / 1000 : 0;
      last = time;
      if (playing && !held) y += speed * dt;
      y = Math.min(y, end());
      track.style.transform = `translateY(${-y}px)`;
      fin.classList.toggle('lit', y >= end() - 40);
      requestAnimationFrame(frame);
    };
    roll.addEventListener('pointerenter', () => { held = true; });
    roll.addEventListener('pointerleave', () => { held = false; });
    roll.addEventListener('focusin', () => { held = true; });
    roll.addEventListener('focusout', () => { held = false; });
    roll.addEventListener('wheel', (e) => {
      const next = Math.max(0, Math.min(end(), y + e.deltaY));
      if (next === y) return;
      e.preventDefault();
      y = next;
    }, { passive: false });
    toggle.addEventListener('click', () => show(!playing));
    document.querySelector('[data-roll-restart]').addEventListener('click', () => { y = 0; show(true); });
    requestAnimationFrame(frame);
  } else {
    fin.classList.add('lit');
  }

  const find = document.querySelector('[data-find]');
  const people = [...document.querySelectorAll('[data-people] > li')];
  find.hidden = false;
  find.addEventListener('input', () => {
    const q = find.value.trim().toLowerCase();
    for (const p of people) p.hidden = !p.dataset.name.includes(q);
  });
})();
