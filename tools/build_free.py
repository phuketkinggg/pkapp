#!/usr/bin/env python3
"""Builds the shared Muay Friend free app (muayfriend/app/), from the Phuket King app.

One app for every free gym. Each gym is its own section (schema g_<gym>) of the shared database
"Muay Friend free" (bnglnfdgptvnmugntiom); the address says which gym: https://muayfriend.com/app/?g=<gym>.
The gym is remembered on the phone, so members can open the app from the home screen.
Same code as the other apps, with the Muay Friend brand and the free database. Run after changing index.html:
    python3 tools/build_free.py
"""
import json, os, shutil, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import build_demo as bd

ROOT = bd.ROOT
OUT = os.path.join(ROOT, 'muayfriend', 'app')
FREE_REF, FREE_KEY = 'bnglnfdgptvnmugntiom', 'sb_publishable_I2cEA2hEPelGTNMwf2zWwA_98_mxHT1'

# the demo swaps, pointed at the free database and the plain Muay Friend name (each gym's own name comes from its settings)
SWAPS = [(a, b) for a, b in bd.SWAPS if a not in (bd.PK_REF, bd.PK_KEY)]
SWAPS = [(bd.PK_REF, FREE_REF), (bd.PK_KEY, FREE_KEY)] + [(a, b.replace('Muay Fight Gym', 'Muay Friend').replace('MUAY FIGHT GYM', 'MUAY FRIEND')
         .replace('muayfightgym-backup-', 'muayfriend-backup-').replace('https://muayfriend.com/demo/', 'https://muayfriend.com/app/')
         .replace('https://muayfriend.com/demo', 'https://muayfriend.com/app').replace('Muay Fight fighters', 'fighters')
         .replace('Fight Cafe', 'Cafe').replace('FIGHT CAFE', 'CAFE').replace('Camp Rooms', 'Rooms').replace('Fight Camp', 'Muay Friend')
         .replace('Chiang Mai', '')) for a, b in SWAPS]

PREBOOT = """<script>
/* Muay Friend free: which gym this is, remembered on this phone. On the gym's own address (<name>.muayfriend.com) the
   Worker says which gym (window.MF_HOST_GYM) and that always wins, so a link can never open another gym there. Else ?g= */
window.MF_MULTI=true;(function(){ var g=null,ok=/^[a-z][a-z0-9_]{1,40}$/,hg=window.MF_HOST_GYM;
  if(hg&&ok.test(hg)){ window.MF_GYM=hg; return; }
  try{ g=new URLSearchParams(location.search).get('g'); }catch(e){}
  if(g&&ok.test(g)){ try{ localStorage.setItem('mf_gym',g); }catch(e){} } else { try{ g=localStorage.getItem('mf_gym'); }catch(e){ g=null; } }
  if(g&&ok.test(g)) window.MF_GYM=g; })();
</script>
"""


def swap(text):
    for a, b in SWAPS:
        text = text.replace(a, b)
    return text


def main():
    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    os.makedirs(OUT)
    html = swap(open(os.path.join(ROOT, 'index.html'), encoding='utf-8').read())
    for a, b in bd.COLORS:
        html = html.replace(a, b)
    html = html.replace('<script src="vendor/supabase-js', PREBOOT + '<script src="vendor/supabase-js', 1)
    html = html.replace('<title>Muay Friend</title>', '<title>Muay Friend</title><meta name="robots" content="noindex">', 1)
    left = [w for w in ('phuketking', bd.PK_REF, 'Phuket King', 'Pangea', bd.DEMO_REF) if w in html]
    if left:
        sys.exit('Other app text left in the free app: ' + ', '.join(left))
    if 'window.MF_MULTI=true' not in html:
        sys.exit('The gym picker was not added.')
    open(os.path.join(OUT, 'index.html'), 'w', encoding='utf-8').write(html)

    sw = swap(open(os.path.join(ROOT, 'sw.js'), encoding='utf-8').read()).replace("const CACHE = 'pk-shell-", "const CACHE = 'mf-free-")
    open(os.path.join(OUT, 'sw.js'), 'w', encoding='utf-8').write(sw)
    man = json.load(open(os.path.join(ROOT, 'manifest.webmanifest'), encoding='utf-8'))
    man.update({'name': 'Muay Friend', 'short_name': 'Muay Friend', 'description': 'Your gym app, by Muay Friend.',
                'background_color': '#101A2E', 'theme_color': '#101A2E'})
    json.dump(man, open(os.path.join(OUT, 'manifest.webmanifest'), 'w', encoding='utf-8'), indent=2)
    shutil.copytree(os.path.join(ROOT, 'vendor'), os.path.join(OUT, 'vendor'))
    os.makedirs(os.path.join(OUT, 'pk'), exist_ok=True)
    shutil.copy(os.path.join(ROOT, 'pk', 'privpick.js'), os.path.join(OUT, 'pk', 'privpick.js'))
    open(os.path.join(OUT, 'invdoc.js'), 'w', encoding='utf-8').write(swap(open(os.path.join(ROOT, 'invdoc.js'), encoding='utf-8').read()))
    open(os.path.join(OUT, 'changelog.js'), 'w', encoding='utf-8').write(swap(open(os.path.join(ROOT, 'changelog.js'), encoding='utf-8').read()))
    for lang in ('th', 'my'):
        src = os.path.join(ROOT, 'i18n-%s.js' % lang)
        if os.path.exists(src):
            open(os.path.join(OUT, 'i18n-%s.js' % lang), 'w', encoding='utf-8').write(swap(open(src, encoding='utf-8').read()))
    bd.OUT = OUT
    bd.icons()
    import check_js
    if not check_js.check(os.path.join(OUT, 'index.html')):
        sys.exit('The build has broken JavaScript: fix the swap or the code.')
    # the member card page (feature wallet_card): ?g=<gym>&t=<card>
    open(os.path.join(OUT, 'card.html'), 'w', encoding='utf-8').write(swap(open(os.path.join(ROOT, 'card.html'), encoding='utf-8').read()))
    # the timetable to print or share (feature schedule_print)
    open(os.path.join(OUT, 'schedule.html'), 'w', encoding='utf-8').write(swap(open(os.path.join(ROOT, 'schedule.html'), encoding='utf-8').read()))
    open(os.path.join(OUT, 'menu.html'), 'w', encoding='utf-8').write(swap(open(os.path.join(ROOT, 'menu.html'), encoding='utf-8').read()))
    open(os.path.join(OUT, 'meals.html'), 'w', encoding='utf-8').write(swap(open(os.path.join(ROOT, 'meals.html'), encoding='utf-8').read()))
    # each gym's website (feature gym_site): muayfriend.com/site/?g=<gym>
    site = swap(open(os.path.join(ROOT, 'gymsite.html'), encoding='utf-8').read())
    if any(w in site for w in ('phuketking', bd.PK_REF, 'Phuket King', 'Pangea')):
        sys.exit('Other app text left in gymsite.html')
    sdir = os.path.join(ROOT, 'muayfriend', 'site')
    os.makedirs(sdir, exist_ok=True)
    open(os.path.join(sdir, 'index.html'), 'w', encoding='utf-8').write(site.replace('href="../icons/favicon-48.png"', 'href="../favicon.svg"'))
    if not check_js.check(os.path.join(sdir, 'index.html')):
        sys.exit('The gym website has broken JavaScript.')
    # the feature list for Master control on muayfriend.com/dash (names and texts as gyms see them)
    import subprocess
    subprocess.run(['node', '-e', r"""const fs=require('fs');const L=fs.readFileSync(process.argv[1],'utf8').split('\n');
const i=L.findIndex(l=>l.startsWith('var FEATURES=['));let j=i+1;while(!/\}\];\s*$/.test(L[j]))j++;
const a=eval('['+L.slice(i+1,j+1).join('\n').replace(/\];\s*$/,'')+']');
fs.writeFileSync(process.argv[2],JSON.stringify(a.map(f=>({k:f.k,g:f.g,n:f.n,d:f.d,def:f.def!==false}))));""",
                    os.path.join(OUT, 'index.html'), os.path.join(OUT, 'features.json')], check=True)
    print('Free app built in muayfriend/app/')


if __name__ == '__main__':
    main()
