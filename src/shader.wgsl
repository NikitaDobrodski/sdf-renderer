struct Uniforms {
    cam_pos:     vec3<f32>,
    time:        f32,
    cam_forward: vec3<f32>,
    width:       f32,
    cam_right:   vec3<f32>,
    height:      f32,
    cam_up:      vec3<f32>,
    _pad:        f32,
};

@group(0) @binding(0) var<uniform> u: Uniforms;

struct VertexOut {
    @builtin(position) pos: vec4<f32>,
    @location(0)       uv:  vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) idx: u32) -> VertexOut {
    var positions = array<vec2<f32>, 6>(
        vec2(-1.0, -1.0), vec2( 1.0, -1.0), vec2(-1.0,  1.0),
        vec2(-1.0,  1.0), vec2( 1.0, -1.0), vec2( 1.0,  1.0),
    );
    let p = positions[idx];
    var out: VertexOut;
    out.pos = vec4(p, 0.0, 1.0);
    out.uv  = p;
    return out;
}

// ─── ШУМ ──────────────────────────────────────────────────

fn hash3(p: vec3<f32>) -> f32 {
    return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

fn noise3(p: vec3<f32>) -> f32 {
    let i = floor(p);
    let f = fract(p);
    let u = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(
            mix(hash3(i+vec3(0.,0.,0.)), hash3(i+vec3(1.,0.,0.)), u.x),
            mix(hash3(i+vec3(0.,1.,0.)), hash3(i+vec3(1.,1.,0.)), u.x), u.y),
        mix(
            mix(hash3(i+vec3(0.,0.,1.)), hash3(i+vec3(1.,0.,1.)), u.x),
            mix(hash3(i+vec3(0.,1.,1.)), hash3(i+vec3(1.,1.,1.)), u.x), u.y),
        u.z);
}

fn fbm(p: vec3<f32>) -> f32 {
    var v = 0.0; var a = 0.5; var q = p;
    for (var i = 0; i < 5; i++) { v += a * noise3(q); a *= 0.5; q *= 2.1; }
    return v;
}

// ─── ЗВЁЗДЫ ───────────────────────────────────────────────

fn stars(rd: vec3<f32>) -> f32 {
    let p  = rd * 200.0;
    let ip = floor(p);
    let fp = fract(p);
    let h  = hash3(ip);
    return smoothstep(0.97, 1.0, h) * smoothstep(0.05, 0.0, length(fp - 0.5));
}

// ─── ПЕРЕСЕЧЕНИЕ СФЕРЫ ────────────────────────────────────

fn sphere_intersect(ro: vec3<f32>, rd: vec3<f32>, center: vec3<f32>, r: f32) -> vec2<f32> {
    let oc = ro - center;
    let b  = dot(oc, rd);
    let c  = dot(oc, oc) - r * r;
    let h  = b * b - c;
    if h < 0.0 { return vec2(-1.0); }
    let sq = sqrt(h);
    return vec2(-b - sq, -b + sq);
}

// ─── КОЛЬЦО ───────────────────────────────────────────────

fn ring_intersect(ro: vec3<f32>, rd: vec3<f32>,
                  center: vec3<f32>, normal: vec3<f32>,
                  r_inner: f32, r_outer: f32) -> f32 {
    let denom = dot(rd, normal);
    if abs(denom) < 0.0001 { return -1.0; }
    let t = dot(center - ro, normal) / denom;
    if t < 0.0 { return -1.0; }
    let p    = ro + rd * t - center;
    let dist = length(p);
    if dist < r_inner || dist > r_outer { return -1.0; }
    return t;
}

fn ring_color(p: vec3<f32>, center: vec3<f32>,
              r_inner: f32, r_outer: f32,
              moon_pos: vec3<f32>) -> vec4<f32> {
    let dist = length(p - center);
    let grad = (dist - r_inner) / (r_outer - r_inner);

    // Зазоры — деление Кассини
    let cassini = smoothstep(0.02, 0.0, abs(grad - 0.45)) * 0.9;
    let gap2    = smoothstep(0.015, 0.0, abs(grad - 0.72)) * 0.7;

    // Полосы плотности
    var band  = sin(grad * 80.0) * 0.5 + 0.5;
    let band2 = sin(grad * 25.0) * 0.3 + 0.7;

    // Магнитное возмущение от ближайшего спутника
    let moon_dist_xz = length((p - center).xz - (moon_pos - center).xz);
    let disturbance  = smoothstep(2.5, 0.0, moon_dist_xz);
    let wave         = sin(moon_dist_xz * 8.0 - u.time * 3.0) * 0.5 + 0.5;
    band = mix(band, wave, disturbance * 0.6);

    // Цвет
    let col_a = vec3(0.72, 0.58, 0.38);
    let col_b = vec3(0.88, 0.78, 0.60);
    // Возмущение немного меняет цвет
    let col_disturb = vec3(0.80, 0.70, 0.50);
    var col = mix(col_a, col_b, band * band2);
    col = mix(col, col_disturb, disturbance * 0.3);

    var density = smoothstep(0.0, 0.08, grad) * smoothstep(1.0, 0.92, grad);
    density *= band2 * 0.85;
    density *= (1.0 - cassini) * (1.0 - gap2);

    return vec4(col, density);
}

// ─── ГАЗОВЫЙ ГИГАНТ ───────────────────────────────────────

fn giant_color(p: vec3<f32>, planet_center: vec3<f32>) -> vec3<f32> {
    let n   = normalize(p - planet_center);
    let rot = u.time * 0.04;
    let cr  = cos(rot); let sr = sin(rot);
    let rn  = vec3(cr*n.x - sr*n.z, n.y, sr*n.x + cr*n.z);

    let lat = rn.y;
    let t   = u.time;

    let turb_offset = vec3(t * 0.008, 0.0, t * 0.005);
    let turb  = fbm(rn * 3.5 + turb_offset);
    let turb2 = fbm(rn * 7.0 + turb_offset * 1.5 + vec3(1.3, 0.7, 2.1));

    let band  = sin(lat * 16.0 + turb * 4.0) * 0.5 + 0.5;
    let band2 = sin(lat * 32.0 + turb2 * 3.0 + t * 0.02) * 0.5 + 0.5;
    let band3 = sin(lat * 8.0  + turb * 2.0  - t * 0.015) * 0.5 + 0.5;

    let zone   = vec3(0.88, 0.80, 0.65);
    let belt   = vec3(0.55, 0.32, 0.15);
    let belt2  = vec3(0.42, 0.22, 0.10);
    let bright = vec3(0.92, 0.85, 0.70);

    var col = mix(zone, belt, band);
    col = mix(col, belt2, band2 * 0.5);
    col = mix(col, bright, band3 * 0.25);
    col = mix(col, zone, turb2 * 0.2);

    let spot_angle = t * 0.008;
    let sc = cos(spot_angle); let ss = sin(spot_angle);
    let spot_rn   = vec3(sc*0.35, 0.22, ss*0.35);
    let spot_dist = length(rn - spot_rn);
    let spot_shape = smoothstep(0.22, 0.05, spot_dist);
    let spot_inner = smoothstep(0.08, 0.18, spot_dist) * spot_shape;
    col = mix(col, vec3(0.60, 0.18, 0.08), spot_shape * 0.85);
    col = mix(col, vec3(0.75, 0.30, 0.12), spot_inner * 0.5);

    let vortex1 = smoothstep(0.09, 0.01, length(rn - vec3(cr*0.6, 0.45, sr*0.6)));
    let vortex2 = smoothstep(0.07, 0.01, length(rn - vec3(cr*0.5, 0.55, sr*0.5)));
    col = mix(col, vec3(0.88, 0.82, 0.70), vortex1 * 0.6);
    col = mix(col, vec3(0.50, 0.28, 0.12), vortex2 * 0.5);

    return col;
}

// ─── СПУТНИКИ ─────────────────────────────────────────────

fn moon_color(p: vec3<f32>, center: vec3<f32>, seed: f32) -> vec3<f32> {
    let n      = normalize(p - center);
    let noise  = fbm(n * (5.0 + seed * 2.0) + vec3(seed * 3.7));
    let noise2 = fbm(n * 12.0 + vec3(seed));

    if seed < 0.5 {
        // Ледяной — Европа
        let crack = smoothstep(0.55, 0.45, noise2);
        return mix(vec3(0.88, 0.92, 0.95), vec3(0.5, 0.65, 0.85), crack * 0.6);
    }
    if seed < 1.5 {
        // Каменный — Луна
        let crater = smoothstep(0.6, 0.4, noise);
        return mix(vec3(0.35, 0.33, 0.30), vec3(0.62, 0.60, 0.57), crater);
    }
    if seed < 2.5 {
        // Вулканический — Ио
        let lava = smoothstep(0.5, 0.7, noise2);
        return mix(vec3(0.65, 0.35, 0.15), vec3(0.90, 0.75, 0.20), lava * noise);
    }
    if seed < 3.5 {
        // Тёмный — Умбриэль
        return mix(vec3(0.12, 0.11, 0.10), vec3(0.25, 0.23, 0.20), noise);
    }
    if seed < 4.5 {
        // Двухцветный — Япет
        let side = smoothstep(0.3, 0.7, n.x * 0.5 + 0.5);
        return mix(vec3(0.08, 0.07, 0.06), vec3(0.82, 0.80, 0.75), side);
    }
    // Зеленоватый
    return mix(vec3(0.25, 0.32, 0.18), vec3(0.50, 0.58, 0.35), noise);
}

// ─── FRAGMENT ─────────────────────────────────────────────

@fragment
fn fs_main(in: VertexOut) -> @location(0) vec4<f32> {
    let aspect = u.width / u.height;
    var uv = in.uv;
    uv.x *= aspect;

    let ro = u.cam_pos;
    let rd = normalize(u.cam_forward + uv.x * u.cam_right + uv.y * u.cam_up);

    let planet_center = vec3(0.0);
    let planet_r      = 3.0;
    let light_dir     = normalize(vec3(1.0, 0.3, 0.5));
    let t             = u.time;

    // Орбиты спутников — все за пределами колец (> 7.5)
    // или внутри (< 3.5, но > 3.0 чтобы не в планете)
    // Спутники 0,1 — внешние быстрые
    // Спутники 2,3,4,5 — дальние медленные
    var mc0 = vec3(sin(t*0.50)*8.5,   sin(t*0.15+0.1)*8.5*0.12,  cos(t*0.50)*8.5);
    var mc1 = vec3(sin(t*0.35+1.0)*10.0, sin(t*0.10+0.5)*10.0*0.15, cos(t*0.35+1.0)*10.0);
    var mc2 = vec3(sin(t*0.20+2.5)*13.0, sin(t*0.08+0.3)*13.0*0.20, cos(t*0.20+2.5)*13.0);
    var mc3 = vec3(sin(t*0.28+4.0)*11.5, sin(t*0.12+0.8)*11.5*0.18, cos(t*0.28+4.0)*11.5);
    var mc4 = vec3(sin(t*0.12+0.5)*16.0, sin(t*0.06+0.6)*16.0*0.25, cos(t*0.12+0.5)*16.0);
    var mc5 = vec3(sin(t*0.45+3.0)*9.0,  sin(t*0.20+1.1)*9.0*0.10,  cos(t*0.45+3.0)*9.0);
    let moons_center = array<vec3<f32>, 6>(mc0, mc1, mc2, mc3, mc4, mc5);
    let moons_r      = array<f32, 6>(0.28, 0.18, 0.42, 0.22, 0.50, 0.14);
    let moons_seed   = array<f32, 6>(0.0,  1.0,  2.0,  3.0,  4.0,  5.0);

    var col       = vec3(0.0);
    var closest_t = 1e9;

    // Звёзды
    let star = stars(rd);
    col = vec3(star * 0.9, star * 0.92, star);

    // Планета
    let planet_hit = sphere_intersect(ro, rd, planet_center, planet_r);
    if planet_hit.x > 0.0 {
        closest_t = planet_hit.x;
        let hp   = ro + rd * planet_hit.x;
        let n    = normalize(hp - planet_center);
        let diff = max(dot(n, light_dir), 0.0);
        let surf = giant_color(hp, planet_center);
        var lit  = surf * (diff * 0.92 + 0.06);
        let view = normalize(ro - hp);
        let hv   = normalize(light_dir + view);
        let spec = pow(max(dot(n, hv), 0.0), 60.0) * 0.15;
        lit += vec3(1.0, 0.9, 0.7) * spec;
        col = lit;
    }

    // Ближайший спутник к кольцу для возмущения
    // Берём mc0 как основной возмутитель (ближайший к кольцам)
    let disturb_moon = mc0;

    // Кольцо
    let ring_n = normalize(vec3(0.08, 1.0, 0.04));
    let ring_t = ring_intersect(ro, rd, planet_center, ring_n, 3.6, 7.2);
    if ring_t > 0.0 {
        let rp   = ro + rd * ring_t;
        let rc   = ring_color(rp, planet_center, 3.6, 7.2, disturb_moon);
        let ring_lit = rc.xyz * (max(dot(ring_n, light_dir), 0.2) + 0.3);
        if ring_t < closest_t {
            col = mix(col, ring_lit, rc.w);
        } else {
            col = mix(col, col * 0.85, rc.w * 0.4);
        }
    }

    // Спутник 0
    { let mc = moons_center[0]; let mr = moons_r[0];
      let mh = sphere_intersect(ro, rd, mc, mr);
      if mh.x > 0.0 && mh.x < closest_t { closest_t = mh.x;
        let mp = ro + rd * mh.x; let mn = normalize(mp - mc);
        let diff = max(dot(mn, light_dir), 0.0);
        col = moon_color(mp, mc, moons_seed[0]) * (diff * 0.9 + 0.05); }}

    // Спутник 1
    { let mc = moons_center[1]; let mr = moons_r[1];
      let mh = sphere_intersect(ro, rd, mc, mr);
      if mh.x > 0.0 && mh.x < closest_t { closest_t = mh.x;
        let mp = ro + rd * mh.x; let mn = normalize(mp - mc);
        let diff = max(dot(mn, light_dir), 0.0);
        col = moon_color(mp, mc, moons_seed[1]) * (diff * 0.9 + 0.05); }}

    // Спутник 2
    { let mc = moons_center[2]; let mr = moons_r[2];
      let mh = sphere_intersect(ro, rd, mc, mr);
      if mh.x > 0.0 && mh.x < closest_t { closest_t = mh.x;
        let mp = ro + rd * mh.x; let mn = normalize(mp - mc);
        let diff = max(dot(mn, light_dir), 0.0);
        col = moon_color(mp, mc, moons_seed[2]) * (diff * 0.9 + 0.05); }}

    // Спутник 3
    { let mc = moons_center[3]; let mr = moons_r[3];
      let mh = sphere_intersect(ro, rd, mc, mr);
      if mh.x > 0.0 && mh.x < closest_t { closest_t = mh.x;
        let mp = ro + rd * mh.x; let mn = normalize(mp - mc);
        let diff = max(dot(mn, light_dir), 0.0);
        col = moon_color(mp, mc, moons_seed[3]) * (diff * 0.9 + 0.05); }}

    // Спутник 4
    { let mc = moons_center[4]; let mr = moons_r[4];
      let mh = sphere_intersect(ro, rd, mc, mr);
      if mh.x > 0.0 && mh.x < closest_t { closest_t = mh.x;
        let mp = ro + rd * mh.x; let mn = normalize(mp - mc);
        let diff = max(dot(mn, light_dir), 0.0);
        col = moon_color(mp, mc, moons_seed[4]) * (diff * 0.9 + 0.05); }}

    // Спутник 5
    { let mc = moons_center[5]; let mr = moons_r[5];
      let mh = sphere_intersect(ro, rd, mc, mr);
      if mh.x > 0.0 && mh.x < closest_t { closest_t = mh.x;
        let mp = ro + rd * mh.x; let mn = normalize(mp - mc);
        let diff = max(dot(mn, light_dir), 0.0);
        col = moon_color(mp, mc, moons_seed[5]) * (diff * 0.9 + 0.05); }}

    // Солнечный диск
    let sun_dot = dot(rd, light_dir);
    if sun_dot > 0.9995 {
        col = vec3(1.0, 0.95, 0.8) * 3.0;
    } else if sun_dot > 0.998 {
        col += vec3(1.0, 0.9, 0.6) * smoothstep(0.998, 0.9995, sun_dot) * 1.5;
    }

    col = pow(clamp(col, vec3(0.0), vec3(1.0)), vec3(1.0 / 2.2));
    return vec4(col, 1.0);
}