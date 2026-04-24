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

// ─── SDF ПРИМИТИВЫ ────────────────────────────────────────

fn sdf_sphere(p: vec3<f32>, center: vec3<f32>, r: f32) -> f32 {
    return length(p - center) - r;
}

fn sdf_box(p: vec3<f32>, center: vec3<f32>, half: vec3<f32>) -> f32 {
    let q = abs(p - center) - half;
    return length(max(q, vec3(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0);
}

fn sdf_torus(p: vec3<f32>, center: vec3<f32>, R: f32, r: f32) -> f32 {
    let q  = p - center;
    let xz = vec2(length(q.xz) - R, q.y);
    return length(xz) - r;
}

fn sdf_capsule(p: vec3<f32>, a: vec3<f32>, b: vec3<f32>, r: f32) -> f32 {
    let ab = b - a;
    let ap = p - a;
    let t  = clamp(dot(ap, ab) / dot(ab, ab), 0.0, 1.0);
    return length(ap - ab * t) - r;
}

fn smooth_union(a: f32, b: f32, k: f32) -> f32 {
    let h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}

fn sdf_torus_field(p: vec3<f32>) -> f32 {
    let cell = 3.5;
    var rp   = p;
    rp.x = (p.x % cell) - cell * 0.5;
    rp.z = (p.z % cell) - cell * 0.5;
    return sdf_torus(rp, vec3(0.0, -0.9, 0.0), 0.7, 0.18);
}

// ─── СЦЕНА ────────────────────────────────────────────────

fn scene_mat(p: vec3<f32>) -> vec2<f32> {
    let t = u.time;

    let d_floor = p.y + 1.2;

    let sphere_pos = vec3(sin(t) * 1.2, 0.3, 0.0);
    let d_sphere   = sdf_sphere(p, sphere_pos, 0.7);

    let angle = t * 0.6;
    let cosA  = cos(angle);
    let sinA  = sin(angle);
    let p_rot = vec3(cosA * p.x - sinA * p.z, p.y, sinA * p.x + cosA * p.z);
    let d_box = sdf_box(p_rot, vec3(0.0, -0.2, 0.0), vec3(0.45, 0.45, 0.45));

    let ty      = sin(t * 1.1) * 0.3;
    let d_torus = sdf_torus(p, vec3(2.5, ty, -0.5), 0.6, 0.22);

    let cx     = -2.5 + sin(t * 0.8) * 0.3;
    let d_caps = sdf_capsule(
        p,
        vec3(cx, -1.2, -0.5),
        vec3(cx + 0.3, 0.5, -0.5),
        0.22
    );

    let d_field  = sdf_torus_field(p);
    let d_merged = smooth_union(d_sphere, d_box, 0.5);

    var d   = d_floor;
    var mid = 1.0;

    if d_merged < d { d = d_merged; mid = select(3.0, 2.0, d_sphere < d_box); }
    if d_torus  < d { d = d_torus;  mid = 4.0; }
    if d_caps   < d { d = d_caps;   mid = 5.0; }
    if d_field  < d { d = d_field;  mid = 6.0; }

    return vec2(d, mid);
}

fn scene(p: vec3<f32>) -> f32 { return scene_mat(p).x; }

// ─── НОРМАЛЬ ──────────────────────────────────────────────

fn normal(p: vec3<f32>) -> vec3<f32> {
    let e = 0.001;
    return normalize(vec3(
        scene(p + vec3( e, 0.0, 0.0)) - scene(p - vec3( e, 0.0, 0.0)),
        scene(p + vec3(0.0,  e, 0.0)) - scene(p - vec3(0.0,  e, 0.0)),
        scene(p + vec3(0.0, 0.0,  e)) - scene(p - vec3(0.0, 0.0,  e)),
    ));
}

// ─── RAY MARCHING ─────────────────────────────────────────

struct MarchResult {
    hit:  bool,
    dist: f32,
    pos:  vec3<f32>,
    mid:  f32,
};

fn march(ro: vec3<f32>, rd: vec3<f32>) -> MarchResult {
    var t = 0.0;
    for (var i = 0; i < 120; i++) {
        let p  = ro + rd * t;
        let rm = scene_mat(p);
        if rm.x < 0.001 { return MarchResult(true, t, p, rm.y); }
        if t > 40.0 { break; }
        t += rm.x;
    }
    return MarchResult(false, t, ro + rd * t, 0.0);
}

// ─── ТЕНИ И AO ────────────────────────────────────────────

fn soft_shadow(ro: vec3<f32>, rd: vec3<f32>, k: f32) -> f32 {
    var res = 1.0;
    var t   = 0.02;
    for (var i = 0; i < 48; i++) {
        let d = scene(ro + rd * t);
        if d < 0.001 { return 0.0; }
        res = min(res, k * d / t);
        t  += d;
        if t > 15.0 { break; }
    }
    return clamp(res, 0.0, 1.0);
}

fn ao(p: vec3<f32>, n: vec3<f32>) -> f32 {
    var occ = 0.0;
    var w   = 1.0;
    for (var i = 1; i <= 5; i++) {
        let d    = 0.15 * f32(i);
        let dist = scene(p + n * d);
        occ += w * (d - dist);
        w   *= 0.5;
    }
    return clamp(1.0 - 2.0 * occ, 0.0, 1.0);
}

// ─── МАТЕРИАЛЫ ────────────────────────────────────────────

fn material_color(mid: f32, p: vec3<f32>) -> vec3<f32> {
    if mid < 1.5 {
        let checker = (floor(p.x) + floor(p.z)) % 2.0;
        return mix(vec3(0.9, 0.9, 0.9), vec3(0.5, 0.5, 0.55), abs(checker));
    }
    if mid < 2.5 { return vec3(0.4, 0.6, 1.0);  }
    if mid < 3.5 { return vec3(1.0, 0.55, 0.3); }
    if mid < 4.5 { return vec3(0.3, 0.9, 0.6);  }
    if mid < 5.5 { return vec3(0.9, 0.4, 0.7);  }
    return             vec3(0.9, 0.75, 0.3);
}

fn material_reflectivity(mid: f32) -> f32 {
    if mid < 1.5 { return 0.55; }
    if mid < 2.5 { return 0.2;  }
    if mid < 3.5 { return 0.15; }
    return 0.0;
}

// ─── ОСВЕЩЕНИЕ ────────────────────────────────────────────

fn sky_color(rd: vec3<f32>) -> vec3<f32> {
    let sky_t = clamp(rd.y * 0.5 + 0.5, 0.0, 1.0);
    return mix(vec3(0.1, 0.1, 0.18), vec3(0.25, 0.3, 0.5), sky_t);
}

fn shade(p: vec3<f32>, n: vec3<f32>, rd: vec3<f32>, mid: f32,
         light_pos: vec3<f32>, ro: vec3<f32>) -> vec3<f32> {
    let ld     = normalize(light_pos - p);
    let diff   = max(dot(n, ld), 0.0);
    let shadow = soft_shadow(p + n * 0.01, ld, 16.0);
    let occ    = ao(p, n);
    let view   = normalize(ro - p);
    let h      = normalize(ld + view);
    let spec   = pow(max(dot(n, h), 0.0), 48.0);
    let base   = material_color(mid, p);
    return base * (diff * shadow + 0.08) * occ
         + vec3(1.0) * spec * shadow * 0.4;
}

// ─── FRAGMENT ─────────────────────────────────────────────

@fragment
fn fs_main(in: VertexOut) -> @location(0) vec4<f32> {
    let aspect = u.width / u.height;
    var uv = in.uv;
    uv.x *= aspect;

    let ro  = u.cam_pos;
    let rd  = normalize(u.cam_forward + uv.x * u.cam_right + uv.y * u.cam_up);

    let light_pos = vec3(4.0, 8.0, 5.0);
    let res = march(ro, rd);

    var col: vec3<f32>;

    if res.hit {
        let p   = res.pos;
        let n   = normal(p);
        let mid = res.mid;

        var base_col = shade(p, n, rd, mid, light_pos, ro);
        let fog = exp(-res.dist * 0.05);
        base_col = mix(sky_color(rd), base_col, fog);

        let refl = material_reflectivity(mid);
        if refl > 0.01 {
            let refl_dir = reflect(rd, n);
            let refl_res = march(p + n * 0.005, refl_dir);

            var refl_col: vec3<f32>;
            if refl_res.hit {
                let rp = refl_res.pos;
                let rn = normal(rp);
                refl_col = shade(rp, rn, refl_dir, refl_res.mid, light_pos, p);
                let refl_fog = exp(-refl_res.dist * 0.05);
                refl_col = mix(sky_color(refl_dir), refl_col, refl_fog);
            } else {
                refl_col = sky_color(refl_dir);
            }

            let fresnel = pow(1.0 - max(dot(-rd, n), 0.0), 2.0);
            col = mix(base_col, refl_col, mix(refl * 0.5, refl, fresnel));
        } else {
            col = base_col;
        }
    } else {
        col = sky_color(rd);
    }

    col = pow(clamp(col, vec3(0.0), vec3(1.0)), vec3(1.0 / 2.2));
    return vec4(col, 1.0);
}