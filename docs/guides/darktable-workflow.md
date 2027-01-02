# darktable: scene-referred workflow for the A7R V

For darktable 5.6.2 and raws from the **Sony ILCE-7RM5 (A7R V)**. The
processing order, preset names and module behaviour below were checked
against the darktable 5.6.2 source. Where something is a matter of taste,
it says so.

The `workflow|…` styles named here are in darktable on every machine that
has it (`modules/users/lgo/darktable-styles/`, imported at start-up). Apply
one in the lighttable's *styles* module, or in the darkroom's style button.

## The short version

1. **Style `workflow|base|A7R V`**: raw chromatic aberrations, capture
   sharpen, denoise (profiled), lens correction
2. **Exposure**: set the mid-tones
3. **Filmic rgb**, roughly: white and black relative exposure only, so that
   everything after is judged on a properly tone-mapped picture. Contrast
   stays at 1.0
4. **Color calibration**: set the white balance
5. **Tone equalizer**: only for high dynamic range (`workflow|tone|…`)
6. **Local contrast**: `workflow|local contrast|clarity` or `…|diffuse`
7. **Color equalizer**: individual colours
8. **Color balance rgb**: the overall grade, **and the global contrast**
9. **Filmic rgb** again, the **same** instance: fine-tune white and black
10. **Fine sharpening**: `workflow|sharpen|…`, only if needed, at 100 %
11. **Export** to **Immich** ([below](#export-to-immich))

Every step is one module instance. Never create a new instance for a step:
reopen the module. Filmic in particular exists once (a second one would tone
map twice). Extra instances come only from the styles that name them (local
contrast, sharpen, film looks).

Steps 4 to 8 follow darktable's processing order, so each module works on
what the one before it produced. Filmic comes early only because it decides
what the picture looks like: set it roughly first, finish it last. darktable
*processes* in its own fixed order, whatever order you open modules in.

## Processing order

white balance → highlight reconstruction → raw chromatic aberrations →
demosaic (with capture sharpen) → denoise (profiled) → lens correction →
exposure → tone equalizer → input color profile → color calibration →
diffuse or sharpen → contrast equalizer → color equalizer → color balance rgb
→ **filmic rgb** → local contrast → output color profile

What follows from it:

- Grading happens **before** filmic, on scene-referred data. That is intended.
- Color equalizer runs before color balance rgb.
- Diffuse or sharpen runs before filmic. Do not drag it to the end.
- The *local contrast* module runs after filmic and works on display-referred
  Lab data: avoid it. Both `workflow|local contrast|…` styles use modules
  that run before filmic (contrast equalizer, diffuse or sharpen).

## What darktable applies by itself

| Module | What to do |
|---|---|
| raw black/white point, input/output profile | leave alone |
| **white balance** | **camera reference** or **as shot to reference**, not plain *as shot*: color calibration does the adaptation, and doing it in both shows a "white balance applied twice" warning |
| highlight reconstruction | *inpaint opposed*; *segmentation based* for difficult highlights |
| color calibration | the real white balance control |
| exposure, filmic rgb | per image |

The tone mapper for new edits is **filmic**: `plugins/darkroom/workflow` is set
by `modules/users/lgo/darktable.nix`, because 5.6's default is sigmoid. AgX is
the third choice there and worth a test on contrasty images. Only ever use
**one** tone mapper.

## Reusing one module's settings on other images

No style needed:

| Where | Copy | Paste |
|---|---|---|
| lighttable, *history stack* module, or the keys | **selective copy…** (Ctrl+Shift+C), tick only e.g. color balance rgb | select the other images, **selective paste…** (Ctrl+Shift+V) |
| darkroom | the same keys work on the open image and on images selected in the filmstrip | |

Plain Ctrl+C / Ctrl+V copy and paste the whole edit. Leave out the modules
that belong to each image (exposure, white balance, lens correction): they
are set per image. The history stack module's *mode* decides what paste
does: **append** (the default) adds the copied modules to the target's
edit, replacing the same module instance; **overwrite** throws the target's
edit away first.

For settings you reuse often, a module **preset** is quicker than a style:
the module's presets menu (☰) → *store new preset*. It applies one module
with a click, and can be auto-applied by camera, lens or ISO.

## The base style: `workflow|base|A7R V`

| Module | Setting |
|---|---|
| raw chromatic aberrations | defaults (twice). It covers TCA, so lens correction leaves TCA out |
| demosaic | RCD, **capture sharpen** on, 8 iterations, **radius 0 and contrast sensitivity 0**: darktable then calculates both for each image (measured: radius 0.77 px, threshold 0.33 on a 24-70 GM II frame) |
| denoise (profiled) | darktable's defaults, wavelets; the profile is picked per image (5.6.2 has ILCE-7RM5 profiles) |
| lens correction | **embedded metadata**, **distortion & vignetting** |

Lens correction uses the correction data that Sony lenses write into the raw.
A lens that writes none, such as an adapted manual lens, gets no correction
from this style: use the Lensfun method by hand for those.

If capture sharpen halos on an image, lower its radius in demosaic. Raise
contrast sensitivity for noisy images.

## Tone

**Exposure**: set the mid-tones so the subject looks right. Ignore the
highlights at this stage.

**Color calibration**, CAT tab: start from *as shot in camera*, or use the
picker on something neutral.

**Tone equalizer**, high dynamic range only. `workflow|tone|compress
shadows+highlights soft` or `… medium` is the quick route. By hand:
masking tab, *preserve details* EIGF; advanced tab, the wand next to *mask
exposure compensation*, then next to *mask contrast compensation*; then move
the nodes or scroll over the image. An orange triangle means the **mask**
histogram runs past an end, not that the photo clips.

**Filmic rgb** (colour science v7, the default for new edits):

| Tab | Control | Use |
|---|---|---|
| scene | white relative exposure | raise to keep more highlight detail |
| scene | black relative exposure | lower to keep more shadow detail |
| look | contrast | **leave at 1.0** (the 5.6 default) |
| look | highlights saturation mix | positive keeps highlight colour, negative bleaches it |

Filmic's job is to fit the scene's dynamic range into the display's. Its
contrast steepens the mid-tones, which squeezes the highlights and shadows
harder and costs colour at both ends. Add contrast in color balance rgb
instead.

## Local contrast

Two styles, both before filmic on scene-referred data. Use one, not both:

| Style | Module and preset | Strength (MEASURED) | Tune with |
|---|---|---|---|
| `workflow\|local contrast\|clarity` | contrast equalizer, *clarity* | strong: detail contrast +35 % | the luma curve per detail size; or the module's opacity |
| `workflow\|local contrast\|diffuse` | diffuse or sharpen, *local contrast \| normal* | subtle: +5 to 8 % | iterations; edge sensitivity against halos |

Strength is the rise in mean local deviation from an unstyled render of an
A7R V frame at three detail sizes (2, 8 and 32 px): clarity +34 to 36 % at
every size, diffuse most on fine detail. The contrast equalizer is the classic, lighter choice
and the more direct to tune; diffuse or sharpen is heavier but fine on the
GPU. The old advice "contrast equalizer instead of local contrast" is about
the *local contrast* module after filmic, not about diffuse or sharpen,
which came later (darktable 3.8).

## Colour

First **color equalizer** for single colours (hue, saturation and brightness
per colour), then **color balance rgb** for the overall grade: contrast,
global chroma, then saturation and chroma for shadows, mid-tones and
highlights; reduce shadow saturation here. That is their processing order.
*Color harmonizer* is optional.

## Fine sharpening

With capture sharpen on, most images need nothing more. The `workflow|sharpen|…`
styles add their own diffuse or sharpen instance (named *sharpen* or *lens
deblur*), so they do not replace `workflow|local contrast|diffuse`:

| Style | For |
|---|---|
| `normal`, `strong` | general crispness |
| `lens deblur soft` / `medium` / `hard` | a slightly soft lens or focus |

Tuning: too strong or too weak, change **iterations** first. Halos: raise
**edge sensitivity**. Noise in flat areas: raise **variance threshold**. The
preview is only exact at 100 %.

*sharpen demosaicing | no AA filter* (the A7R V has no anti-aliasing filter)
is an alternative to capture sharpen, never in addition to it.

## Black and white

`workflow|B&W|…`: **one** color calibration instance that does both jobs, the
white balance (*as shot in camera*, CAT16, read from each raw) and then the
film's grey mix.

| Style | Conversion |
|---|---|
| `classic HP5+`, `classic FP4+` | ILFORD film presets, moderate contrast |
| `DELTA 100`, `DELTA 400-3200` | ILFORD film presets |
| `luminance` | plain luminance |
| `soft Acros` | Fuji Acros 100 plus tone equalizer *compress … soft* |

**It replaces the image's color calibration.** A white balance picked by hand
in that instance is lost, so apply the B&W style first, then adjust the CAT tab
in the same instance. darktable cannot do it as a second instance from a style:
on import it renumbers a style's instances from 0, so a one-instance style
always lands on the first.

Not a style, by hand:

- **Dramatic** look: color calibration's gray tab, more R (darker sky,
  lighter skin). Keep the sum above zero; *normalize channels* keeps the
  brightness.
- **Toning control by original colour**: a second color calibration instance
  for the conversion, moved (Ctrl+Shift+drag) between color equalizer and
  color balance rgb; color equalizer's *brightness* tab then sets how light
  each colour becomes.
- **Split toning**: color balance rgb, 4 ways tab: cool shadows, warm
  highlights.

## Film looks

`workflow|film|…`: look-alikes of the **Cyberpunk** 35 mm films, which are
Kodak Vision3 cinema negative re-spooled without its anti-halation backing
and developed in C-41. Judged by eye against a night frame, not measured
against real scans: an impression of the film, not a copy.

| Style | Film | Parts |
|---|---|---|
| `Cyberpunk 800T` | Vision3 500T (also sold as 320T, 640T) | 500T LUT, halation, coarse grain |
| `Cyberpunk 800T daylight` | the same, shot in daylight | + tungsten film's blue cast |
| `Cyberpunk 400D` | Vision3 250D | 250D LUT, lighter halation, medium grain |

Each part is its own module instance, so a style adds to an edit and does
not replace the white balance or the grade (MEASURED: on an image with a
color calibration and a color balance rgb, both stayed and the style added
its own instances):

- **Colour**: LUT 3D with a spektrafilm Vision3 LUT (below), after filmic.
- **Blue cast** (daylight only): a second color calibration instance,
  *tungsten film*, adapting from illuminant A. That is what a film balanced
  for 3200 K does under daylight. Blue minus red rose from −8.6 to +30.5
  on the test frame.
- **Halation**: a color balance rgb instance, *halation*, with a red-orange
  global offset behind a parametric mask on bright scene luminance, blurred
  60 px. The glow lands on and around light sources, over dark objects too,
  as on the film. Hue 45°: 20° rendered magenta.
- **Grain**: the grain module, lightness channel.

The LUT darkens and adds contrast, as the dense 2383 print does (MEASURED:
mean RGB 31 instead of 47 on the test frame): raise exposure after applying.
A LUT missing from the LUT folder leaves the image unchanged, with only
`[lut3d] invalid cube file` in darktable's log.

Tune each part in its own instance: the halation instance's chroma and mask
blur, the grain module's strength. The real blue cast depends on the
daylight's colour, so adjust *tungsten film*'s illuminant if it is too much.

**The LUTs** are not in the repository. They sit in the LUT folder, which
syncs through Nextcloud, at `~/goclan/Hobbys/Fotografie/LUT/spektrafilm/`:

| File | SHA-256 |
|---|---|
| `VISION3-500T-SRGB.cube` | `987c6aa3dc7ce54d54c5b420be18b9069cac7e7c4d1e388cc03adeb4eb6ee51f` |
| `VISION3-250D-SRGB.cube` | `8a1cdc48446ebeec64b98cbdb3b12dc3f5b9b416de350c0a1e7f8f54f816b6f7` |

They are from [M-MODE's free LUTs](https://github.com/monoproxy/m-mode-luts)
(commit `29f78a6`, folder `luts/spektrafilm/`), baked from
[spektrafilm](https://github.com/andreavolpato/spektrafilm) by Andrea
Volpato, a spectral film simulation. Licence CC BY-SA 4.0: free to use and
share with credit, and the licence files sit beside the LUTs. They model
the negative printed on Kodak 2383 cinema print film, while a Cyberpunk
roll is C-41 developed and lab-scanned, which renders more like RA-4
paper. spektrafilm's own builder can make that variant (Vision3 on Portra
Endura paper) but was not run here. M-MODE has no 50D LUT, so there is no
Cyberpunk 100D style.

## Export to Immich

The export module's *target storage* has an **Immich** entry (darktable's
`immich.lua`, on miralda and jens). It uploads the export straight to
photos.goclan.org and remembers, in two tags on the image
(`immich|asset|…`, `immich|change|…`), which asset it became:

- **Skip unchanged** (on): an image exported before and not edited since is
  skipped without asking the server.
- **Re-export behavior**, for an edited image: *Delete/Trash & Stack* (the
  default) trashes the old version and stacks the new one in its place, so
  the library keeps one picture and its albums.
- **Album mode**: *Copy albums from existing asset* (the default) puts a
  re-export into the old version's albums. *Copy existing + Custom* or *Use
  Album Title* also add it to the album in *Album Title*, which is created if
  needed and prefilled with the roll's folder name.

The file format is chosen below it as for any export (JPEG). RAWs never go
to Immich: they stay in `~/Pictures/Darktable` (Syncthing).

The server and the key are set by the configuration, so there is nothing to
fill in under *preferences → lua options*. The key is the clan var
`darktable-immich-key`, one for both laptops, minted in Immich under
*Account Settings → API Keys* with these permissions: `asset.read`,
`asset.upload`, `asset.update`, `asset.delete`, `album.read`,
`album.create`, `albumAsset.create`, `stack.create`. A failed export names
a missing one.

## GPU

darktable runs its pipeline on the GPU through OpenCL
(`modules/apps/graphics.nix`), and `opencl=true` is managed in darktablerc
because darktable turns it off itself after a start without a device.

| Machine | GPU | OpenCL driver |
|---|---|---|
| miralda | Radeon 780M | Mesa Rusticl (`mesa.opencl`) |
| jens | Iris Xe (Gen12) | Intel compute runtime |

MEASURED on miralda, 2026-12-29: with only ROCm's OpenCL driver, darktable 5.6.2
lists the platform but leaves it inactive ("0 device"); with `mesa.opencl` it
uses the 780M ("OpenCL … AVAILABLE and ENABLED"). jens was not tested. Check
either with `darktable-cltest`.

The nixpkgs build includes 5.6's ONNX-based AI features (`neural_restore`
is installed). They were not tried here.

**Back up `~/.config/darktable` before a major darktable update**: a library
opened by a newer darktable cannot be opened by an older one.

## Display calibration

The X-Rite / Calibrite **Display Pro HL** works with ArgyllCMS as an
i1Display Pro (MEASURED on miralda: it opens as lgo, through the existing
`uaccess` rules). ArgyllCMS and DisplayCAL come with
`clanarchy.apps.graphics.power`.

**Umbriel colour-manages the whole screen** (1.1.0): an output's
`color_profile` (an ICC file) with `sdr_gamut = "srgb"` maps everything
untagged, which is nearly every application, from sRGB into the panel's
measured primaries, and applies the profile's `vcgt` calibration curves.
`umbriel color` shows the state (`mapping staged: yes, vcgt staged: yes`).
Umbriel imports matrix-shaper profiles only with **one shared curve** for
the three channels, which is Argyll's `colprof -aS`.

So **darktable's display profile stays sRGB**. Picking the panel profile in
darktable as well would correct twice.

### miralda (done 2027-01-02)

`machines/miralda/eDP-1.icc`, set in `machines/miralda/configuration.nix`.
Measured at 40 % backlight:

| | Bare panel | Through the profile |
|---|---|---|
| White | 179 cd/m² at 60 %; 90 cd/m² at 40 % | 90 cd/m² |
| White point | 6658 K, 1.0 ΔE from daylight | **6528 K, 0.2 ΔE** |
| Gamma | 2.20 | 2.20 |
| Contrast | 1509 : 1 | 1412 : 1 |

Profile accuracy 0.19 ΔE2000 average, 0.92 maximum (`profcheck`). The panel
covers 96 % of sRGB, 70 % of Adobe RGB, 69 % of Display P3: an sRGB-class
screen. **Edit at 40 % backlight**: the profile is exact at the brightness
it was measured at.

### Measuring (again, or another machine)

The script and every measurement sit in `~/goclan/Hobbys/Fotografie/ICC/`:
`profile-miralda.sh report` (bare-panel report, 1 minute), `full`
(calibrate and profile, about 40 minutes) or `profile` (profile with the
same day's calibration, about 7 minutes). Before it runs:

1. Screen on for 30 minutes, the editing brightness set, no night light,
   laptop on mains.
2. The meter's diffuser **swung away** ("sensor in wrong position … ambient
   filter" otherwise), the lens flat on the screen centre, the weight behind
   the lid.
3. Umbriel must not be mapping the output: `umbriel config unset
   'output."eDP-1".color_profile'` first, or the script refuses.
4. Nobody touches the laptop: any key aborts a reading.

Then copy the new `.icc` over `machines/<machine>/eDP-1.icc`. Live, without a
deploy: `umbriel config set 'output."eDP-1".color_profile' '"<path>"'` and
`… sdr_gamut '"srgb"'` (memory only, until the next login).
