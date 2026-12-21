// The four examples are local illustrations. Every frame is derived from playback
// time, including on reverse seeks. Mail has one additional input, the viewer's choice.
(() => {
  const el = id => document.getElementById(id);
  const stage = el('scene'), slider = el('timeline'), cursor = el('pointer');
  const tabs = [...document.querySelectorAll('.tabs [role=tab]')];
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const gate = 6.5;
  let current, seconds = 0, playing = false, visible = false, lastTick = 0, frame = 0, decision = '';
  const clamp = n => Math.max(0, Math.min(n, 1));
  const ramp = (a,b) => clamp((seconds-a)/(b-a));
  function ease(a,b) {
    const x = ramp(a,b);
    return x*x*(3-2*x);
  }
  const mix = (a,b,k) => a+(b-a)*k;
  function type(id, words, start, end) {
    const node = el(id);
    const text = words.slice(0,Math.round(words.length*ramp(start,end)));
    if (node.textContent !== text) node.textContent = text;
    node.classList.toggle('typing', seconds >= start && seconds < end);
  }
  function status(text) {
    if (el('ptext').textContent !== text) el('ptext').textContent = text;
  }
  function bounds(node) {
    const a = node.getBoundingClientRect(), b = stage.getBoundingClientRect();
    return {left:a.left-b.left, top:a.top-b.top, width:a.width, height:a.height};
  }
  function at(node, x=.5, y=.5) {
    const r = bounds(typeof node === 'string' ? el(node) : node);
    return [r.left+x*r.width,r.top+y*r.height];
  }
  const home = () => at(stage,.89,.82);
  function point([x,y],click=0) {
    const size = 1 - .22*click;
    cursor.style.transform = 'translate3d('+x+'px,'+y+'px,0) scale('+size+')';
  }
  function move(a,b,start,end,click=false) {
    const k = ease(start,end);
    const press = click ? clamp(1-Math.abs(seconds-end-.08)/.12) : 0;
    const bend = Math.sin(k*Math.PI)*Math.min(28, Math.abs(b[0]-a[0])*.08);
    point([mix(a[0],b[0],k),mix(a[1],b[1],k)-bend],press);
  }
  const midway = (a,b) => seconds>=a && seconds<b;
  const cover = stage.querySelector('.cover');
  const demos = {
    slides: {
      app:'Keynote', duration:9,
      summary:'Center a title and add a subtitle in Keynote.',
      description:'The orange cursor drags Dune Studies to the center of the photograph, inserts a text box and types a subtitle.',
      render(t) {
        const title = el('cover-title'), k = ease(2.15,3.3);
        title.style.left = mix(38,50,k)+'%';
        title.style.top = mix(38,46,k)+'%';
        title.classList.toggle('selected',midway(1.86,3.7));
        el('guide').hidden = !midway(3.17,3.73);
        el('insert').classList.toggle('pressed',midway(4.55,4.82));
        type('subline','A field guide to the Namib Desert',5.5,7.2);
        status(t<3.75 ? 'Center the title and add a subtitle.' :
          t<7.45 ? 'Adding a subtitle…' : 'Title centered and subtitle added.');
        const start = at(cover,.86,.82), text = at(title,.68,.67);
        const tool = at('insert'), base = at(cover,.5,.65);
        if(t<2.15) move(start,text,1,1.86,true);
        else if(t<3.75) point(text,1-k);
        else if(t<4.82) move(text,tool,3.75,4.57,true);
        else if(t<5.55) move(tool,base,4.82,5.45,true);
        else if(t<7.3) move(base,at(cover,.83,.81),5.55,6.25);
        else move(at(cover,.83,.81),home(),7.3,8.16);
      }
    },
    budget: {
      app:'Numbers',duration:7,
      summary:'Spot a budget overrun and mark it on the sheet.',
      description:'Tandem highlights the photography spend of $2,040 and circles the $240 overrun. The combined budget is still $285 under plan.',
      render(t) {
        status(t<4.6 ? 'Which category went over budget?' : 'Photography went over by $240.');
        el('actual').style.setProperty('--lit',ease(1.9,2.55)*100+'%');
        const hit = at('actual',.94,.75);
        const r = bounds(el('over')), cx=r.left+r.width/2, cy=r.top+r.height/2;
        const a = r.width*.73, b = r.height*.92;
        function onCircle(k) {
          const angle = -1.9+k*6.83;
          return [cx+a*Math.cos(angle)*(1+k*.065),cy+b*Math.sin(angle)-Math.cos(angle)*b*.14];
        }
        const path = el('circle');
        const line = Array.from({length:61},(_,i)=>onCircle(i/60).join(',')).join(' L');
        path.setAttribute('d','M'+line);
        const k = ease(3.25,4.22);
        path.style.strokeDashoffset = 1-k;
        el('annotation').style.clipPath='inset(-25% '+((1-ease(4.45,5.65))*100)+'% -25% 0)';
        if(t<2.55) move(home(),hit,.97,1.9);
        else if(t<3.25) move(hit,onCircle(0),2.55,3.25);
        else if(t<4.22) point(onCircle(k));
        else move(onCircle(1),at(el('over'),1.36,1.85),4.22,4.88);
      }
    },
    notes: {
      app:'Notes', duration:8,
      summary:'Change the day of a shoot and emphasize it by voice.',
      description:'As the voice request appears, Tandem selects Monday, replaces it with Friday and formats the new day in bold.',
      render(t) {
        const words = 'Change Monday to Friday and bold it.'.split(' ');
        status(t<.3 ? 'Listening…' : t<3.2 ? words.slice(0,1+Math.floor(ramp(.3,2.68)*6)).join(' ') :
          t<6.55 ? 'Updating the shoot date…' : 'Friday is now in bold.');
        el('wave').hidden = t>=3.2;
        [...el('wave').children].forEach((bar,i)=>{
          bar.style.transform = 'scaleY('+(.22+Math.abs(Math.sin(t*9+i*2))*.72)+')';
        });
        const day = el('day');
        if(t<3.95) { if(day.textContent!=='Monday') day.textContent='Monday'; day.classList.remove('typing'); }
        else type('day','Friday',3.95,4.48);
        day.classList.toggle('selected',midway(3.2,3.95)||midway(4.76,6.18));
        day.classList.toggle('bold',t>=5.82);
        el('format').classList.toggle('pressed',midway(5.72,6.08));
        const before = at(day,0,.8), after = at(day,1,.8);
        const tool = at('format');
        if(t<3.2) move(home(),before,2.24,3.2);
        else if(t<3.95) move(before,after,3.2,3.52);
        else if(t<4.76) point(after);
        else if(t<6.15) move(after,tool,4.88,5.8,true);
        else move(tool,home(),6.15,6.93);
      }
    },
    mail: {
      app:'Mail',duration:9,
      summary:'Review a reply and decide whether to send it in the demo.',
      description:'Tandem drafts a response to Maya and waits for you to approve it or keep the draft. No email leaves this page.',
      render(t) {
        const sent = decision==='send', responded = t>=gate && decision;
        status(t<2.3 ? 'Tell Maya Friday at 10 works for me.' :
          t<gate ? 'Drafting a reply to Maya…' : !responded ? 'Waiting for you' :
          !sent ? 'Reply saved as a draft.' : t<7.25 ? 'Sending…' : 'Reply sent to Maya.');
        const reply = at('reply');
        el('reply').classList.toggle('pressed',midway(2.05,2.32));
        el('compose').style.opacity=ramp(2.15,2.48);
        type('typed','Friday at 10 works for me. See you then!',2.84,4.97);
        const sendLabel = responded && !sent ? 'Draft saved' : t>=7.25 && sent ? 'Sent ✓' : 'Send';
        if(el('send').textContent!==sendLabel) el('send').textContent=sendLabel;
        el('send').classList.toggle('saved',!!responded && !sent);
        const send = at('send',.72,.73);
        const body = at('compose',.15,.35);
        if(t<2.32) move(home(),reply,1.16,2.08,true);
        else if(t<3) move(reply,body,2.32,2.92,true);
        else if(t<4.85) move(body,at('compose',.78,.59),3,3.78);
        else if(!responded || t<7.25 && sent) move(at('compose',.78,.59),send,4.85,5.84);
        else move(send,home(),sent?7.25:6.5,8);
      }
    }
  };

  const format = n => '0:'+String(Math.floor(n)).padStart(2,'0');
  const waiting = () => current===demos.mail && !decision && seconds>=gate;
  function draw() {
    if (waiting()) { seconds=gate; playing=false; }
    if (seconds>=current.duration) { seconds=current.duration; playing=false; }
    current.render(seconds);
    const paused = waiting();
    if (paused && el('decision').hidden) el('notice').textContent='Choose Go ahead or Keep draft in the simulated Mail window.';
    el('decision').hidden=!paused;
    el('toggle-play').disabled=paused;
    const action = paused?'Waiting for your choice':playing?'Pause demo':'Play demo';
    if (el('toggle-play').getAttribute('aria-label')!==action) {
      el('toggle-play').setAttribute('aria-label',action);
      el('toggle-icon').setAttribute('href',playing?'#pause':'#play');
    }
    slider.value=Math.round(seconds/current.duration*1000);
    slider.style.setProperty('--pos',slider.value/10+'%');
    slider.setAttribute('aria-valuetext',seconds.toFixed(1)+' of '+current.duration+' seconds');
    const time = format(seconds)+' / '+format(current.duration);
    if (el('time').textContent!==time) el('time').textContent=time;
  }
  function tick(now) {
    if(lastTick) seconds+=Math.min((now-lastTick)/1000,.1);
    lastTick=now;
    draw();
    if (playing) frame=requestAnimationFrame(tick);
  }
  function sync() {
    cancelAnimationFrame(frame);
    lastTick=0;
    draw();
    if(visible && playing && !document.hidden) frame=requestAnimationFrame(tick);
  }
  function choose(tab,focus=false) {
    tabs.forEach(x=>{
      x.setAttribute('aria-selected',x===tab);
      x.tabIndex=x===tab ? 0 : -1;
    });
    const name=tab.id.slice(2);
    current=demos[name];
    stage.setAttribute('aria-labelledby',tab.id);
    stage.querySelectorAll('[data-scene]').forEach(w=>w.hidden=w.dataset.scene!==name);
    el('circle').style.strokeDashoffset=1;
    el('circle').removeAttribute('d');
    el('app-name').textContent=current.app;
    el('summary').textContent=current.summary;
    el('desc').textContent=current.description;
    el('notice').textContent='';
    el('wave').hidden=true;
    decision='';
    playing=!reduced.matches;
    seconds=playing?0:current.duration;
    if(focus) tab.focus({preventScroll:true});
    sync();
  }
  function replay() {
    decision='';
    seconds=0;
    playing=true;
    sync();
  }
  function toggle(){
    if(waiting()) { el('yes').focus(); return; }
    if(seconds>=current.duration) return replay();
    playing=!playing;
    sync();
  }
  tabs.forEach((tab,i)=>{
    tab.onclick=()=>choose(tab);
    tab.onkeydown=e=>{
      const index={ArrowLeft:(i+tabs.length-1)%tabs.length,ArrowRight:(i+1)%tabs.length,Home:0,End:tabs.length-1}[e.key];
      if(index!==undefined){e.preventDefault();choose(tabs[index],true);}
    };
  });
  el('next').onclick=()=>choose(tabs[(tabs.findIndex(t=>t.tabIndex===0)+1)%tabs.length]);
  el('toggle-play').onclick=toggle;
  el('replay').onclick=replay;
  stage.onkeydown=e=>{
    if(e.target===stage && e.key===' '){e.preventDefault();toggle();}
  };
  slider.oninput=()=>{
    playing=false;
    seconds=Number(slider.value)/1000*current.duration;
    if(seconds<gate) decision='';
    sync();
  };
  function decide(value) {
    decision=value;
    playing=!reduced.matches;
    if(!playing) seconds=current.duration;
    el('notice').textContent=value==='send'?'Demo reply sent.':'Demo reply kept as a draft.';
    sync();
    stage.focus({preventScroll:true});
  }
  el('yes').onclick=()=>decide('send');
  el('no').onclick=()=>decide('save');
  choose(tabs[0]);
  new IntersectionObserver(([entry])=>{
    visible=entry.isIntersecting;
    sync();
  }).observe(stage);
  new ResizeObserver(draw).observe(stage);
  document.fonts.ready.then(draw);
  document.addEventListener('visibilitychange',sync);
  reduced.addEventListener('change',()=>choose(tabs.find(t=>t.tabIndex===0)));
})();
