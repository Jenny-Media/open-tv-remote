"""Generate the static product pages and render the app's published privacy policy."""
from html import escape
from pathlib import Path
import re
from shutil import copytree

ROOT = Path(__file__).resolve().parent
PUBLIC = ROOT / "dist"
SITE_URL = "https://remote.jenny.media"
STORE = "https://apps.apple.com/us/app/just-a-tv-remote/id6827777921"
SOURCE = "https://github.com/Jenny-Media/open-tv-remote"
PAGES = (("/", "Overview"), ("/compatibility/", "Compatibility"), ("/support/", "Support"), ("/privacy/", "Privacy"))


def links(active):
    return "".join(
        f'<a href="{url}" aria-current="page">{name}</a>' if url == active else f'<a href="{url}">{name}</a>'
        for url, name in PAGES[1:]
    )


def page(route, name, description, content, homepage=False):
    title = "Just a TV Remote · Jenny Media" if homepage else f"{name} · Just a TV Remote"
    html = f"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="description" content="{escape(description, quote=True)}">
  <meta name="apple-itunes-app" content="app-id=6827777921">
  <link rel="canonical" href="{SITE_URL}{route}">
  <meta property="og:url" content="{SITE_URL}{route}">
  <meta property="og:title" content="{escape(title, quote=True)}">
  <meta property="og:description" content="{escape(description, quote=True)}">
  <title>{title}</title>
  <link rel="icon" href="/assets/favicon.png" type="image/png">
  <link rel="apple-touch-icon" href="/assets/favicon.png">
  <link rel="stylesheet" href="/assets/site.css">
  <script src="/assets/theme.js"></script>
</head>
<body>
  <a class="skip" href="#content">Skip to content</a>
  <header class="site-header">
    <nav class="shell nav" aria-label="Main navigation">
      <a class="brand" href="/"><img src="/assets/favicon.png" width="30" height="30" alt="">Just a TV Remote</a>
      <div class="nav-controls">{links(route)}<button id="theme" class="theme" type="button" aria-label="Switch theme">☾</button></div>
    </nav>
  </header>
  <main id="content" class="{'shell' if homepage else 'page'}">
  {content}
  </main>
  <footer>
    <div class="shell footer-inner">
      <span>© 2026 Jenny Media LLC</span>
      <nav class="footer-links" aria-label="Footer">
        <a href="https://jenny.media/apps/">Apps by Jenny Media</a>
        <a href="{SOURCE}">Source code</a>
        <a href="/support/">Support</a>
        <a href="/privacy/">Privacy</a>
      </nav>
    </div>
  </footer>
</body>
</html>
"""
    destination = PUBLIC / route.strip("/") / "index.html"
    destination.parent.mkdir(exist_ok=True, parents=True)
    destination.write_text(html, encoding="utf-8")


page("/", "Overview", "A free TV remote for iPhone, iPhone Duo, and iPad. Control compatible Roku, Google TV, Android TV, Samsung, and LG webOS devices on your local network.", f"""
    <section class="hero" aria-labelledby="hero-title">
      <div class="hero-copy">
        <div class="product">
          <img src="/assets/favicon.png" width="48" height="48" alt="">
          <div>Just a TV Remote<small>iPhone · iPhone Duo · iPad</small></div>
        </div>
        <h1 id="hero-title">Your phone is your TV remote.</h1>
        <p class="lede">Navigate, type, and control playback from the device already in your hand. Free, with no ads or subscriptions.</p>
        <a class="buy" href="{STORE}"><img src="/assets/app-store-badge.svg" width="144" height="48" alt="Download on the App Store"></a>
      </div>
      <figure class="hero-art">
        <img src="/assets/duo-book.webp" width="1380" height="1003" fetchpriority="high" alt="Just a TV Remote on an open iPhone Duo, with the eyes-free touch surface on one side and TV controls on the other">
        <figcaption>Book mode on iPhone Duo</figcaption>
      </figure>
    </section>
    <section class="section" aria-labelledby="devices">
      <h2 id="devices">Controls that fit your device.</h2>
      <p class="section-lede">Use the same remote on iPhone, iPhone Duo, and iPad, with a layout shaped for each screen.</p>
      <div class="device-grid">
        <article class="device-card">
          <div class="device-preview"><img src="/assets/ipad.webp" width="1320" height="1012" loading="lazy" alt="On iPad in landscape, the directional pad and a full panel of TV and playback controls sit side by side"></div>
          <div class="device-body">
            <h3>iPad</h3>
            <p>Use the larger layout in portrait or landscape. In landscape, swap sides to put the main remote where you want it.</p>
          </div>
        </article>
        <article class="device-card">
          <div class="device-preview"><img src="/assets/iphone.webp" width="620" height="1265" loading="lazy" alt="A portrait iPhone shows a directional pad, channel and volume keys, and playback controls"></div>
          <div class="device-body">
            <h3>iPhone and iPhone Duo</h3>
            <p>Reach navigation, volume, and playback on iPhone. On iPhone Duo, the remote adapts when folded, fully open, or in Book or Tabletop mode.</p>
          </div>
        </article>
      </div>
    </section>
    <section class="section workflow" aria-labelledby="setup">
      <div>
        <h2 id="setup">Pair once, then pick up and play.</h2>
        <p>Connect your iPhone or iPad and TV to the same local network, choose your TV, and follow its pairing instructions.</p>
        <div class="website-links"><a href="/compatibility/">Check compatibility</a><a href="/support/">Get setup help</a></div>
      </div>
      <ul>
        <li><strong>Navigate your way.</strong> Use the directional pad, or drag and tap with the eyes-free joystick.</li>
        <li><strong>Find what to watch.</strong> Type in supported TV search fields and open TV apps on compatible models.</li>
        <li><strong>Keep it local.</strong> TV commands go directly over your network. An app account is unnecessary.</li>
      </ul>
    </section>
""", homepage=True)

page("/compatibility/", "Compatibility", "Supported TVs, iPhone, iPhone Duo, and iPad requirements for Just a TV Remote.", """
    <h1>Compatibility</h1>
    <p class="lede">Use Just a TV Remote on iPhone or iPad running iOS or iPadOS 17 or later. iPhone Duo supports folded, fully open, Book, and Tabletop layouts.</p>
    <h2>Supported TV platforms</h2>
    <p>Features vary by model and TV settings. Connect both devices to the same local network.</p>
    <ul class="brands">
      <li><strong>Roku</strong><span>Supports Roku TVs and compatible players. Volume and channel controls depend on your device.</span></li>
      <li><strong>Google TV and Android TV</strong><span>Pair using the code shown on the TV when prompted.</span></li>
      <li><strong>Samsung</strong><span>Approve the connection on the TV when it asks.</span></li>
      <li><strong>LG webOS</strong><span>Compatible models support a touchpad for pointing and scrolling.</span></li>
    </ul>
    <p><a href="/support/">See setup and troubleshooting</a></p>
""")

page("/support/", "Support", "Pair your TV, troubleshoot discovery, and contact Just a TV Remote support.", f"""
    <h1>Support</h1>
    <p class="lede">Get your TV connected and learn what to check when a control is unavailable.</p>
    <h2>Connect a TV</h2>
    <ol>
      <li>Connect your iPhone or iPad and your TV to the same local network.</li>
      <li>Open the app and allow Local Network access when asked.</li>
      <li>Choose your TV and follow the pairing instructions shown in the app or on the TV.</li>
    </ol>
    <h2>If the app can’t find your TV</h2>
    <p>Check that the TV is on. If you’re on guest Wi‑Fi, switch to the same network as the TV. In your device’s Settings, check that Just a TV Remote has Local Network access.</p>
    <h2>Typing in YouTube on an LG TV</h2>
    <p>YouTube on LG webOS can ignore text sent by the remote keyboard. Use the directional pad and OK to select letters on YouTube’s on-screen keyboard.</p>
    <h2>Contact</h2>
    <p>Email <a href="mailto:remote@jenny.media">remote@jenny.media</a> for help. Include your TV brand and model, device, app version, and what you saw. You can also <a href="{SOURCE}/issues">check or report an issue on GitHub</a>.</p>
""")


def inline(markdown):
    html = escape(markdown)
    html = re.sub(r"\[([^\]]+)\]\(((?:https://|mailto:)[^)]*)\)", r'<a href="\2">\1</a>', html)
    html = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", html)
    return re.sub(r"^_([^_]+)_$", r"<em>\1</em>", html)


policy = (ROOT.parent / "PRIVACY.md").read_text(encoding="utf-8")
sections = ['<h1>Privacy policy</h1>']
for block in policy.strip().split("\n\n"):
    if block.startswith("# "):
        continue
    if block.startswith("- "):
        sections.append("<ul>" + "".join(f"<li>{inline(line[2:])}</li>" for line in block.splitlines()) + "</ul>")
    else:
        sections.append(f"<p>{inline(block)}</p>")
page("/privacy/", "Privacy policy", "How Just a TV Remote handles local network access, saved TV settings, iCloud, and optional services.", "\n".join(sections))

copytree(ROOT / "assets", PUBLIC / "assets", dirs_exist_ok=True)
