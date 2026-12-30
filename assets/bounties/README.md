# Wanted poster artwork

The blank paper and winged portrait frame are original transparent artwork made with OpenAI’s built-in image generation tool. Highground supplies the lettering, portrait and reward at runtime.

Run `python3 tools/export_textures.py Bounty` from the repository root with ImageMagick 7. The exporter packs the art into power-of-two textures. `WantedArt.lua` draws the frame at 9:4 and stretches the middle of the paper to fit the content. The PNG sources stay outside the addon.

The [Rye typeface](https://github.com/google/fonts/tree/main/ofl/rye) and its SIL Open Font License ship together in `libs/HighgroundKit/media/`.
