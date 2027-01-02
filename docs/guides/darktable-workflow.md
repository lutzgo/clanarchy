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
9. **Filmic rgb** again: fine-tune white and black
10. **Fine sharpening**: `workflow|sharpen|…`, only if needed, at 100 %
11. **Export**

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
i1Display Pro (MEASURED on miralda: `spotread` opens it as lgo, through the
existing `uaccess` rules). DisplayCAL and ArgyllCMS come with
`clanarchy.apps.graphics.power`.

Whether Umbriel applies an ICC profile or calibration curves has not been
checked, so assume it does not: a profile then helps only the applications
that apply it themselves, and darktable does.

1. Profile in DisplayCAL **without calibration curves** (tone curve *as
   measured*), since nothing would load them.
2. Copy the `.icc` to `~/.config/darktable/color/out/`.
3. In the darkroom, right-click the softproof button and pick it as the
   **display profile**.
4. Measure at the brightness you edit at, about 100 to 120 cd/m², and keep it
   there. No night-light tools.

A poor profile does more harm than plain sRGB: if the result looks odd, go
back to sRGB.
