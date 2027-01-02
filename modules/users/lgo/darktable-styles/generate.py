#!/usr/bin/env python3
"""Rebuild the workflow|… styles (docs/guides/darktable-workflow.md).

The .dtstyle files beside this script are darktable's own exports. Their
params come from darktable's built-in presets, except where a struct is
packed here from darktable 5.6.2's source defaults. Re-run after a darktable
update that bumps one of these modules' versions:

  1. Start darktable once with a scratch --configdir, so data.db holds the
     built-in presets, then quit.
  2. python3 -I generate.py <configdir>/data.db
  3. Start darktable on that configdir with a luarc that runs
     dt.styles.export(s, "<dir>", true) for every style named "workflow|…".
  4. Copy the exports here, keeping the file names.

Two traps, both found the hard way:
  * On import, darktable renumbers a style's instances from 0 per module, so
    a style can never ADD a second color calibration instance. It would
    replace the white-balance one. The B&W styles therefore carry the white
    balance themselves: illuminant "as shot in camera" (resolved per image)
    plus CAT16, then the film preset's grey mix.
  * The lens step needs has_been_set=TRUE, or darktable swaps in the image
    defaults and TCA comes back. With the embedded-metadata method, the
    camera and lens name fields are unused, so the style fits any Sony lens
    that writes correction data.
"""
import sqlite3
import struct
import sys

db = sqlite3.connect(sys.argv[1])


def preset(name, op):
    row = db.execute(
        "SELECT op_version, op_params, blendop_params, blendop_version"
        " FROM presets WHERE name=? AND operation=?",
        ("_builtin_" + name, op),
    ).fetchone()
    assert row, name
    return row


_, _, BLEND, BLEND_V = preset("local contrast | normal", "diffuse")


def bw(film):
    v, p, b, bv = preset("monochrome | " + film, "channelmixerrgb")
    p = bytearray(p)
    struct.pack_into("<i", p, 120, 10)  # illuminant: DT_ILLUMINANT_CAMERA
    struct.pack_into("<i", p, 132, 1)  # adaptation: DT_ADAPTATION_CAT16
    return (v, "channelmixerrgb", bytes(p), b, bv, "", 0)


def from_preset(name, op, multi_name=""):
    v, p, b, bv = preset(name, op)
    return (v, op, p, b, bv, multi_name, 1 if multi_name else 0)


def denoise_default():
    # denoiseprofile v12 reload_defaults(), with the profile auto-detected
    v, p, b, bv = preset("wavelets: chroma only", "denoiseprofile")
    p = bytearray(p)
    struct.pack_into("<ff", p, 8, 1.0, 1.0)  # strength, shadows
    for band in range(7):  # y[DT_DENOISE_PROFILE_Y0][band] = 0.5
        struct.pack_into("<f", p, 228 + (4 * 7 + band) * 4, 0.5)
    struct.pack_into("<i", p, 412, 1)  # compensate_hilite_pres
    return (v, "denoiseprofile", bytes(p), b, bv, "", 0)


BASE = [
    # cacorrect v2: avoidshift off, iterations twice
    (2, "cacorrect", struct.pack("<ii", 0, 2), BLEND, BLEND_V, "", 0),
    # demosaic v6: RCD, capture sharpen on, radius 0 and contrast 0 = per image
    (6, "demosaic",
     struct.pack("<ifiiiffffifi", 0, 0.0, 0, 5, 1, 0.2, 0.0, 0.0, 0.0, 8, 0.0, 1),
     BLEND, BLEND_V, "", 0),
    denoise_default(),
    # lens v10: embedded metadata, distortion & vignetting, has_been_set
    (10, "lens",
     struct.pack("<iiifffffi128s128siffffff" "fifi" "fff2f",
                 0, 6, 0, 1.0, 0.0, 0.0, 0.0, 1000.0, 1, b"", b"", 0, 1.0, 1.0,
                 1.0, 1.0, 1.0, 1.0, 1.0, 1, 1.0, 1, 0.0, 0.5, 0.5, 0.0, 0.0),
     BLEND, BLEND_V, "", 0),
]

WB = "Color calibration: white balance as shot in camera (CAT16), then monochrome | "

STYLES = [
    ("workflow|base|A7R V",
     "Base for every raw: raw chromatic aberrations, capture sharpen (radius and "
     "contrast computed per image), denoise (profiled, profile detected per image), "
     "lens correction from the embedded metadata, distortion and vignetting only "
     "(raw chromatic aberrations covers TCA)", BASE),
    ("workflow|local contrast|clarity",
     "Local contrast before filmic (contrast equalizer, preset clarity)",
     [from_preset("clarity", "atrous")]),
    ("workflow|local contrast|diffuse",
     "Local contrast before filmic (diffuse or sharpen, preset local contrast | normal)",
     [from_preset("local contrast | normal", "diffuse", "local contrast")]),
] + [
    ("workflow|sharpen|" + label, desc, [from_preset(p, "diffuse", inst)])
    for label, p, inst, desc in [
        ("normal", "sharpness | normal", "sharpen", "Fine sharpening, second diffuse or sharpen instance (preset sharpness | normal)"),
        ("strong", "sharpness | strong", "sharpen", "Fine sharpening, second diffuse or sharpen instance (preset sharpness | strong)"),
        ("lens deblur soft", "lens deblur | soft", "lens deblur", "Slightly soft lens or focus (preset lens deblur | soft)"),
        ("lens deblur medium", "lens deblur | medium", "lens deblur", "Soft lens or focus (preset lens deblur | medium)"),
        ("lens deblur hard", "lens deblur | hard", "lens deblur", "Very soft lens or focus (preset lens deblur | hard)"),
    ]
] + [
    ("workflow|tone|compress shadows+highlights " + s,
     f"High dynamic range (tone equalizer, compress shadows/highlights | EIGF | {s})",
     [from_preset(f"compress shadows/highlights | EIGF | {s}", "toneequal")])
    for s in ("soft", "medium")
] + [
    ("workflow|B&W|" + label, WB + film, [bw(film)])
    for label, film in [
        ("classic HP5+", "ILFORD HP5+"),
        ("classic FP4+", "ILFORD FP4+"),
        ("DELTA 100", "ILFORD DELTA 100"),
        ("DELTA 400-3200", "ILFORD DELTA 400 - 3200"),
        ("luminance", "luminance-based"),
    ]
] + [
    ("workflow|B&W|soft Acros", "Acros 100 conversion plus tone equalizer compress soft",
     [bw("Fuji Acros 100"),
      from_preset("compress shadows/highlights | EIGF | soft", "toneequal")]),
]

# ---- Film looks (docs/guides/darktable-workflow.md, "Film looks") --------
# The colour is a spektrafilm Vision3 LUT in the LUT folder (the lut3d root,
# plugins/darkroom/lut3d/def_path); grain and halation are not in the LUT.
LUT_DIR = "spektrafilm"


def lut3d(cube):
    # lut3d v3: path relative to the LUT folder, sRGB, tetrahedral, no
    # compressed LUT. Pipe position: right after filmic, display-referred.
    p = struct.pack("<512sii", f"{LUT_DIR}/{cube}".encode(), 0, 0)
    p += struct.pack("<i", 0) + bytes(2048 * 2 * 3) + bytes(128)
    return (3, "lut3d", p, BLEND, BLEND_V, "", 0)


def grain(coarseness, strength):
    # grain v2: lightness channel; coarseness in the GUI's ISO-like units
    p = struct.pack("<ifff", 2, coarseness / 213.2, strength, 100.0)
    return (2, "grain", p, BLEND, BLEND_V, "", 0)


def tungsten_in_daylight():
    # A second color calibration instance that adapts from illuminant A
    # (3200 K-ish) to the pipe's white: what a tungsten-balanced film does
    # under daylight, the blue cast. The first instance keeps the real WB.
    v, p, b, bv = preset("basic channel mixer", "channelmixerrgb")
    p = bytearray(p)
    struct.pack_into("<i", p, 120, 1)  # illuminant: DT_ILLUMINANT_A
    struct.pack_into("<i", p, 132, 1)  # adaptation: DT_ADAPTATION_CAT16
    return (v, "channelmixerrgb", bytes(p), b, bv, "tungsten film", 1)


def halation_blend():
    # Parametric mask on scene luminance (g_in), blurred: covers the light
    # sources and spills around them; the red lands there, as halation does.
    b = bytearray(BLEND)
    struct.pack_into("<IiIffIiI", b, 0,
                     1 | 4,     # mask_mode: enabled + conditional
                     4,         # blend_cst: RGB scene
                     0x18,      # blend_mode: normal
                     0.0, 100.0,
                     0,         # mask_combine
                     0,         # mask_id
                     1 << 0)    # blendif: g_in only
    struct.pack_into("<f", b, 40, 60.0)  # blur_radius
    struct.pack_into("<4f", b, 68, 0.5, 1.0, 1.0, 1.0)  # g_in: from ~+1.5 EV over grey
    return bytes(b)


HALATION_HUE = 45.0  # red-orange; 20° renders magenta (MEASURED, see the guide)


def halation(chroma):
    # color balance rgb v5: global offset towards red-orange (hue 20°)
    v, _, _, bv = preset("basic colorfulness | standard", "colorbalancergb")
    vals = [0.0] * 32
    vals[9], vals[10], vals[11] = 0.0, chroma, HALATION_HUE  # global Y, C, H
    vals[12], vals[14] = 1.0, 1.0                     # shadows/highlights weight
    vals[28], vals[30] = 0.1845, 0.1845               # grey fulcrums
    p = struct.pack("<32fi", *vals, 1)                # saturation formula v5
    return (v, "colorbalancergb", p, halation_blend(), bv, "halation", 1)


FILM = [
    ("workflow|film|Cyberpunk 800T",
     "Vision3 500T repack, C-41: spektrafilm Vision3 500T LUT, halation, coarse grain",
     [halation(0.25), lut3d("VISION3-500T-SRGB.cube"), grain(1600, 30.0)]),
    ("workflow|film|Cyberpunk 800T daylight",
     "The same, shot in daylight: tungsten film's blue cast added",
     [tungsten_in_daylight(), halation(0.25), lut3d("VISION3-500T-SRGB.cube"),
      grain(1600, 30.0)]),
    ("workflow|film|Cyberpunk 400D",
     "Vision3 250D repack, C-41: spektrafilm Vision3 250D LUT, halation, medium grain",
     [halation(0.18), lut3d("VISION3-250D-SRGB.cube"), grain(800, 22.0)]),
]
STYLES += FILM

for name, desc, items in STYLES:
    old = db.execute("SELECT id FROM styles WHERE name=?", (name,)).fetchone()
    if old:
        db.execute("DELETE FROM style_items WHERE styleid=?", old)
        db.execute("DELETE FROM styles WHERE id=?", old)
    sid = db.execute(
        "INSERT INTO styles(name, description, iop_list) VALUES (?, ?, NULL)", (name, desc)
    ).lastrowid
    for num, (v, op, p, b, bv, mname, edited) in enumerate(items):
        # A named instance is an extra one, next to the module's first.
        prio = 1 if mname not in ("", "local contrast") else 0
        db.execute(
            "INSERT INTO style_items VALUES (?, ?, ?, ?, ?, 1, ?, ?, ?, ?, ?)",
            (sid, num, v, op, p, b, bv, prio, mname, edited),
        )
db.commit()
print(len(STYLES), "styles written")
