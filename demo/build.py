#!/usr/bin/env python3
"""Builds demo/demo.mp4: narration from demo/script.md (macOS say, voice Samantha), slides drawn with Pillow,
explorer screenshots from demo/shots, one slide per narration clip, assembled with ffmpeg."""
import json, re, subprocess, tempfile
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
SLIDES, SHOTS = HERE / "slides", HERE / "shots"
W, H = 1920, 1080
BG, PANEL, LINE = (10, 14, 20), (20, 27, 37), (44, 56, 72)
TXT, MUTED = (232, 237, 242), (139, 151, 166)
ORANGE, TEAL, RED, WHITE = (255, 106, 40), (45, 212, 191), (255, 84, 84), (245, 245, 245)
AV, MENLO = "/System/Library/Fonts/Avenir Next.ttc", "/System/Library/Fonts/Menlo.ttc"

def F(size, w="reg"):
    return ImageFont.truetype(AV, size, index={"bold": 0, "demi": 2, "reg": 7, "heavy": 8}[w])

def M(size, bold=False):
    return ImageFont.truetype(MENLO, size, index=1 if bold else 0)

def new():
    im = Image.new("RGB", (W, H), BG)
    return im, ImageDraw.Draw(im, "RGBA")

def wrap(d, text, font, width):
    lines, cur = [], ""
    for word in text.split():
        t = (cur + " " + word).strip()
        if d.textlength(t, font=font) <= width:
            cur = t
        else:
            lines.append(cur)
            cur = word
    return lines + [cur]

def para(d, xy, text, font, fill, width, gap=1.3):
    x, y = xy
    for ln in wrap(d, text, font, width):
        d.text((x, y), ln, font=font, fill=fill)
        y += int(font.size * gap)
    return y

def card(d, box, outline=LINE, fill=PANEL, r=22, w=2):
    d.rounded_rectangle(box, r, fill=fill, outline=outline, width=w)

def ring(d, cx, cy, r, bg=BG):
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=WHITE)
    for a in (45, 135, 225, 315):
        d.pieslice((cx - r, cy - r, cx + r, cy + r), a - 22, a + 22, fill=ORANGE)
    q = int(r * 0.56)
    d.ellipse((cx - q, cy - q, cx + q, cy + q), fill=bg)

def arrow(d, p, q, color=ORANGE, w=6):
    import math
    d.line([p, q], fill=color, width=w)
    a = math.atan2(q[1] - p[1], q[0] - p[0])
    L = 26
    pts = [q, (q[0] - L * math.cos(a - 0.4), q[1] - L * math.sin(a - 0.4)), (q[0] - L * math.cos(a + 0.4), q[1] - L * math.sin(a + 0.4))]
    d.polygon(pts, fill=color)

def tag(d, xy, text, font, fill=TXT, bg=BG, pad=10):
    x, y = xy
    tw = d.textlength(text, font=font)
    d.rounded_rectangle((x - pad, y - 4, x + tw + pad, y + font.size + 8), 10, fill=bg)
    d.text((x, y), text, font=font, fill=fill)

def badge(d, cx, cy, n):
    d.ellipse((cx - 24, cy - 24, cx + 24, cy + 24), fill=ORANGE)
    d.text((cx, cy - 1), str(n), font=F(30, "bold"), fill=BG, anchor="mm")

def head(d, kicker, title):
    d.text((90, 70), kicker.upper(), font=F(26, "demi"), fill=ORANGE)
    d.text((90, 112), title, font=F(60, "bold"), fill=TXT)

def s_title():
    im, d = new()
    ring(d, 480, 540, 300)
    d.text((900, 330), "Lifeboat", font=F(190, "heavy"), fill=TXT)
    y = para(d, (906, 580), "Pulls a lender out of a Morpho Blue market the moment its oracle overvalues the collateral, before borrowers drain it.", F(46), MUTED, 880)
    d.text((906, y + 50), "REACTIVE OMNI BUILDATHON  |  SET IT AND FORGET IT", font=F(28, "demi"), fill=ORANGE)
    return im

def s_problem():
    im, d = new()
    head(d, "The problem", "An oracle keeps saying $1 after the coin has crashed")
    cards = [
        ("$0.05 vs $1.00", "Resolv USR, 22 March 2026", "USR traded at 5 cents. The market oracles still read 1.00. All four affected Morpho markets were fully borrowed by 04:15 UTC.", "Source: Datablocks"),
        ("$1.07", "Stream Finance sdeUSD", "The feed priced sdeUSD at $1.07 while it traded for pennies, then stopped updating on 19 December 2025. No liquidation can run.", "Source: Bitquery"),
        ("58 of 275", "Morpho markets stuck", "$7.70M of bad debt written off. GUARD/USDC and REMIT/USDC on Base hold $25M each, stuck since 5 November 2026.", "Source: Morphowatch, 2026-11-30"),
    ]
    for i, (big, lab, body, src) in enumerate(cards):
        x = 90 + i * 600
        card(d, (x, 290, x + 560, 930))
        d.text((x + 36, 340), big, font=F(64, "heavy"), fill=ORANGE)
        d.text((x + 36, 450), lab, font=F(34, "demi"), fill=TXT)
        para(d, (x + 36, 510), body, F(32), MUTED, 490)
        d.text((x + 36, 860), src, font=F(26, "demi"), fill=TEAL)
    return im

def s_gap():
    im, d = new()
    head(d, "The lender's only defense", "Leave before the feed and the market part ways")
    x0, x1, y1, y0 = 230, 1800, 880, 330
    py = lambda v: y1 - (v - 0.0) / 1.0 * (y1 - y0) * 0.95
    for v, lab in ((1.0, "$1.00"), (0.5, "$0.50"), (0.16, "$0.16")):
        d.line([(x0, py(v)), (x1, py(v))], fill=LINE, width=1)
        d.text((x0 - 20, py(v)), lab, font=F(28), fill=MUTED, anchor="rm")
    xb = 980
    d.polygon([(xb, py(1.0)), (x1, py(1.0)), (x1, py(0.16)), (xb + 70, py(0.16))], fill=(255, 84, 84, 60))
    d.line([(x0, py(1.0)), (x1, py(1.0))], fill=ORANGE, width=8)
    d.line([(xb, py(1.0)), (xb + 70, py(0.16)), (x1, py(0.16))], fill=RED, width=8)
    tag(d, (x0 + 20, py(1.0) - 70), "Oracle: 1 coin = $1.00, forever", F(34, "demi"), ORANGE)
    tag(d, (1240, py(0.16) + 24), "Real price on Uniswap", F(34, "demi"), RED)
    tag(d, (1240, py(0.58) - 18), "Borrowers pledge worthless coin,", F(32), TXT)
    tag(d, (1240, py(0.58) + 24), "borrow every dollar, lenders are stuck", F(32), TXT)
    d.line([(xb + 35, py(1.0) - 20), (xb + 35, y1 + 20)], fill=TEAL, width=4)
    tag(d, (xb - 190, y1 + 36), "Lifeboat exits here", F(36, "bold"), TEAL)
    return im

def s_arch():
    im, d = new()
    head(d, "How it works", "Origin events in, one callback out")
    card(d, (60, 210, 1200, 1030), outline=TEAL)
    d.text((90, 228), "BASE SEPOLIA  (the market chain)", font=F(28, "demi"), fill=TEAL)
    card(d, (1320, 210, 1860, 1030), outline=ORANGE)
    d.text((1350, 228), "REACTIVE LASNA", font=F(28, "demi"), fill=ORANGE)
    def box(x, y, w, h, title, sub, hi=False):
        card(d, (x, y, x + w, y + h), outline=ORANGE if hi else LINE, w=3 if hi else 2)
        d.text((x + 24, y + 18), title, font=F(34, "bold"), fill=TXT)
        para(d, (x + 24, y + 66), sub, F(26), MUTED, w - 40, 1.2)
    box(100, 290, 480, 130, "Uniswap v3 pool", "where the collateral really trades")
    box(100, 520, 480, 150, "Morpho Blue market", "oracle says $1.00, lends the lender's cash")
    box(100, 810, 480, 150, "LifeboatVault", "holds the lender's position and tolerance", True)
    box(700, 810, 440, 150, "Callback proxy", "delivers the call from Lasna")
    card(d, (1360, 440, 1830, 820), outline=ORANGE, w=3)
    d.text((1388, 458), "LifeboatReactive", font=F(36, "bold"), fill=TXT)
    y = 520
    for ln in ("real price from each Swap", "utilization from Borrow, Repay", "price move past tolerance?", "request callback per vault"):
        d.text((1388, y), "- " + ln, font=F(28), fill=MUTED)
        y += 58
    arrow(d, (580, 340), (1360, 500))
    badge(d, 680, 366, 1); tag(d, (720, 290), "Swap events", F(28, "demi"))
    arrow(d, (580, 600), (1360, 680))
    badge(d, 680, 613, 2); tag(d, (720, 540), "Supply / Borrow / Repay", F(28, "demi"))
    arrow(d, (1480, 820), (1140, 880))
    badge(d, 1310, 850, 3); tag(d, (1160, 915), "callback", F(28, "demi"))
    arrow(d, (700, 885), (580, 885))
    arrow(d, (340, 810), (340, 670), TEAL)
    badge(d, 270, 740, 4); tag(d, (370, 722), "oracle too high?", F(28, "demi"), TEAL)
    tag(d, (370, 756), "withdraw all free cash", F(28, "demi"), TEAL)
    return im

def s_setup():
    im, d = new()
    head(d, "Live run", "Two lenders, one market, one collateral about to break")
    card(d, (90, 300, 700, 600), outline=TEAL, w=3)
    d.text((126, 330), "Alice", font=F(56, "bold"), fill=TEAL)
    para(d, (126, 420), "Lends 20,000 tUSD through a Lifeboat vault. Tolerance 10%.", F(36), TXT, 540)
    card(d, (1220, 300, 1830, 600), outline=RED, w=3)
    d.text((1256, 330), "Bob", font=F(56, "bold"), fill=RED)
    para(d, (1256, 420), "Lends 80,000 tUSD straight to Morpho. No protection.", F(36), TXT, 540)
    card(d, (760, 350, 1160, 550), outline=ORANGE, w=3)
    d.text((960, 400), "Morpho market", font=F(36, "bold"), fill=TXT, anchor="mt")
    d.text((960, 460), "100,000 tUSD lent", font=F(32), fill=MUTED, anchor="mt")
    arrow(d, (700, 450), (760, 450), TEAL); arrow(d, (1220, 450), (1160, 450), RED)
    card(d, (90, 700, 1830, 880))
    para(d, (126, 730), "The market's oracle says 1 tUSR = 1 tUSD, forever. tUSR trades in a Uniswap v3 pool on Base Sepolia. Next: tUSR breaks.", F(38), TXT, 1640)
    return im

def shot_slide(name, step, title, sub, boxes):
    im = Image.open(SHOTS / (name + ".png")).convert("RGB").resize((W, H))
    d = ImageDraw.Draw(im, "RGBA")
    for b in boxes:
        d.rectangle(b, fill=(255, 106, 40, 38), outline=ORANGE, width=5)
    d.rectangle((0, 950, W, H), fill=(10, 14, 20, 245))
    badge(d, 110, 1015, step)
    d.text((170, 975), title, font=F(44, "bold"), fill=TXT)
    d.text((170, 1030), sub, font=F(30), fill=MUTED)
    return im

def s_origin():
    return shot_slide("origin", 1, "Origin event: tUSR dumped on Uniswap", "Base Sepolia block 67824330, 16:05:34 UTC. 150,000 tUSR sold, the real price falls to about $0.16.",
                      [(630, 480, 850, 510), (630, 527, 975, 556), (630, 730, 1560, 805)])

def s_lasna():
    return shot_slide("lasna", 2, "Reactive transaction on Lasna", "The reactive contract saw the Swap and requested a callback to the vault. Confirmed, with the Base destination tx.",
                      [(715, 348, 815, 372), (236, 790, 830, 815), (230, 895, 1310, 927)])

def s_callback():
    return shot_slide("callback", 3, "Callback on Base: the vault evacuates", "Block 67824335, 16:05:35 UTC. 20,000 tUSD leave Morpho for Alice, 5 blocks and 1 second after the break.",
                      [(630, 483, 850, 510), (630, 527, 975, 556), (630, 868, 1430, 908)])

def s_result():
    im, d = new()
    head(d, "Result", "Alice is out in full. Bob is stuck.")
    d.text((90, 250), "5 blocks / 1 second", font=F(130, "heavy"), fill=ORANGE)
    d.text((96, 410), "origin swap, block 67824330, 16:05:34 UTC   to   evacuation, block 67824335, 16:05:35 UTC", font=F(34), fill=MUTED)
    card(d, (90, 520, 930, 900), outline=TEAL, w=3)
    d.text((126, 552), "Alice, with Lifeboat", font=F(44, "bold"), fill=TEAL)
    para(d, (126, 640), "20,000 tUSD withdrawn to her wallet by the callback. Her full deposit, back.", F(38), TXT, 760)
    card(d, (990, 520, 1830, 900), outline=RED, w=3)
    d.text((1026, 552), "Bob, without", font=F(44, "bold"), fill=RED)
    para(d, (1026, 640), "A drainer borrows the remaining 80,000 tUSD against worthless tUSR. Bob's withdrawal of 1 tUSD reverts: the market has no cash.", F(38), TXT, 760)
    return im

def s_tests():
    im, d = new()
    head(d, "Tests", "Four fork tests on real Morpho Blue and Uniswap v3")
    card(d, (60, 260, 1010, 900), fill=(6, 9, 13))
    lines = [("$ forge test", TXT), ("Ran 4 tests, LifeboatTest", MUTED), ("", MUTED), ("[PASS] test_lenderEscapesBeforeTheDrain", TEAL), ("[PASS] test_honestOracleMoveDoesNotEvacuate", TEAL), ("[PASS] test_strandedLenderIsPaidAsCashReturns", TEAL), ("[PASS] test_onlyOurReactiveCanTrigger", TEAL), ("", MUTED), ("4 passed; 0 failed; 0 skipped", TXT)]
    y = 290
    for t, c in lines:
        d.text((90, y), t, font=M(25), fill=c)
        y += 56
    items = [("Escape", "the lender leaves before the drain; the plain lender is stuck"), ("Honest move", "a price rise leaves the lender in place"), ("Stranded", "a partial exit is paid as cash returns"), ("Gate", "only the paired reactive contract can trigger")]
    y = 270
    for k, v in items:
        d.text((1080, y), k, font=F(38, "bold"), fill=ORANGE)
        y = para(d, (1080, y + 52), v, F(32), TXT, 760) + 28
    return im

def s_close():
    im, d = new()
    ring(d, 440, 440, 240)
    d.text((820, 250), "Lifeboat", font=F(170, "heavy"), fill=TXT)
    d.text((826, 470), "Set it once. Forget it.", font=F(64, "demi"), fill=ORANGE)
    d.text((826, 590), "github.com/Sakibimam/lifeboat-reactive", font=F(46), fill=TXT)
    d.text((826, 670), "Addresses, transaction links and tests are in the README.", font=F(34), fill=MUTED)
    dep = json.loads((HERE.parent / "deployments" / "all.json").read_text())
    d.text((90, 940), f"LifeboatReactive on Reactive Lasna: {dep['reactive']}", font=M(26), fill=MUTED)
    d.text((90, 985), f"LifeboatFactory on Base Sepolia:     {dep['factory']}", font=M(26), fill=MUTED)
    return im

MAKERS = [s_title, s_problem, s_gap, s_arch, s_setup, s_origin, s_lasna, s_callback, s_result, s_tests, s_close]

def run(*a):
    subprocess.run(a, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def main():
    text = (HERE / "script.md").read_text()
    clips = [c.strip() for c in re.split(r"^## \d+\. .*$", text, flags=re.M)[1:]]
    assert len(clips) == len(MAKERS), (len(clips), len(MAKERS))
    SLIDES.mkdir(exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="lifeboat-demo-"))
    parts = []
    for i, (clip, mk) in enumerate(zip(clips, MAKERS), 1):
        png, aiff, mp4 = SLIDES / f"{i:02d}.png", tmp / f"{i:02d}.aiff", tmp / f"{i:02d}.mp4"
        mk().save(png)
        run("say", "-v", "Samantha", "-r", "185", "-o", str(aiff), clip)
        dur = float(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(aiff)]).decode()) + 0.5
        run("ffmpeg", "-y", "-loop", "1", "-framerate", "25", "-i", str(png), "-i", str(aiff),
            "-af", "apad", "-t", f"{dur:.3f}", "-c:v", "libx264", "-tune", "stillimage", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-ar", "44100", "-ac", "2", "-b:a", "160k", str(mp4))
        parts.append(mp4)
    lst = tmp / "parts.txt"
    lst.write_text("".join(f"file '{p}'\n" for p in parts))
    run("ffmpeg", "-y", "-f", "concat", "-safe", "0", "-i", str(lst), "-c", "copy", "-movflags", "+faststart", str(HERE / "demo.mp4"))
    print("wrote", HERE / "demo.mp4")

if __name__ == "__main__":
    main()
