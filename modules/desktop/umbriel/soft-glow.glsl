// A softer take on community-umbriel-shaders' cursor/glow: half the peak
// opacity (0.25 instead of 0.5), a tighter falloff and a gentler breath.
vec4 cursor(vec2 uv) {
    vec4 c = umbriel_sample(uv);
    float d = distance(uv, umbriel_pointer) * 2.0;
    float breath = 0.9 + 0.1 * sin(umbriel_time * 2.0);
    vec4 tint = umbriel_palette_count > 0 ? umbriel_palette_at(0.0) : vec4(0.48, 0.64, 1.0, 1.0);
    float halo = exp(-d * d * 9.0) * 0.25 * breath;
    return c * (1.0 - halo) + tint * halo;
}
