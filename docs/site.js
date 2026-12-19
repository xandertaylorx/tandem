const $ = id => document.getElementById(id);
// The calculator and the list of controls point at each other.
const keys = ['AC:All Clear', '±:Change Sign', '%:Percent', '÷:Divide', '7', '8', '9', '×:Multiply', '4', '5', '6', '−:Subtract', '1', '2', '3', '+:Add'];
const lines = [['q', 'APP Calculator | WINDOW Calculator'], ['q', '1 text ="84" @118,70']];
keys.forEach((k, i) => {
  const [sign, label = sign] = k.split(':'), n = i + 2, el = document.createElement('button');
  el.setAttribute('aria-label', 'Show '+label+' on the screen map');
  el.textContent = sign; el.dataset.n = n; if (i % 4 === 3) el.className = 'op'; $('keys').append(el);
  lines.push(['', `${n} button "${label}" @${38 + i % 4 * 54},${136 + (i >> 2) * 54}`, n]);
});

for (const [c, t, n] of lines) { const el = document.createElement('span'); el.className = c; el.textContent = t; if (n) el.dataset.n = n; $('map').append(el); }
function light(number) {
  document.querySelectorAll('[data-n]').forEach(el => el.classList.toggle('on', el.dataset.n === String(number)));
  const map = $('map'), row = map.querySelector('.on');
  if (row) {
    const offset = row.getBoundingClientRect().top - map.getBoundingClientRect().top;
    if (offset < 0 || offset + row.offsetHeight > map.clientHeight) map.scrollTop += offset - map.clientHeight / 2;
  }
}
document.querySelectorAll('[data-n]').forEach(el => {
  el.onpointerenter = el.onfocus = el.onclick = () => light(el.dataset.n);
});
light(6);

$('copy').onclick = async () => {
  try { await navigator.clipboard.writeText($('cmd').textContent); $('copy').textContent = 'Copied'; }
  catch { getSelection().selectAllChildren($('cmd')); $('copy').textContent = 'Press ⌘C'; }
  setTimeout(() => $('copy').textContent = 'Copy', 1800);
};

// The visitor makes both choices. No desktop, microphone or account access.
const grid = $('cells'), path = [];
const cells = Array.from({length:9}, (_, i) => {
  const button = document.createElement('button');
  const label = document.createElement('span');
  label.textContent = i+1;
  button.append(label);
  button.onclick = () => pickCell(i);
  grid.append(button);
  return button;
});
function pickCell(i) {
  if (path.length >= 2) return;
  path.push(i);
  showGrid();
  if(path.length===2) $('grid-back').focus({preventScroll:true});
}
function showGrid() {
  const [first,second] = path;
  const done = path.length===2;
  const x = n => n%3, y = n => Math.floor(n/3);
  const pos = n => n*100/3+'%';
  grid.hidden = done;
  grid.classList.toggle('narrow', path.length>0);
  grid.style.left = pos(first===undefined?0:x(first));
  grid.style.top = pos(first===undefined?0:y(first));
  cells.forEach((cell,i)=>cell.setAttribute('aria-label',(path.length?'Click grid ':'Zoom into grid ')+(i+1)));
  $('grid-back').disabled=!path.length;
  $('pinpoint').hidden=!done;
  if(done) {
    $('pinpoint').style.left = pos(x(first)+(x(second)+.5)/3);
    $('pinpoint').style.top = pos(y(first)+(y(second)+.5)/3);
  }
  const words = ['“Show grid”'];
  if(path.length) words.push('“Grid '+(first+1)+'”');
  if(done) words.push('“Click grid '+(second+1)+'”');
  $('grid-words').textContent = words.join('  →  ');
}
grid.onkeydown = event => {
  if (!event.altKey && !event.metaKey && !event.ctrlKey && /^[1-9]$/.test(event.key)) {
    event.preventDefault();
    pickCell(Number(event.key)-1);
  }
};
$('grid-back').onclick = () => {
  const last = path.pop();
  showGrid();
  cells[last]?.focus({preventScroll:true});
};
$('grid-reset').onclick = () => { path.length=0; showGrid(); };
showGrid();

function review(choice) {
  const active = choice===null;
  document.querySelector('.ask .hint').textContent = active ? 'Waiting for you' : 'Demo complete';
  $('approval-demo').querySelector('p').textContent = active ? 'Click “Delete” in Finder?' :
    choice ? 'Demo file moved to the Trash.' : 'The demo file stayed in place.';
  $('allow').hidden=$('deny').hidden=!active;
  $('reset-review').hidden=active;
  $(active?'allow':'reset-review').focus({preventScroll:true});
}
$('allow').onclick = () => review(true);
$('deny').onclick = () => review(false);
$('reset-review').onclick = () => review(null);
