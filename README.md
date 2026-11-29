# kindle-lifeops

Tessa's KOReader plugin for her jailbroken Kindle Paperwhite: Life Ops sync, the reader's top and bottom lines, the lock screen, and (coming) the home and Today screens.

The Kindle updates itself from this repo: after each sync it reads `manifest.json`, and when the version is newer it downloads the listed files, then restarts KOReader.

No tokens or personal data live here. The Kindle's Life Ops tokens are in `koreader/lifeops_tokens.txt` on the device only.

Fonts: DM Sans, Cormorant Garamond and Playfair Display, under the SIL Open Font License (`fonts/OFL-fonts.txt`).

Release: `NOTES="what changed" python3 tools/release.py`, then commit and push.
