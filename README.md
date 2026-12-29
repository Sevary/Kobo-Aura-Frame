# Kobo Aura Frame

Picture-frame apps for the Kobo Aura (1st gen, N514). Each one is started from NickelMenu.

| Folder | What it shows | Notes |
|---|---|---|
| [`ShanShui/`](ShanShui/) | *Shan Shui Infinite* landscapes, generated on the device | [README.md](ShanShui/README.md) |
| [`Primitive/`](Primitive/) | Photos redrawn one triangle at a time | [README.md](Primitive/README.md) |

Each folder is a self-contained project: its `.adds/`, `src/` and `tools/` work as described in its notes,
with paths relative to that folder.

## Copy to the Kobo

1. If the C sources changed, build: `ShanShui/tools/build-shanshui.sh`, `Primitive/tools/build-primitive.sh`.
2. Run the packaging script:

   ```powershell
   powershell -File tools/package.ps1
   ```

3. Copy `dist/.adds` onto the Kobo and merge it with the `.adds` folder there.

`-NoImages` leaves out the Primitive pictures. `-Dev` adds the menu entries for SSH, Telnet and FTP (Telnet and
FTP have no password: use them on a trusted network only). NickelMenu must already be installed.

## Credits

These apps build on other people's work.

| Project | Author | Used for | Licence |
|---|---|---|---|
| [primitive](https://github.com/fogleman/primitive) | Michael Fogleman | The method behind `Primitive/`; its optimiser is rewritten in C for grey triangles | MIT |
| [shan-shui-inf](https://github.com/LingDong-/shan-shui-inf) | LingDong Huang | The landscape generator, ported to C in `ShanShui/` | MIT |
| [p5.js](https://github.com/processing/p5.js) | Processing Foundation and contributors | The Perlin noise in shan-shui-inf, ported to C in `noise.c` | LGPL-2.1 |
| [shan-shui-infinite](https://github.com/SoumyaK4/shan-shui-infinite) | SoumyaK4 | Reference copy of the generator | MIT |
| [FBInk](https://github.com/NiLuJe/FBInk) | NiLuJe | `fbink`, `fbdepth` and `libfbink`, shipped as binaries, and `fbink.h` | GPL-3.0-or-later |
| [KOReader](https://github.com/koreader/koreader) | KOReader contributors | `nickel.sh` follows its restart script closely; also the model for the frontlight and suspend | AGPL-3.0 |
| [NickelMenu](https://github.com/pgaskin/NickelMenu) | Patrick Gaskin | The menu entries that start the apps (installed separately) | MIT |
| [stb_image](https://github.com/nothings/stb) | Sean Barrett and contributors | Reading photos in `Primitive/` | Public domain |
| [newlib](https://sourceware.org/newlib/) | newlib contributors | C library inside `bin/shanshui` and `bin/primitive` | BSD-style, several |

vlasovsoft's Kobo apps were studied for comparison; see
[OTHERS-FINDINGS.md](ShanShui/OTHERS-FINDINGS.md).

## Downloads

- [FBInk v1.25.0](https://github.com/NiLuJe/FBInk/releases/tag/v1.25.0): already included, only needed to replace the binaries
- [NickelMenu](https://github.com/pgaskin/NickelMenu/releases): install this on the Kobo first

## Licence

This project is licensed under the [GNU AGPL-3.0](LICENSE). Third-party parts keep their own licences; the texts are
in [LICENSES/](LICENSES/).

The FBInk binaries are the unchanged v1.25.0 release for Kobo. Their source code is at
[NiLuJe/FBInk, tag v1.25.0](https://github.com/NiLuJe/FBInk/tree/v1.25.0).
