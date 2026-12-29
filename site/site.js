/* Phuket King website: shared header behaviour and live data from the app (packages, prices, timetable). */
/* never over plain http */
if(location.protocol==='http:'&&!/^(localhost|127\.|\[::1\])/.test(location.hostname)) location.replace('https:'+location.href.slice(5));
(function(){
'use strict';
var FN='https://jijnshwduhgegacfvpkh.supabase.co/functions/v1/site';
var WA='66969076150';
/* referral links: ?ref=<code> is remembered with the time of the click, and the booking and buying pages send both.
   The server decides if it still counts (Affiliates, how many days a link counts). A few seconds later the code is taken
   out of the address bar, so a copied or shared address does not carry someone else's code. */
(function(){ try{ var m=location.search.match(/[?&]ref=([A-Za-z0-9-]{2,30})(?:&|$)/); if(!m) return;
  localStorage.setItem('pk_ref',JSON.stringify({c:m[1].toLowerCase(),t:Date.now()}));
  setTimeout(function(){ try{ var u=new URL(location.href); u.searchParams.delete('ref'); history.replaceState(history.state,'',u.pathname+(u.search||'')+u.hash); }catch(e){} },4000); }catch(e){} })();
window.PKREF=function(){ try{ var x=JSON.parse(localStorage.getItem('pk_ref')||'null'); if(x&&x.c&&Date.now()-x.t<730*864e5) return x.c; }catch(e){} return null; };
window.PKREFAT=function(){ try{ var x=JSON.parse(localStorage.getItem('pk_ref')||'null'); if(x&&x.t) return new Date(x.t).toISOString(); }catch(e){} return null; };
window.PK={
  /* on the live website, blog posts and app pages have their own short address (www.phuketking.com/slug) */
  live:/^(www\.|new\.)?phuketking\.com$|\.pages\.dev$/.test(location.hostname),
  postUrl:function(s){ return this.live?'/'+s:'post.html?p='+encodeURIComponent(s); },
  pageUrl:function(s){ return this.live?'/'+s:'page.html?p='+encodeURIComponent(s); },
  thb:function(n){ return Number(n).toLocaleString('en-US')+' THB'; },
  wa:function(text){ return 'https://wa.me/'+WA+'?text='+encodeURIComponent(text); },
  data:function(){ if(!this._d) this._d=fetch(FN).then(function(r){ return r.json(); }).then(function(d){ if(d&&d.error) throw new Error(d.error); return d; }); return this._d; },
  el:function(tag,cls,html){ var e=document.createElement(tag); if(cls) e.className=cls; if(html!=null) e.innerHTML=html; return e; },
  esc:function(s){ return String(s==null?'':s).replace(/[&<>"']/g,function(c){ return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]; }); },
  // Monday is day 0 in the app
  weekday:function(){ return (new Date(Date.now()+7*3600e3).getUTCDay()+6)%7; },
  nowHM:function(){ return new Date(Date.now()+7*3600e3).toISOString().slice(11,16); },
  // read published blog posts (public, read only)
  rest:function(path){ return fetch('https://jijnshwduhgegacfvpkh.supabase.co/rest/v1/'+path,{headers:{apikey:'sb_publishable_Y-ecbe3vlPAa6QipGHD1zQ_W-sh8V4i'}}).then(function(r){ if(!r.ok) throw new Error('load'); return r.json(); }); },
  date:function(d){ return d?new Date(d+'T00:00:00Z').toLocaleDateString('en-GB',{day:'numeric',month:'long',year:'numeric',timeZone:'UTC'}):''; },
  // blog text to HTML. Everything is escaped first, so only these simple marks become formatting:
  // ## heading, ### small heading, - list, 1. numbered list, > quote, ![caption](photo link), ![caption](video link: YouTube or .mp4), **bold**, *italic*, [text](link)
  md:function(text){
    var esc=window.PK.esc, okUrl=function(u){ return /^(https:\/\/|mailto:|\/|#|[a-z0-9-]+\.html)/i.test(u)?u:null; };
    function inl(t){ return esc(t).replace(/\[([^\]]+)\]\(([^)\s]+)\)/g,function(m,a,u){ u=okUrl(u.replace(/&amp;/g,'&')); if(!u) return a; var ext=/^https:/.test(u)&&u.indexOf('phuketking')<0; return '<a href="'+esc(u)+'"'+(ext?' target="_blank" rel="noopener"':'')+'>'+a+'</a>'; })
      .replace(/\*\*([^*]+)\*\*/g,'<strong>$1</strong>').replace(/\*([^*\n]+)\*/g,'<em>$1</em>').replace(/\n/g,'<br>'); }
    return String(text||'').replace(/\r/g,'').split(/\n\s*\n/).map(function(b){ b=b.trim(); if(!b) return '';
      var m, vid;
      if((m=b.match(/^!\[([^\]]*)\]\(([^)\s]+)\)$/))&&(vid=PK.vid(m[2],m[1]))) return vid;
      if((m=b.match(/^!\[([^\]]*)\]\(([^)\s]+)\)$/))){ var u=okUrl(m[2]); return u?'<figure><img src="'+esc(u)+'" alt="'+esc(m[1])+'" loading="lazy">'+(m[1]?'<figcaption>'+esc(m[1])+'</figcaption>':'')+'</figure>':''; }
      if(/^### /.test(b)) return '<h3>'+inl(b.slice(4))+'</h3>';
      if(/^## /.test(b)) return '<h2>'+inl(b.slice(3))+'</h2>';
      if(/^# /.test(b)) return '<h2>'+inl(b.slice(2))+'</h2>';
      var lines=b.split('\n');
      if(lines.every(function(l){ return /^[-*] /.test(l); })) return '<ul>'+lines.map(function(l){ return '<li>'+inl(l.slice(2))+'</li>'; }).join('')+'</ul>';
      if(lines.every(function(l){ return /^\d+[.)] /.test(l); })) return '<ol>'+lines.map(function(l){ return '<li>'+inl(l.replace(/^\d+[.)] /,''))+'</li>'; }).join('')+'</ol>';
      if(/^> /.test(b)) return '<blockquote>'+inl(b.replace(/^> ?/gm,''))+'</blockquote>';
      return '<p>'+inl(b)+'</p>'; }).join('');
  }
};
// a video in a blog post or page: a YouTube link plays in place, a .mp4 on our site or our storage plays with its own controls
PK.vid=function(u,cap){ var esc=PK.esc, y=String(u).match(/^https:\/\/(?:www\.|m\.)?(?:youtube\.com\/(?:watch\?v=|shorts\/|embed\/)|youtu\.be\/)([A-Za-z0-9_-]{6,20})/), c=cap?'<figcaption>'+esc(cap)+'</figcaption>':'';
  if(y) return '<figure class="pvid"><div class="pvbox"><iframe src="https://www.youtube-nocookie.com/embed/'+y[1]+'?rel=0" title="'+esc(cap||'Video')+'" loading="lazy" allow="encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe></div>'+c+'</figure>';
  if(/^(\/[\w\/.-]+|https:\/\/jijnshwduhgegacfvpkh\.supabase\.co\/storage\/v1\/object\/public\/[\w\/.%-]+)\.(mp4|webm)$/i.test(u)){ var po=/^\/[\w\/.-]+\.mp4$/i.test(u)?' poster="'+esc(u.replace(/\.mp4$/i,'.jpg'))+'"':'';
    return '<figure class="pvid"><div class="pvbox"><video src="'+esc(u)+'"'+po+' controls playsinline preload="none" title="'+esc(cap||'Video')+'"></video></div>'+c+'</figure>'; }
  return null; };
// for pages filled after loading (blog posts, made pages, courses): the right address, description and share preview for Google
PK.seo=function(o){ var head=document.head, url='https://www.phuketking.com/'+o.path;
  /* Google shows about 155 characters of a description: cut longer ones at a word */
  if(o.description&&o.description.length>158){ var d=o.description.slice(0,155); o.description=d.slice(0,Math.max(d.lastIndexOf(' '),120)).replace(/[,;:.\s]+$/,'')+'.'; }
  function meta(attr,key,val){ if(!val) return; var m=head.querySelector('meta['+attr+'="'+key+'"]'); if(!m){ m=document.createElement('meta'); m.setAttribute(attr,key); head.appendChild(m); } m.setAttribute('content',val); }
  var c=head.querySelector('link[rel=canonical]'); if(!c){ c=document.createElement('link'); c.rel='canonical'; head.appendChild(c); } c.href=url;
  meta('name','description',o.description); meta('property','og:title',o.title); meta('property','og:description',o.description); meta('property','og:url',url); meta('property','og:image',o.image); meta('property','og:type',o.type||'website'); meta('name','twitter:title',o.title); meta('name','twitter:description',o.description); meta('name','twitter:image',o.image);
  if(o.ld){ var l=document.createElement('script'); l.type='application/ld+json'; l.textContent=JSON.stringify(o.ld); head.appendChild(l); } };
var b=document.querySelector('.menu'), n=document.querySelector('.nav');
var mLabel=b?b.textContent:'Menu', cLabel=b&&b.getAttribute('data-close')||(/[\u0E00-\u0E7F]/.test(mLabel)?'\u0E1B\u0E34\u0E14':'Close');
if(b&&n) b.addEventListener('click',function(){ var o=n.classList.toggle('open'); b.setAttribute('aria-expanded',o?'true':'false'); b.textContent=o?cLabel:mLabel; });
// switch to the menu button if the links would run into the logo
(function(){ var top=document.querySelector('.top'), logo=document.querySelector('.top .logo'); if(!top||!logo||!n) return;
  function fit(){ if(n.classList.contains('open')) return; top.classList.remove('tight'); if(getComputedStyle(n).display==='none') return;
    var a=n.querySelector('a'), w=top.querySelector('.wrap'); if(!a||!w) return;
    if(a.getBoundingClientRect().left<logo.getBoundingClientRect().right+12||n.getBoundingClientRect().right>w.getBoundingClientRect().right+1) top.classList.add('tight'); }
  fit(); window.addEventListener('resize',fit); if(document.fonts&&document.fonts.ready) document.fonts.ready.then(fit); window.addEventListener('load',fit); })();
// Extras drop down in the menu: closes when you tap anywhere else
document.addEventListener('click',function(e){ document.querySelectorAll('.navx[open]').forEach(function(d){ if(!d.contains(e.target)) d.removeAttribute('open'); }); });
if(n) n.addEventListener('click',function(e){ if(e.target.closest('a')&&n.classList.contains('open')){ n.classList.remove('open'); b.textContent=mLabel; b.setAttribute('aria-expanded','false'); } });
document.querySelectorAll('[data-wa]').forEach(function(a){ a.href=PK.wa(a.getAttribute('data-wa')); a.target='_blank'; a.rel='noopener'; });
/* contact info from the app (Settings, General, Contact info): the phone, WhatsApp and email on every page follow it,
   and LINE and any other numbers are added at the bottom. The built pages already carry it; this catches a change made since. */
PK.contact=PK.rest('rpc/contact_info').then(function(c){ c=c||{}; var e=PK.esc;
  var ph=String(c.phone||'').trim(), tel=ph.replace(/[^\d+]/g,''), wa=String(c.whatsapp||c.phone||'').replace(/\D/g,''), em=String(c.email||'').trim();
  if(wa.length>=8){ WA=wa; document.querySelectorAll('[data-wa]').forEach(function(a){ a.href=PK.wa(a.getAttribute('data-wa')); }); }
  if(tel.length>=8) document.querySelectorAll('a[href^="tel:"]').forEach(function(a){ if(a.hasAttribute('data-ct')) return; a.href='tel:'+tel; if(/^\+?[\d\s()-]{8,}$/.test(a.textContent.trim())) a.textContent=ph; });
  if(/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(em)) document.querySelectorAll('a[href^="mailto:"]').forEach(function(a){ var was=a.href.replace(/^mailto:/i,''); a.href='mailto:'+em; if(a.textContent.trim()===was) a.textContent=em; });
  var box=document.querySelector('footer a[href^="mailto:"]'); box=box&&box.parentNode; if(!box) return c;
  var add=function(html){ var x=document.createElement('span'); x.innerHTML=html; while(x.firstChild) box.appendChild(x.firstChild); };
  [['instagram','instagram.com','Instagram'],['facebook','facebook.com','Facebook'],['youtube','youtube.com','YouTube'],['tiktok','tiktok.com','TikTok']].forEach(function(s){
    var u=String(c[s[0]]||'').trim(); if(!/^https:\/\//i.test(u)) return; var a=box.querySelector('a[href*="'+s[1]+'"]');
    if(a) a.href=u; else add('<a href="'+e(u)+'" target="_blank" rel="noopener">'+s[2]+'</a>'); });
  var line=String(c.line||'').trim();
  if(line) add('<a href="'+e(/^https:\/\//i.test(line)?line:line.charAt(0)==='@'?'https://line.me/R/ti/p/'+encodeURIComponent(line):'https://line.me/ti/p/~'+encodeURIComponent(line))+'" target="_blank" rel="noopener">LINE '+(/^https:/i.test(line)?'':e(line))+'</a>');
  (c.extra||[]).forEach(function(x){ var n=String(x&&x.phone||'').trim(), d=n.replace(/\D/g,''); if(d.length<8) return;
    add('<a data-ct href="tel:'+e(n.replace(/[^\d+]/g,''))+'">'+(x.label?e(x.label)+': ':'')+e(n)+'</a>'+(x.whatsapp?'<a href="https://wa.me/'+d+'" target="_blank" rel="noopener">WhatsApp'+(x.label?' ('+e(x.label)+')':'')+'</a>':'')); });
  return c; }).catch(function(){ return {}; });
/* Google Ads: the Google tag on the live site, and two conversions: a package bought on the website, and a tap on WhatsApp */
var GADS='AW-11225515762', GLAB={purchase:'CT-OCO2_9YQdEPKN3-gp',whatsapp:'sP0UCJ2cu7QdEPKN3-gp'};
if(/(^|\.)phuketking\.com$/.test(location.hostname)){ window.dataLayer=window.dataLayer||[]; window.gtag=function(){ window.dataLayer.push(arguments); };
  window.gtag('js',new Date()); window.gtag('config',GADS); var gs=document.createElement('script'); gs.async=true; gs.src='https://www.googletagmanager.com/gtag/js?id='+GADS; document.head.appendChild(gs); }
PK.conv=function(kind,o){ o=o||{}; if(!window.gtag||!GLAB[kind]) return; var k='pk_conv_'+kind+(o.id||'');
  try{ if(o.id&&sessionStorage.getItem(k)) return; if(o.id) sessionStorage.setItem(k,'1'); }catch(e){}
  var p={send_to:GADS+'/'+GLAB[kind]}; if(o.value){ p.value=o.value; p.currency='THB'; } if(o.id) p.transaction_id=o.id; window.gtag('event','conversion',p); };
document.addEventListener('click',function(e){ var a=e.target.closest&&e.target.closest('a'); if(a&&/wa\.me\/|whatsapp\.com/i.test(a.href||'')) PK.conv('whatsapp'); },true);
var y=document.getElementById('year'); if(y) y.textContent=new Date().getFullYear();
// fight programme classes (the word fight in the class name or type): marked on the timetables, and listed on the Fighters page
PK.fight=function(c){ return /fight/i.test(String((c&&c.title)||''))||/fight/i.test(String((c&&c.discipline)||'')); };
// a phone or computer set to Thai, on an English page: a small bar at the top offering the Thai page (closed with ×, remembered)
(function(){ try{
  if((document.documentElement.lang||'en').slice(0,2)!=='en'||/(^|\/)th(\.html)?$/.test(location.pathname)) return;
  var langs=(navigator.languages&&navigator.languages.length?navigator.languages:[navigator.language||'']).map(function(l){ return String(l).toLowerCase(); });
  if(!langs.length||langs[0].slice(0,2)!=='th') return;
  var off=false; try{ off=localStorage.getItem('pk_th_bar')==='off'; }catch(e){} if(off) return;
  var bar=document.createElement('div'); bar.className='thbar'; bar.setAttribute('lang','th');
  bar.innerHTML='<a href="'+(PK.live?'/th':'th.html')+'">ดูเว็บไซต์ภาษาไทย ราคาสำหรับคนไทยและผู้พักอาศัยในภูเก็ต <b>›</b></a><button type="button" aria-label="ปิด">×</button>';
  bar.querySelector('button').onclick=function(){ bar.remove(); try{ localStorage.setItem('pk_th_bar','off'); }catch(e){} };
  document.body.insertBefore(bar,document.body.firstChild);
}catch(e){} })();
// website languages (pages in /ru/, /zh/, /fr/, /de/, made by tools/site_langs.py): a language choice in the menu, and a bar offering
// the visitor's own language on English pages (closed with ×, remembered). Switched off with Website languages in Settings, Features.
(function(){ try{
  if(!PK.live||/^\/th(\.html)?$/.test(location.pathname)) return;
  var LS=window.PK_LANGS||[['en','English'],['ru','Русский'],['zh','中文'],['fr','Français'],['de','Deutsch']], cur=document.documentElement.getAttribute('data-lang')||'en';
  var alt={}; document.querySelectorAll('link[rel="alternate"][hreflang]').forEach(function(l){ var c=l.getAttribute('hreflang').slice(0,2); if(c!=='x-') alt[c]=l.getAttribute('href'); });
  var href=function(c){ return alt[c]||(c==='en'?'/':'/'+c+'/'); };
  var BAR={ru:'Этот сайт есть на русском',zh:'本网站有中文版',fr:'Ce site existe en français',de:'Diese Seite gibt es auf Deutsch'};
  PK.data().then(function(d){ if(d&&d.langs===false) return;
    var nav=document.querySelector('.nav');
    if(nav&&!nav.querySelector('.langsel')){ var s=document.createElement('select'); s.className='langsel notr'; s.setAttribute('aria-label','Language'); s.setAttribute('translate','no');
      s.style.cssText='font:inherit;font-size:13px;background:transparent;color:inherit;border:1px solid currentColor;border-radius:6px;padding:3px 4px;margin-left:6px;opacity:.85';
      LS.forEach(function(x){ var o=document.createElement('option'); o.value=x[0]; o.textContent=x[1]; o.style.color='#111'; if(x[0]===cur) o.selected=true; s.appendChild(o); });
      s.onchange=function(){ try{ localStorage.setItem('pk_lang_bar','off'); }catch(e){} location.href=href(s.value); };
      nav.appendChild(s); try{ window.dispatchEvent(new Event('resize')); }catch(e){} }
    if(cur!=='en') return;
    var want=((navigator.languages&&navigator.languages[0])||navigator.language||'').slice(0,2).toLowerCase();
    if(!BAR[want]||!alt[want]) return;
    var off=false; try{ off=localStorage.getItem('pk_lang_bar')==='off'; }catch(e){} if(off) return;
    var bar=document.createElement('div'); bar.className='thbar notr'; bar.setAttribute('lang',want);
    var a=document.createElement('a'); a.href=alt[want]; a.innerHTML=PK.esc(BAR[want])+' <b>›</b>'; var b=document.createElement('button'); b.type='button'; b.setAttribute('aria-label','×'); b.textContent='×';
    b.onclick=function(){ bar.remove(); try{ localStorage.setItem('pk_lang_bar','off'); }catch(e){} };
    bar.appendChild(a); bar.appendChild(b); document.body.insertBefore(bar,document.body.firstChild);
  }).catch(function(){});
}catch(e){} })();
// text and photos the manager has changed in the app (Settings > Website text, Website photos)
// text format: *stars* highlight, a new line is a line break, in lists each line is one item
PK.rich=function(t,list){ var e=function(x){ return PK.esc(x).replace(/\*([^*\n]+)\*/g,'<em>$1</em>'); };
  return list?String(t).split('\n').filter(function(l){ return l.trim(); }).map(function(l){ return '<li>'+e(l.trim())+'</li>'; }).join(''):e(String(t).trim()).replace(/\n/g,'<br>'); };
PK.txt=function(d,k,def){ var t=d&&d.texts&&d.texts[k]; return typeof t==='string'&&t.trim()?t:def; };
PK.data().then(function(d){ var tx=(d&&d.texts)||{};
  Object.keys(tx).forEach(function(k){ if(!/^[a-z0-9_]+$/.test(k)||typeof tx[k]!=='string'||!tx[k].trim()) return;
    document.querySelectorAll('[data-text="'+k+'"]').forEach(function(e){ e.innerHTML=PK.rich(tx[k],e.tagName==='UL'); }); });
},function(){});
PK.data().then(function(d){ var ph=(d&&d.photos)||{}, ok=/^https:\/\/jijnshwduhgegacfvpkh\.supabase\.co\/storage\/v1\/object\/public\/promos\/site\//;
  Object.keys(ph).forEach(function(k){ var u=ph[k]; if(!/^[a-z0-9_]+$/.test(k)||typeof u!=='string'||!ok.test(u)) return;
    document.querySelectorAll('[data-photo="'+k+'"]').forEach(function(e){ e.src=u; });
    document.querySelectorAll('[data-photo-bg="'+k+'"]').forEach(function(e){ e.style.backgroundImage='url("'+u.replace(/["\\]/g,'')+'")'; }); });
},function(){});
// the team (home page, The Phuket King family): from the app, Staff. A 360 video plays in place of the photo while it is on screen.
PK.media=function(x,alt){ var calm=window.matchMedia&&window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  if(x.video){ var v=document.createElement('video'); v.muted=true; v.defaultMuted=true; v.loop=true; v.playsInline=true; v.setAttribute('playsinline',''); v.setAttribute('muted','');
    v.preload='none'; if(x.photo) v.poster=x.photo; v.src=x.video; v.setAttribute('aria-label',alt);
    if(!calm){ if('IntersectionObserver' in window){ new IntersectionObserver(function(es){ es.forEach(function(e){ if(e.isIntersecting){ var r=v.play(); if(r&&r.catch) r.catch(function(){}); } else v.pause(); }); },{threshold:.25}).observe(v); }
      else { v.autoplay=true; } }
    return v; }
  var i=document.createElement('img'); i.src=x.photo||''; i.alt=alt; i.loading='lazy'; return i; };
PK.data().then(function(d){ var team=(d&&d.team)||[], g=document.querySelector('#coaches .grid3'); if(!g||!team.length) return;
  var cards=team.filter(function(x){ return x.photo||x.video; }).map(function(x){ var c=document.createElement('div'); c.className='coach';
    c.appendChild(PK.media(x,x.name)); var w=document.createElement('div'); w.className='in';
    w.innerHTML=(x.title?'<div class="role">'+PK.esc(x.title)+'</div>':'')+'<h3>'+PK.esc(x.name)+'</h3>'+(x.about?'<p>'+PK.esc(x.about)+'</p>':''); c.appendChild(w); return c; });
  if(cards.length) g.replaceChildren.apply(g,cards);
},function(){});
// pages made in the app (Web pages) that should show in the footer
PK.rest('site_pages?select=slug,title,footer_label&in_footer=eq.true&status=eq.published&removed=eq.false&order=title').then(function(list){
  if(!list||!list.length) return; var blog=document.querySelector('footer a[href$="blog.html"]'); if(!blog) return;
  var base=blog.getAttribute('href').replace(/blog\.html$/,'page.html?p='), col=blog.parentNode;
  list.forEach(function(x){ if(!/^[a-z0-9-]{1,60}$/.test(x.slug)) return; var a=document.createElement('a'); a.href=PK.live?PK.pageUrl(x.slug):base+x.slug; a.textContent=x.footer_label||x.title; col.appendChild(a); });
},function(){});
/* Get it on Google Play / App Store: the business's store links (app Settings, Look, App in the stores), in the footer of every page */
PK.rest('rpc/store_links').then(function(st){
  if(!st||!(st.android||st.ios)) return; var logo=document.querySelector('footer .flogo'); if(!logo) return;
  var box=document.createElement('div'); box.className='stores';
  function badge(url,top,name,icon,label){ var a=document.createElement('a'); a.className='store'; a.href=url; a.target='_blank'; a.rel='noopener'; a.setAttribute('aria-label',label);
    a.innerHTML=icon+'<span><small>'+top+'</small><b>'+name+'</b></span>'; box.appendChild(a); }
  if(st.android) badge(st.android,'GET IT ON','Google Play','<svg viewBox="0 0 24 26" width="22" height="24" aria-hidden="true"><path d="M1 1.2 13.4 13 1 24.8c-.4-.2-.6-.7-.6-1.2V2.4c0-.5.2-1 .6-1.2z" fill="#00D7FE"/><path d="M17.5 8.9 13.4 13 1 1.2c.2-.1.5-.2.8-.2.3 0 .6.1.9.3l14.8 7.6z" fill="#00F076"/><path d="M17.5 17.1 2.7 24.7c-.3.2-.6.3-.9.3-.3 0-.6-.1-.8-.2L13.4 13l4.1 4.1z" fill="#FF3A44"/><path d="m22.1 11.6-4.6-2.7L13.4 13l4.1 4.1 4.6-2.7c.5-.3.8-.8.8-1.4s-.3-1.1-.8-1.4z" fill="#FFD500"/></svg>','Get it on Google Play');
  if(st.ios) badge(st.ios,'Download on the','App Store','<svg viewBox="0 0 24 24" width="22" height="22" fill="#fff" aria-hidden="true"><path d="M16.4 12.6c0-2.6 2.1-3.8 2.2-3.9-1.2-1.8-3.1-2-3.7-2-1.6-.2-3.1.9-3.9.9-.8 0-2.1-.9-3.4-.9-1.7 0-3.4 1-4.3 2.6-1.8 3.2-.5 7.9 1.3 10.5.9 1.3 1.9 2.7 3.2 2.6 1.3-.1 1.8-.8 3.3-.8 1.6 0 2 .8 3.4.8 1.4 0 2.3-1.3 3.1-2.6 1-1.5 1.4-2.9 1.4-3-.1 0-2.6-1-2.6-4.2zM13.9 4.9c.7-.9 1.2-2.1 1.1-3.3-1 0-2.3.7-3 1.6-.7.8-1.3 2-1.1 3.2 1.1.1 2.3-.6 3-1.5z"/></svg>','Download on the App Store');
  logo.parentNode.appendChild(box);
},function(){});
/* website numbers: small anonymous events (no names or emails), so the owner sees where visitors stop. See the app, Website numbers. */
(function(){
  var REST='https://jijnshwduhgegacfvpkh.supabase.co/rest/v1/rpc/site_track', KEY='sb_publishable_Y-ecbe3vlPAa6QipGHD1zQ_W-sh8V4i';
  function rid(){ var a='abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789', o=''; for(var i=0;i<16;i++) o+=a.charAt(Math.floor(Math.random()*a.length)); return o; }
  function get(st,k){ try{ var v=st.getItem(k); if(!v){ v=rid(); st.setItem(k,v); } return v; }catch(e){ return null; } }
  var vid=get(window.localStorage,'pk_vid')||rid(), sid=get(window.sessionStorage,'pk_sid')||rid();
  /* where this visit came from, kept for the visit */
  function source(){
    var q=new URLSearchParams(location.search), u=q.get('utm_source'), r='';
    if(u) return u.slice(0,40);
    if(q.get('fbclid')) return 'Facebook or Instagram ad'; if(q.get('gclid')) return 'Google ad'; if(q.get('ref')) return /^[A-Za-z0-9-]{2,30}$/.test(q.get('ref'))?'Referral: '+q.get('ref').toLowerCase():'Referral link';
    try{ r=document.referrer?new URL(document.referrer).hostname.replace(/^www\./,''):''; }catch(e){}
    if(!r||/phuketking\.com$/.test(r)) return null;
    if(/google\./.test(r)) return 'Google'; if(/facebook\.|fb\./.test(r)) return 'Facebook'; if(/instagram\./.test(r)) return 'Instagram';
    if(/bing\./.test(r)) return 'Bing'; if(/tiktok\./.test(r)) return 'TikTok'; if(/youtube\./.test(r)) return 'YouTube'; if(/chatgpt|openai|perplexity|claude\.ai|gemini/.test(r)) return 'AI chat';
    return r.slice(0,40);
  }
  var src=null; try{ src=sessionStorage.getItem('pk_src'); if(src===null){ src=source()||''; sessionStorage.setItem('pk_src',src); } }catch(e){ src=source(); }
  var dev=(window.matchMedia&&window.matchMedia('(max-width: 820px)').matches)||/Mobi|Android|iPhone/i.test(navigator.userAgent)?'m':'d';
  var page=(location.pathname.replace(/\.html$/,'').replace(/\/index$/,'/')||'/');
  /* blog posts, app pages and courses: keep which one */
  (function(){ var q=new URLSearchParams(location.search), k=/\/(post|page)$/.test(page)?'p':/\/course$/.test(page)?'c':null; if(k&&q.get(k)) page+='?'+k+'='+q.get(k); })();
  page=page.slice(0,80);
  /* where in the world (by the visitor's clock, no IP is kept), their language, and the ad campaign */
  var tz=null, lang=null, camp=null; try{ tz=Intl.DateTimeFormat().resolvedOptions().timeZone||null; }catch(e){} try{ lang=(navigator.language||'').slice(0,15)||null; }catch(e){}
  try{ camp=sessionStorage.getItem('pk_camp'); if(camp===null){ camp=new URLSearchParams(location.search).get('utm_campaign')||''; sessionStorage.setItem('pk_camp',camp); } }catch(e){ camp=new URLSearchParams(location.search).get('utm_campaign'); }
  window.PK.track=function(ev,item){
    try{ fetch(REST,{method:'POST',keepalive:true,headers:{'Content-Type':'application/json',apikey:KEY},body:JSON.stringify({p:{ev:ev,vid:vid,sid:sid,page:page,src:src||null,dev:dev,tz:tz,lang:lang,camp:camp||null,item:item==null?null:String(item).slice(0,120)}})}).catch(function(){}); }catch(e){}
  };
  var off=/[?&]notrack=1/.test(location.search);
  if(off){ window.PK.track=function(){}; return; }
  if(document.documentElement.getAttribute('data-nf')==='1'||/^Page not found/.test(document.title)) window.PK.track('nf',(location.pathname+location.search).slice(0,120));
  window.PK.track('view');
  /* engaged: 15 seconds on the page, or read half of it */
  var eng=false; function engaged(){ if(eng) return; eng=true; window.PK.track('engaged'); }
  setTimeout(function(){ if(document.visibilityState==='visible') engaged(); },15000);
  window.addEventListener('scroll',function(){ var h=document.documentElement; if((window.scrollY+window.innerHeight)/Math.max(1,h.scrollHeight)>0.5&&h.scrollHeight>window.innerHeight*1.3) engaged(); },{passive:true});
  /* time on the page: seconds while it is on screen, sent when they leave or switch away */
  var shown=document.visibilityState==='visible'?Date.now():0, acc=0;
  function flush(){ if(shown){ acc+=(Date.now()-shown)/1000; shown=0; } var n=Math.round(acc); if(n>=1){ acc=0; window.PK.track('time',String(Math.min(n,1800))); } }
  document.addEventListener('visibilitychange',function(){ if(document.visibilityState==='hidden') flush(); else shown=Date.now(); });
  window.addEventListener('pagehide',flush);
  /* taps on phone, email, map and social links */
  document.addEventListener('click',function(ev){ var a=ev.target&&ev.target.closest&&ev.target.closest('a[href]'); if(!a) return; var u=a.getAttribute('href')||'', k=null;
    if(/^tel:/i.test(u)) k='Phone call'; else if(/^mailto:/i.test(u)) k='Email'; else if(/google\.[a-z.]+\/maps|maps\.app\.goo\.gl|goo\.gl\/maps|maps\.apple/i.test(u)) k='Map directions';
    else if(/instagram\.com/i.test(u)) k='Instagram'; else if(/facebook\.com|fb\.com/i.test(u)) k='Facebook'; else if(/youtube\.com|youtu\.be/i.test(u)) k='YouTube';
    else if(/tiktok\.com/i.test(u)) k='TikTok'; else if(/line\.me/i.test(u)) k='LINE'; else if(/tripadvisor/i.test(u)) k='TripAdvisor';
    else if(/app\.phuketking\.com/i.test(u)) k='Opened the member app';
    if(k) window.PK.track('click',k); },true);
  /* taps on WhatsApp links anywhere on the site */
  document.addEventListener('click',function(ev){ var a=ev.target&&ev.target.closest&&ev.target.closest('a[href*="wa.me"],a[href*="whatsapp"]'); if(a) window.PK.track('wa'); },true);
})();

})();
