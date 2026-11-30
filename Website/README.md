# Just a TV Remote website

`python3 Website/build.py` renders the static site and copies its assets to `Website/dist/`.
Serve that directory locally with `python3 -m http.server --directory Website/dist 8080`.
The privacy page uses the repository's [privacy policy](../PRIVACY.md).

The Vercel project `just-a-tv-remote` serves [remote.jenny.media](https://remote.jenny.media/).
Deploy the generated static output from the website commit.
