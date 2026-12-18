const $ = id => document.getElementById(id);
const scene = $('scene'), calm = matchMedia('(prefers-reduced-motion: reduce)');
let run = 0;
// Where your own cursor waits, clear of the window.
const rest = () => scene.clientHeight - (scene.clientWidth < 700 ? 33 : 90);

// Each example is a short script. Starting another one makes the old script stop at its next pause.
const scenes = {
  do: {
    text: 'Asked to tell Maya that Thursday works, Tandem opens a reply and types it, then asks before pressing Send.',
    async play(s) {
      await s.ask('Tell Maya Thursday works');
      s.status('Click “Reply”'); await s.move('it', 'reply'); await s.press('reply');
      $('compose').classList.add('in'); await s.wait(350);
      s.status('Type the message'); await s.move('it', 'compose', .25, .75);
      await s.type($('typed'), 'Thursday at 10 works for me. See you then.', 22);
      await s.move('it', 'send');
      $('pq').textContent = 'Click “Send” in Mail?'; $('panel').classList.add('open'); s.status('Waiting for you');
      await s.wait(900); await s.move('you', 'yes'); await s.wait(250); await s.press('yes');
      $('panel').classList.remove('open'); await s.press('send'); $('send').textContent = 'Sent';
      s.idle(); await s.move('you', null);
    }
  },
  show: {
    text: 'Asked which month went over budget, Tandem circles October on the screen and writes the amount beside it.',
    async play(s) {
      await s.ask('Which month went over budget?');
      s.status('Circle October'); await s.move('it', 'over', 1.25, .2);
      s.circle('over'); await s.wait(800);
      s.write('over', '$240 over'); await s.wait(650); await s.move('it', 'over', 2.2, 2.3); s.idle();
    }
  },
  talk: {
    text: 'Asked aloud to scroll down and highlight the total, Tandem scrolls the invoice and highlights it.',
    async play(s) {
      $('pbtn').classList.add('on'); s.status('Listening…'); s.listen(true); await s.wait(700);
      let heard = '';
      for (const w of 'Scroll down and highlight the total'.split(' ')) { heard += (heard && ' ') + w; s.status(heard, true); await s.wait(210); }
      s.listen(false); await s.wait(300);
      const d = $('scroll'); s.status('Scroll down');
      d.style.transform = `translateY(-${Math.max(0, d.scrollHeight - d.parentElement.clientHeight + 64)}px)`; await s.wait(50);
      await Promise.allSettled(d.getAnimations().map(a => a.finished)); await s.wait(150);
      s.status('Highlight “Total”'); await s.move('it', 'total', .05, .9); $('total').classList.add('lit'); await s.wait(500); s.idle();
    }
  },
  play: {
    text: 'In a camera window, Tandem puts a name badge on the player, counts down, makes its own pick, reads the hand and updates the score.',
    async play(s) {
      const pop = t => { $('call').textContent = t; if (!calm.matches && t) $('call').animate([{ transform: 'scale(.5)', opacity: 0 }, { transform: 'scale(1.08)', opacity: 1, offset: .6 }, { transform: 'none' }], 260); };
      await s.ask('Rock paper scissors, first to two');
      s.status('Watching'); $('badge').classList.add('in'); await s.wait(400); $('score').classList.add('in'); await s.wait(600);
      $('fist').classList.add('pump');
      for (const t of ['3', '2', '1']) { pop(t); await s.wait(650); }
      $('fist').classList.remove('pump'); $('fist').textContent = '✌🏽'; pop('Tandem: rock ✊'); await s.wait(1500);
      pop('Rock beats scissors'); $('score').textContent = 'Sam 1 · Tandem 2'; await s.wait(1600);
      pop('Tandem wins 2–1'); s.idle();
    }
  }
};

function player(id) {
  const alive = () => { if (id !== run) throw 'stopped'; };
  const wait = async ms => { if (!calm.matches) await new Promise(r => setTimeout(r, ms)); alive(); };
  const box = el => {
    const a = $(el).getBoundingClientRect(), b = scene.getBoundingClientRect();
    return { x: a.left - b.left, y: a.top - b.top, w: a.width, h: a.height };
  };
  const status = (t, plain) => { $('ptext').textContent = t; $('ptext').classList.toggle('hint', !plain); };
  const type = async (el, text, ms) => { for (const c of text) { el.textContent += c; await wait(ms); } };
  const stopIcon = on => { $('pbtn').classList.toggle('on', on); $('pbtn').innerHTML = on ? '<i></i>' : '<svg><use href="#mic"/></svg>'; };
  let hum;
  return {
    wait, status, type,
    async ask(t) { await wait(500); $('ptext').textContent = ''; $('ptext').classList.remove('hint'); await type($('ptext'), t, 34); await wait(350); stopIcon(true); },
    idle() { status('What should I do?'); stopIcon(false); },
    async move(who, el, fx = .55, fy = .6) {
      const r = el ? box(el) : { x: scene.clientWidth - 70, y: rest(), w: 0, h: 0 };
      $(who).style.transform = `translate(${Math.min(r.x + r.w * fx, scene.clientWidth - 34)}px,${r.y + r.h * fy}px)`; await wait(800);
    },
    async press(el) { $(el).classList.add('hit'); await wait(160); $(el).classList.remove('hit'); await wait(120); },
    circle(el) {
      const r = box(el), cx = r.x + r.w / 2, cy = r.y + r.h / 2, a = r.w / 2 + 16, b = r.h / 2 + 11, pts = [];
      // A hand never closes a circle where it started.
      for (let i = 0; i <= 44; i++) { const t = -2 + i / 44 * 6.9, k = 1 + .07 * i / 44; pts.push(`${(cx + a * k * Math.cos(t)).toFixed(1)} ${(cy + b * k * Math.sin(t)).toFixed(1)}`); }
      const p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
      p.setAttribute('d', 'M' + pts.join('L')); $('ink').append(p);
      const n = p.getTotalLength();
      if (!calm.matches) p.animate([{ strokeDasharray: n, strokeDashoffset: n }, { strokeDasharray: n, strokeDashoffset: 0 }], { duration: 700, easing: 'ease-out' });
    },
    write(el, text) {
      const r = box(el), h = $('hand'); h.textContent = text;
      const room = scene.clientWidth - (r.x + r.w + 28) > h.offsetWidth + 12;
      h.style.left = (room ? r.x + r.w + 28 : r.x - 26 - h.offsetWidth) + 'px'; h.style.top = r.y - (room ? 4 : 0) + 'px';
      if (!calm.matches) h.animate([{ clipPath: 'inset(-20% 100% -20% 0)' }, { clipPath: 'inset(-20% -5% -20% 0)' }], { duration: 600 });
    },
    listen(on) {
      clearInterval(hum); $('pbtn').style.boxShadow = '';
      if (on && !calm.matches) hum = setInterval(() => id !== run ? (clearInterval(hum), $('pbtn').style.boxShadow = '') : $('pbtn').style.boxShadow = `0 0 0 ${2 + Math.random() * 7}px #10100f1f`, 110);
      if (!on) stopIcon(true);
    }
  };
}

async function play(name) {
  const id = ++run, s = player(id);
  scene.classList.add('quick');
  document.querySelectorAll('.win').forEach(w => w.hidden = w.dataset.scene !== name);
  $('compose').classList.remove('in'); $('panel').classList.remove('open'); $('total').classList.remove('lit');
  $('typed').textContent = $('hand').textContent = ''; $('send').textContent = 'Send'; $('ink').replaceChildren(); $('scroll').style.transform = '';
  $('badge').classList.remove('in'); $('score').classList.remove('in'); $('score').textContent = 'Sam 1 · Tandem 1'; $('call').textContent = ''; $('fist').textContent = '✊🏽'; $('fist').classList.remove('pump');
  $('pbtn').style.boxShadow = ''; s.idle();
  const w = scene.clientWidth;
  $('it').style.transform = `translate(${w * .5 - 186}px,84px)`; $('you').style.transform = `translate(${w - 70}px,${rest()}px)`;
  $('desc').textContent = scenes[name].text;
  void scene.offsetWidth; scene.classList.remove('quick');
  try { await scenes[name].play(s); } catch (e) { if (e !== 'stopped') throw e; }
}

const tabs = [...document.querySelectorAll('[role=tab]')];
let current = 'do';
function choose(t, focus) {
  tabs.forEach(x => { x.setAttribute('aria-selected', x === t); x.tabIndex = x === t ? 0 : -1; });
  scene.setAttribute('aria-labelledby', t.id); current = t.id.slice(2); if (focus) t.focus(); play(current);
}
tabs.forEach((t, i) => {
  t.onclick = () => choose(t);
  t.onkeydown = e => { const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key]; if (d) { e.preventDefault(); choose(tabs[(i + d + tabs.length) % tabs.length], true); } };
});
$('replay').onclick = () => play(current);
let width = innerWidth; addEventListener('resize', () => { if (innerWidth !== width) { width = innerWidth; play(current); } });
new IntersectionObserver((e, o) => { if (e[0].isIntersecting) { o.disconnect(); play(current); } }, { threshold: .35 }).observe(scene);

// The calculator and the list of controls point at each other.
const keys = ['AC:All Clear', '±:Change Sign', '%:Percent', '÷:Divide', '7', '8', '9', '×:Multiply', '4', '5', '6', '−:Subtract', '1', '2', '3', '+:Add'];
const lines = [['q', 'APP Calculator | WINDOW Calculator'], ['q', '1 text ="84" @118,70']];
keys.forEach((k, i) => {
  const [sign, label = sign] = k.split(':'), n = i + 2, el = document.createElement('span');
  el.textContent = sign; el.dataset.n = n; if (i % 4 === 3) el.className = 'op'; $('keys').append(el);
  if (i < 9) lines.push(['', `${n} button "${label}" @${38 + i % 4 * 54},${136 + (i >> 2) * 54}`, n]);
});
lines.push(['q', '…']);
for (const [c, t, n] of lines) { const el = document.createElement('span'); el.className = c; el.textContent = t; if (n) el.dataset.n = n; $('map').append(el); }
const light = n => document.querySelectorAll('[data-n]').forEach(x => x.classList.toggle('on', x.dataset.n === String(n)));
document.querySelectorAll('[data-n]').forEach(x => { x.onpointerenter = () => light(x.dataset.n); }); light(6);

$('copy').onclick = async () => {
  try { await navigator.clipboard.writeText($('cmd').textContent); $('copy').textContent = 'Copied'; }
  catch { getSelection().selectAllChildren($('cmd')); $('copy').textContent = 'Press ⌘C'; }
  setTimeout(() => $('copy').textContent = 'Copy', 1800);
};
