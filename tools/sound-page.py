#!/usr/bin/env python3
"""Builds a page to hear each sound next to the 1995 one it replaces.

    python3 tools/sound-page.py <folder>

The folder gets index.html, old/*.wav and new/*.wav. Open index.html in a
browser, or put the folder on a web server. Needs numpy.
"""

import datetime
import os
import shutil
import sys
import wave

import numpy as np

if len(sys.argv) != 2:
    sys.exit(__doc__)
REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "resources", "sounds") + os.sep
OUT = os.path.join(sys.argv[1], "")
os.makedirs(OUT + "old", exist_ok=True)
os.makedirs(OUT + "new", exist_ok=True)

ROWS = [("flap", "Your flap"), ("flap2", "Enemy flap"), ("walk", "Step"), ("skid", "Skid"), ("screech", "Lances clash"),
        ("grate", "You hit stone"), ("scrape2", "Egg bounce"), ("bird", "Bird cry"), ("bonus", "Egg caught"),
        ("boom2", "Kill"), ("boom1", "Bones land"), ("spawn", "Enemy appears"), ("splash", "Lava"),
        ("lightning", "Lightning"), ("wall", "Wall opens"), ("music", "Game over")]
OLD = [name for name, _ in ROWS if os.path.exists(REPO + "original/" + name + ".wav")]  # skid and wall are new
for name, _ in ROWS:
    shutil.copyfile(REPO + name + ".wav", OUT + "new/" + name + ".wav")
for name in OLD:
    with wave.open(REPO + "original/" + name + ".wav") as w:  # 8-bit, written out as 16-bit for every browser
        x = np.frombuffer(w.readframes(w.getnframes()), np.uint8).astype(np.int32)
        with wave.open(OUT + "old/" + name + ".wav", "wb") as o:
            o.setnchannels(1)
            o.setsampwidth(2)
            o.setframerate(w.getframerate())
            o.writeframes(((x - 128) * 256).astype("<i2").tobytes())
rows = "\n".join(
    f'    <li><span>{label}</span>'
    + (f'<button type="button" data-sound="old/{name}.wav">1995</button>' if name in OLD else '')
    + f'<button type="button" class="new" data-sound="new/{name}.wav">New</button></li>' for name, label in ROWS)
stamp = datetime.datetime.now().strftime("%-d %b %H:%M")
page = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Glypha sounds</title>
<meta name="claude:search" content="A listening page for the sound effects of the game Glypha. Each row names one sound and has two buttons, one that plays the 1995 recording and one that plays the new version. Dark page with gold buttons. Also called a sound comparison or an A/B sound test.">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Cinzel:wght@700&display=swap">
<style>
/* One dark world, the temple at night: a single column of sounds, old on the left, new in gold on the right. */
:root {{
  color-scheme: dark;
  --stone: #17140f;
  --ledge: #2a241a;
  --ledge-lit: #3a3224;
  --sand: #ece3cf;
  --dust: #a2967e;
  --gold: #dca638;
  --display: "Cinzel", "Trajan Pro", Georgia, serif;
  --body: -apple-system, "Segoe UI", Roboto, system-ui, sans-serif;
}}
html, body {{ margin: 0; background: var(--stone); color: var(--sand); font: 17px/1.3 var(--body); }}
main {{ max-width: 440px; margin: 0 auto; padding: 28px 16px 56px; display: flex; flex-direction: column; gap: 18px; }}
header {{ display: flex; align-items: baseline; justify-content: space-between; gap: 12px; }}
h1 {{ margin: 0; font: 700 24px var(--display); letter-spacing: 0.06em; color: var(--gold); }}
time {{ color: var(--dust); font-size: 14px; font-variant-numeric: tabular-nums; white-space: nowrap; }}
ul {{ list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; }}
li {{ display: flex; align-items: center; gap: 10px; padding: 8px 0; border-bottom: 1px solid var(--ledge); }}
li span {{ flex: 1; min-width: 0; }}
button {{ font: inherit; width: 84px; padding: 11px 0; border: 0; border-radius: 10px; background: var(--ledge); color: var(--sand); cursor: pointer; }}
button.new {{ background: var(--gold); color: var(--stone); font-weight: 600; }}
button.playing {{ outline: 2px solid var(--sand); outline-offset: 2px; }}
button:focus-visible {{ outline: 2px solid var(--sand); outline-offset: 2px; }}
button:active {{ background: var(--ledge-lit); }}
button.new:active {{ opacity: 0.7; }}
p {{ margin: 0; color: var(--dust); font-size: 14px; }}
</style>
</head>
<body>
<main>
  <header><h1>Glypha sounds</h1><time>{stamp}</time></header>
  <ul>
{rows}
  </ul>
  <p id="trouble" hidden>This device would not play the sound.</p>
</main>
<script>
// One sound at a time. Playing starts in the tap itself, which is the only place a browser allows it.
let playing = null;
let lit = null;
for (const button of document.querySelectorAll("button")) {{
  button.addEventListener("click", () => {{
    if (playing) playing.pause();
    if (lit) lit.classList.remove("playing");
    playing = new Audio(button.dataset.sound);
    lit = button;
    button.classList.add("playing");
    playing.addEventListener("ended", () => button.classList.remove("playing"));
    playing.play().then(
      () => {{ document.getElementById("trouble").hidden = true; }},
      () => {{ button.classList.remove("playing"); document.getElementById("trouble").hidden = false; }});
  }});
}}
</script>
</body>
</html>
"""
open(OUT + "index.html", "w").write(page)
print(OUT + "index.html")
