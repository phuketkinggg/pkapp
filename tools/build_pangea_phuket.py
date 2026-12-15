#!/usr/bin/env python3
"""Builds the pangeaphuket.com home page (meals-site/public/) from the Pangea Phuket page of the
Pangea Global Wellness website (pangea-site/phuket.html), so the two always match.
Edit pangea-site/phuket.html, style.css or site.js, then run: python3 tools/build_pangea_phuket.py
On pangeaphuket.com the logo goes to the Pangea Phuket home, Pangea Global links go to
pangeaglobalwellness.com, and a band near the top says Pangea Phuket is part of Pangea Global Wellness."""
import os, shutil
R = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC, OUT = os.path.join(R, 'pangea-site'), os.path.join(R, 'meals-site', 'public')
G = 'https://www.pangeaglobalwellness.com/'
s = open(os.path.join(SRC, 'phuket.html')).read()

def rep(a, b, count=1):
    global s
    if a not in s: raise SystemExit('build_pangea_phuket: not found: ' + a[:70])
    s = s.replace(a, b, count)

rep('<a class="brand" href="./" aria-label="Pangea Global Wellness, home">', '<a class="brand" href="/" aria-label="Pangea Phuket, home">')
rep('href="./#', 'href="' + G + '#', -1)
rep('href="./"', 'href="' + G + '"', -1)
rep('href="privacy"', 'href="' + G + 'privacy"')
rep('https://pangeaphuket.com/', '/', -1)
rep('<link rel="canonical" href="/">', '<link rel="canonical" href="https://pangeaphuket.com/">')
rep('<link rel="icon" href="icons/favicon-48.png"', '<link rel="icon" href="/icons/favicon-48.png"')
for a in ('href="style.css', 'src="site.js', 'src="media/', 'href="icons/'):
    s = s.replace(a, a.replace('="', '="/'))
band = '''
  <section class="gband" aria-labelledby="h-global">
    <div class="wrap">
      <a href="''' + G + '''" aria-label="Pangea Global Wellness"><img src="/media/pangea-logo-full.webp" alt="Pangea Global Wellness. People, places, longer lives." width="240" height="180"></a>
      <div><h2 id="h-global">Part of Pangea Global Wellness.</h2>
        <p>Pangea Phuket is the first Pangea centre. Pangea brings your wellness back together: training, recovery, food, your health numbers and rest, looked after as one, with every centre built around one way in. In Phuket that is Muay Thai.</p></div>
      <a class="btn" href="''' + G + '''">Discover Pangea</a>
    </div>
  </section>
'''
rep('\n  <nav class="sub"', band + '\n  <nav class="sub"')
os.makedirs(OUT, exist_ok=True)
open(os.path.join(OUT, 'index.html'), 'w').write(s)
for f in ('style.css', 'site.js'): shutil.copy(os.path.join(SRC, f), os.path.join(OUT, f))
for d in ('media', 'icons'):
    if os.path.exists(os.path.join(OUT, d)): shutil.rmtree(os.path.join(OUT, d))
    shutil.copytree(os.path.join(SRC, d), os.path.join(OUT, d))
print('pangeaphuket.com home built in meals-site/public/')
