// Демо шага «Your line»: щелчок по слову — другое ударение или выделение интонацией (белая плашка),
// «Generate Take» — процент и дубль. Звука нет: это показ того, как устроено окно.
(function () {
  const ru = document.documentElement.lang === "ru";
  const T = ru
    ? { emph: "Выделить", unemph: "Снять выделение", gen: "Сделать дубль", take: "Дубль 1", again: "Еще дубль" }
    : { emph: "Emphasize", unemph: "Remove emphasis", gen: "Generate Take", take: "Take 1", again: "Another take" };
  const VOWELS = "аеёиоуыэюяaeiouy";
  // «+» перед ударной гласной, как у ESpeech; emph — выделено интонацией
  const LINES = {
    ru: [["Зам+ок", { alt: true }], " ", ["на"], " ", ["двер+и"], " ", ["сл+оман", { emph: true }], "."],
    en: [["I"], " ", ["told"], " ", ["you", { emph: true }], " ", ["to"], " ", ["wait"], " ", ["here"], "."],
  };
  const root = document.querySelector("[data-demo]");
  if (!root) return;
  const lineEl = root.querySelector(".line");
  const tabs = root.querySelectorAll(".seg button");
  const legend = root.querySelector(".legend");
  let lang = "ru", pop = null;

  const plain = (w) => w.replace(/\+/g, "");
  const vowelCount = (w) => [...plain(w).toLowerCase()].filter((c) => VOWELS.includes(c)).length;
  function options(w) {
    const p = plain(w), out = [];
    [...p].forEach((c, i) => { if (VOWELS.includes(c.toLowerCase())) out.push(p.slice(0, i) + "+" + p.slice(i)); });
    return out;
  }
  function styled(w) {
    const frag = document.createDocumentFragment();
    let mark = false;
    const many = vowelCount(w) > 1;
    for (const c of w) {
      if (c === "+") { mark = true; continue; }
      if (mark && many) {
        const s = document.createElement("span");
        s.className = "sv";
        s.textContent = c + "́";
        frag.appendChild(s);
      } else frag.appendChild(document.createTextNode(c));
      mark = false;
    }
    return frag;
  }
  function closePop() { if (pop) { pop.remove(); pop = null; } }

  function render(animate) {
    closePop();
    lineEl.textContent = "";
    lineEl.classList.toggle("intro-anim", !!animate);
    let n = 0;
    LINES[lang].forEach((tok) => {
      if (typeof tok === "string") { lineEl.appendChild(document.createTextNode(tok)); return; }
      const [w, o = {}] = tok;
      const b = document.createElement("button");
      b.type = "button";
      b.className = "word" + (o.emph ? " emph" : "");
      b.setAttribute("aria-haspopup", "menu");
      b.setAttribute("aria-label", plain(w) + (o.emph ? (ru ? ", с выделением" : ", emphasized") : ""));
      b.appendChild(styled(w));
      if (animate) {
        b.style.animationDelay = n * 90 + "ms";
        b.querySelectorAll(".sv").forEach((s) => (s.style.animationDelay = 700 + n * 120 + "ms"));
      }
      n++;
      b.addEventListener("click", (e) => { e.stopPropagation(); openPop(b, tok); });
      lineEl.appendChild(b);
    });
    legend.hidden = false;
  }

  function openPop(btn, tok) {
    closePop();
    const [w, o] = [tok[0], tok[1] || (tok[1] = {})];
    pop = document.createElement("div");
    pop.className = "pop";
    pop.setAttribute("role", "menu");
    if (lang === "ru" && vowelCount(w) > 1) {
      options(w).forEach((f) => {
        const it = document.createElement("button");
        it.type = "button";
        it.setAttribute("role", "menuitem");
        const lab = document.createElement("span");
        lab.appendChild(styled(f));
        it.appendChild(lab);
        if (f === w) { const ok = document.createElement("span"); ok.textContent = "✓"; ok.setAttribute("aria-hidden", "true"); it.appendChild(ok); }
        it.addEventListener("click", () => { tok[0] = f; render(false); });
        pop.appendChild(it);
      });
      pop.appendChild(document.createElement("hr"));
    }
    const em = document.createElement("button");
    em.type = "button";
    em.className = "em";
    em.setAttribute("role", "menuitem");
    em.textContent = o.emph ? T.unemph : T.emph;
    em.addEventListener("click", () => { o.emph = !o.emph; render(false); });
    pop.appendChild(em);
    root.appendChild(pop);
    const r = btn.getBoundingClientRect(), base = root.getBoundingClientRect();
    pop.style.left = Math.max(8, Math.min(r.left - base.left, base.width - pop.offsetWidth - 8)) + "px";
    pop.style.top = r.bottom - base.top + 6 + "px";
    pop.querySelector("button").focus();
  }

  document.addEventListener("click", (e) => { if (pop && !pop.contains(e.target)) closePop(); });
  document.addEventListener("keydown", (e) => { if (e.key === "Escape") closePop(); });
  tabs.forEach((t) => t.addEventListener("click", () => {
    lang = t.dataset.lang;
    tabs.forEach((x) => x.setAttribute("aria-pressed", String(x === t)));
    render(false);
  }));

  // дубль: процент, потом волна голоса персонажа
  const gen = root.querySelector(".gen"), pct = root.querySelector(".pct"), wave = root.querySelector(".wave");
  const bars = 42;
  for (let i = 0; i < bars; i++) wave.appendChild(document.createElement("i"));
  // цвет градиента иконки в точке t: голубой → фиолетовый → розовый
  const STOPS = [[0, [60, 200, 245]], [0.55, [139, 92, 246]], [1, [224, 75, 168]]];
  function mix(t) {
    const k = t <= STOPS[1][0] ? 0 : 1, [a, ca] = STOPS[k], [b, cb] = STOPS[k + 1], u = (t - a) / (b - a);
    return "rgb(" + ca.map((v, j) => Math.round(v + (cb[j] - v) * u)).join(",") + ")";
  }
  function shape(seed) {
    let s = seed;
    const rnd = () => ((s = (s * 9301 + 49297) % 233280) / 233280);
    [...wave.children].forEach((b, i) => {
      const env = Math.sin((i / bars) * Math.PI) ** 0.6;
      b.style.height = Math.round(4 + env * (8 + rnd() * 28)) + "px";
      b.style.setProperty("--c", mix(i / (bars - 1)));
    });
  }
  shape(7);
  let seed = 7;
  gen.addEventListener("click", () => {
    gen.disabled = true;
    wave.classList.remove("voiced");
    const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
    let p = 0;
    const tick = () => {
      p = Math.min(100, p + (reduce ? 100 : 3 + Math.random() * 6));
      pct.textContent = Math.round(p) + "%";
      if (p < 100) return setTimeout(tick, 70);
      seed += 13;
      shape(seed);
      wave.classList.add("voiced");
      pct.textContent = "0:03";
      gen.textContent = T.again;
      gen.disabled = false;
    };
    tick();
  });

  // копирование команд установки
  document.querySelectorAll(".copy").forEach((b) => b.addEventListener("click", async () => {
    const code = b.parentElement.querySelector("code").textContent;
    try { await navigator.clipboard.writeText(code); b.textContent = ru ? "Скопировано" : "Copied"; }
    catch { b.textContent = ru ? "Выделите и скопируйте" : "Select and copy"; }
    setTimeout(() => (b.textContent = ru ? "Копировать" : "Copy"), 1800);
  }));

  render(true);
  // если анимации не идут (фоновая вкладка, экономия энергии), строка все равно видна
  setTimeout(() => lineEl.classList.remove("intro-anim"), 2500);
})();
