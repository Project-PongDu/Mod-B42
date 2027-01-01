#version 330

// Knox cultist rat field: one static mesh holding 300 rats, animated entirely here.
// TILE-OBJECT PATH variant of knox_ratfield_static.vert (drawn through IsoObject.render / IsoObjectModelDrawer, which does not look at
// the display option '3D ground items'). GENERATED from that file by build.py (project doc). Edit the other one and regenerate.
// Differences from the item path:
//  * the parameters arrive in AmbientColour (this path fixes TintColour to white)
//  * the camera of this path is turned 180 degrees about Y compared to the item path, so x and z are negated here
//  * 'transform' is not a placement: it carries data (Lua: emitObj in cultist_ratfield.lua). The engine builds it as translate * scale:
//      scale 1 (transform[1][1] == 1): no tile mask. transform[3].xyz = tile light r, g, b
//      otherwise a TILE MASK pass. Rats standing on a tile where a rat cannot be (water, no floor) are not drawn.
//        transform[1][1] = word: part * 262144 + uy * 512 + ux
//            part 1..3  = which tile rows this pass draws: 1 = rows -5..-2 and everything north, 2 = rows -1..2, 3 = rows 3..5 and everything south.
//                         Lua draws the mesh three times, once per part, so every rat is drawn by exactly one pass
//            ux, uy     = where the draw origin is, measured from the west / north edge of the grid's center tile: (tiles + 8) * 32, 0..511
//        transform[3].x = mask of the pass's rows 0 and 1, transform[3].y = rows 2 and 3: row a + row b * 2048, 11 bits per row,
//                         bit (tile x + 5) set = a rat may be on that tile. Tiles are counted from the grid's center tile; outside the 11 x 11 grid nothing is hidden
//        transform[3].z = tile light: r + g * 128 + b * 16384, each 0..127
//    All of these are whole numbers below 2^22, which survive the engine's float math exactly (checked in gltest.py).
// AmbientColour = (-T, -S, facing/pi), or with a moved orbit center: green in (0,1) + blue (plain field), blue < -1.5 (S >= 0). See packing in cultist_ratfield.lua. Meaning of T and S: see lua/client/KnoxVariants/cultist_ratfield.lua
// vertex = rat pose A, normal = pose B - pose A, floor(uv.x) = rat index. 1 unit = 1.5 tiles.
// Clip timings/poses of VanishCollapse and VanishRise are baked into bodyLine/bodySpot/towerCut/armSpot. Keep them in sync.
// Comments are ASCII on purpose (some GL drivers choke on UTF-8). Commented source is kept with the clip viewer.

layout (location = 0) in vec4 vertex;
layout (location = 1) in vec4 normal;
layout (location = 2) in vec2 uv;

out vec3 vertColour;
out vec3 vertNormal;
out vec2 texCoords;

uniform mat4 ModelViewProjection;
uniform mat4 transform;
uniform float targetDepth = 0.5;
uniform float HighResDepthMultiplier = 0.0;
uniform float FinalScale = 1.0;
uniform vec3 AmbientColour;

const float RN = 300.0;
const float TAU = 6.2831853;
const float SPD = 1.95;
const float RUNV = 2.625;
const float FAR = 6.42;
const float FAN = 0.2450;
const float DSH = 1.0;
const float FAR_S = 3.76;   // instant swarm (S 400+): 6 tiles
const float DSH_S = 1.5;    // and 1.5x speed. Lua KnoxCultist.SNAP_TILES / SNAP_SPEED
const vec2 HAND = vec2(0.22, 0.078);

float hsh(float i, float k) { float p = fract((i + 1.0) * 0.1031 + k * 0.7373); p *= p + 33.33; p *= p + p; return fract(p); }

bool riseKey(float i, out float hT, out float ph, out float lv, out float lt, out float Rl, out float J) {
	bool arm = mod(i, 6.0) == 1.0;
	float k = mod((i - floor((i + 4.0) / 6.0)) * 73.0, 250.0);
	float j = (k + 0.5) / 250.0;
	hT = 0.02 + 0.89 * j;
	ph = mod(k * 2.3999632, TAU);
	if (arm) { j = 0.42; hT = 0.47; ph = TAU * hsh(i, 6.0); }
	lv = 1.95 + 0.38 * (1.0 - j) + 0.10 * hsh(i, 26.0);
	lt = 0.24 + 0.20 * hT;
	float rho = sqrt(0.2025 + (9.9225 - 0.2025) * (i + hsh(i, 2.0)) / RN);
	Rl = min(0.42 + 0.35 * hsh(i, 27.0), max(rho * 0.8, 0.36));
	J = lv + lt + clamp((rho - Rl) / 3.3, 0.22, 1.2);
	return arm;
}

const float RMAX = 3.15;
const float GATHER = 1.5;
const float RUSH_IN = 3.0;     // running speed while gathered: next to the spout
const float RUSH_OUT = 1.5;    // and at the edge of the field
const float HOLE = 0.352;      // empty circle left around the spout: 0.8 x the outer rim of the foot of the rat column (geyR(0) + lay)
// Orbit radius of a rat while gathered. rho = its own orbit radius
float pullR(float rho) { float g = pow(min(rho / RMAX, 1.0), 1.0 + GATHER); return HOLE + (RMAX - HOLE) * g; }
float rushK(float rho) { return mix(RUSH_IN, RUSH_OUT, smoothstep(0.45, 1.9, pullR(rho))); }
float gM = 0.0;    // time spent gathered: rats on tightened circles have to go round faster to keep their running speed
const float TURN_P = 64.0;    // gM wraps at this many seconds (Lua TURN_WRAP). Every rate multiplied by gM is rounded to whole cycles per TURN_P, so the wrap moves nothing
float wrapW(float w) { return floor(w * TURN_P / TAU + 0.5) * TAU / TURN_P; }
void fieldPos(float i, float ta, out vec2 pos, out vec2 dir) {
	float s = 0.7 + 0.3 * hsh(i, 1.0);
	float rho = sqrt(0.2025 + (9.9225 - 0.2025) * (i + hsh(i, 2.0)) / RN);
	float v = SPD * s;
	float a0 = TAU * hsh(i, 6.0);
	float r0 = 0.07 + 0.22 * hsh(i, 7.0);
	float da = 0.5 + 0.6 * hsh(i, 8.0) + 0.35 * rho;
	float tq = min(length(vec2(rho - r0, (r0 + rho) * 0.5 * da)) / v, 2.6);
	float turn = gM * wrapW((v / rho) * (rushK(rho) * (rho / pullR(rho)) - 1.0));    // same while spiralling out, so a rat never catches up all at once
	if (ta < tq) {
		float u = ta / tq;
		float rr = r0 + (rho - r0) * u;
		float an = a0 + da * u + turn;
		vec2 e = vec2(cos(an), sin(an));
		pos = rr * e;
		dir = normalize((rho - r0) * e + rr * da * vec2(-e.y, e.x));
	} else {
		float th = a0 + da + (v / rho) * (ta - tq);
		if (ta > 900.0) {
			float hT; float ph; float lv; float lt; float Rl; float J;
			riseKey(i, hT, ph, lv, lt, Rl, J);
			float te = 0.255 + 1.7 * mod(i * 73.0, RN) / (RN - 1.0);
			th = ph + 0.35 + (v / rho) * (ta + te - 1000.0 - J);
		}
		th += turn;
		float amp = (0.02 + 0.05 * hsh(i, 3.0)) * clamp(ta - tq, 0.0, 1.0);
		float rr = rho + amp * sin((2.0 + floor(3.0 * hsh(i, 4.0))) * th + TAU * hsh(i, 5.0));
		vec2 e = vec2(cos(th), sin(th));
		pos = rr * e;
		dir = vec2(-e.y, e.x);
	}
}

// Orbit center moved to c while the outer edge of the field stays put: nested circles, inner rats move the most. cv = velocity of c.
// m (0..1) also pulls every rat to an inner circle, so the field gets dense around c and thin at the edge. md = speed of m.
void recenter(float i, vec2 c, vec2 cv, float m, float md, inout vec2 pos, inout vec2 dir) {
	float r = max(length(pos), 0.0001);
	float u = min(r / RMAX, 1.0);
	float k = pow(u, GATHER * m);
	float w = 1.0 - u * k;
	float h = HOLE * m;
	vec2 e = pos / r;
	pos = e * (r * k + h * w) + c * w;
	dir = normalize(dir * SPD * (0.7 + 0.3 * hsh(i, 1.0)) * mix(1.0, rushK(r), m) + cv * w + e * ((r - h * u) * k * log(u) * GATHER + HOLE * w) * md + vec2(0.00001, 0.0));
}
float backK(float t) { return 1.0 - smoothstep(0.0, 0.6, t); }
float backV(float t) { float x = clamp(t / 0.6, 0.0, 1.0); return -10.0 * x * (1.0 - x); }

vec4 bodyLine(float q, float w) {
	vec4 a = vec4(0.08, 0.02, 0.15, 0.16);
	vec4 b = vec4(0.30, mix(0.04, 0.00, w), 0.12, 0.11);
	vec4 c = vec4(0.48, mix(0.04, 0.01, w), 0.12, 0.10);
	vec4 d = vec4(mix(0.66, 0.64, w), mix(-0.04, 0.10, w), 0.14, 0.11);
	vec4 e = vec4(mix(0.80, 0.74, w), mix(-0.10, 0.20, w), 0.10, 0.12);
	if (q < 0.33) return mix(a, b, q / 0.33);
	if (q < 0.60) return mix(b, c, (q - 0.33) / 0.27);
	if (q < 0.82) return mix(c, d, (q - 0.60) / 0.22);
	return mix(d, e, (q - 0.82) / 0.18);
}

vec3 leanDir(vec3 v, float th) { return vec3(v.x, v.y * cos(th) - v.z * sin(th), v.y * sin(th) + v.z * cos(th)); }

void bodySpot(float i, float t, float move, out vec3 P, out vec3 N, out vec3 T) {
	float x = clamp(t / 2.4, 0.0, 1.0);
	float th = 1.5707963 / 0.94 * (x < 0.06 ? x * x / 0.12 : (x < 0.94 ? x - 0.03 : 0.94 - (1.0 - x) * (1.0 - x) / 0.12));
	float w = smoothstep(0.0, 1.05, t);
	float sk = clamp(t - 2.05, 0.0, 1.0);
	float phi = 1.5707963 + (hsh(i, 21.0) * 2.0 - 1.0) * 2.1 + 0.35 * sin(move * 9.0 + TAU * hsh(i, 22.0));
	float lay = 0.005 + 0.05 * hsh(i, 23.0) * i / RN;
	if (mod(i, 7.0) == 3.0) {
		float sd = hsh(i, 24.0) < 0.5 ? -1.0 : 1.0;
		vec4 c = bodyLine(0.86, w);
		N = vec3(0.0, cos(phi), -sin(phi));
		P = vec3(sd * (0.16 + 0.28 * clamp(hsh(i, 20.0) + move, 0.0, 1.0)), c.x + 0.01, c.y) + N * (0.035 + lay);
		T = vec3(sd, 0.0, 0.0);
	} else {
		float q = clamp(0.04 + 0.94 * hsh(i, 20.0) + move, 0.0, 1.0);
		vec4 c = bodyLine(q, w);
		vec4 c0 = bodyLine(max(q - 0.06, 0.0), w);
		vec4 c1 = bodyLine(min(q + 0.06, 1.0), w);
		vec2 g = normalize(c1.xy - c0.xy);
		T = vec3(0.0, g.x, g.y);
		vec3 fr = vec3(0.0, g.y, -g.x);
		P = vec3(0.0, c.x, c.y) + vec3(1.0, 0.0, 0.0) * cos(phi) * (c.z + lay) + fr * sin(phi) * (c.w + lay);
		N = normalize(vec3(1.0, 0.0, 0.0) * cos(phi) / c.z + fr * sin(phi) / c.w);
	}
	vec3 pv = vec3(0.0, 0.07, 0.03);
	P = leanDir(P - pv, th) + pv;
	P.y -= 0.30 * sk * sk * (1.6 - 0.6 * sk) + 0.18 * sk * sk;
	N = leanDir(N, th);
	T = leanDir(T, th);
}

vec3 towerCut(float h) {
	vec3 a = vec3(0.07, 0.205, 0.195);
	vec3 b = vec3(0.11, 0.150, 0.160);
	vec3 c = vec3(-0.01, 0.225, 0.205);
	vec3 d = vec3(-0.08, 0.215, 0.200);
	vec3 e = vec3(-0.08, 0.170, 0.150);
	if (h < 0.32) return mix(a, b, smoothstep(0.08, 0.32, h));
	if (h < 0.46) return mix(b, c, smoothstep(0.32, 0.46, h));
	if (h < 0.58) return mix(c, d, smoothstep(0.46, 0.58, h));
	return mix(d, e, smoothstep(0.58, 0.74, h));
}
void towerSpot(float i, float t, float h, float phi, vec2 F, out vec2 pos, out float y, out vec3 N) {
	vec3 k = towerCut(min(h + 1.05 * (1.0 - smoothstep(0.95, 1.75, t)), 0.74));
	float tp = 0.93 * clamp((t - 0.45) / 1.20, 0.18, 1.0);
	float cap = clamp((h - tp + mix(0.30, 0.20, tp)) / mix(0.32, 0.22, tp), 0.0, 1.0);
	float m = sqrt(1.0 - 0.94 * cap * cap);
	float lay = 0.045 * hsh(i, 23.0) * (1.0 - 0.6 * cap);
	vec2 e = vec2(cos(phi), sin(phi));
	vec2 R = vec2(F.y, -F.x);
	float ef = dot(e, F); float er = dot(e, R);
	pos = F * (k.x + ef * (k.y * m + lay)) + R * er * (k.z * m + lay);
	y = h;
	vec2 n = normalize(F * ef / k.y + R * er / k.z);
	N = normalize(vec3(n.x, 0.35 * smoothstep(0.35, 0.0, h) + 2.2 * cap * cap, n.y));
}

void armSpot(float i, float t, float q, float psi, vec2 F, out vec2 pos, out float y, out vec3 N, out vec3 T) {
	bool lf = mod(i, 12.0) < 6.0;
	vec3 a = lf ? vec3(0.20, 0.549, 0.148) : vec3(-0.158, 0.545, 0.153);
	vec3 b = lf ? vec3(0.30, 0.466, 0.194) : vec3(-0.245, 0.452, 0.204);
	vec3 c = lf ? vec3(0.41, 0.470, 0.245) : vec3(-0.350, 0.448, 0.265);
	vec3 p = q < 0.5 ? mix(a, b, q * 2.0) : mix(b, c, q * 2.0 - 1.0);
	vec3 d = normalize(c - a);
	vec3 u = normalize(vec3(0.0, 1.0, 0.0) - d * d.y);
	vec3 w = cross(d, u);
	vec3 n = u * cos(psi) + w * sin(psi);
	p += n * (mix(0.060, 0.030, q) + 0.030 * hsh(i, 23.0));
	float s = smoothstep(0.95, 1.75, t);
	y = max(p.y - 1.05 * (1.0 - s), 0.02);
	vec2 R = vec2(F.y, -F.x);
	pos = -R * p.x - F * p.z;
	vec2 n2 = -R * n.x - F * n.z; N = normalize(vec3(n2.x, n.y, n2.y));
	vec2 d2 = -R * d.x - F * d.z; T = vec3(d2.x, d.y, d2.y);
}
void rise(float i, float t, float ta, vec2 F, out vec2 pos, out float y, out vec2 dir, out vec3 up3, out vec3 fw3, out float gait, out float sc, out float wd, out bool hide) {
	sc = 1.0; wd = 1.0; up3 = vec3(0.0, 1.0, 0.0); fw3 = vec3(0.0); y = 0.0; hide = false;
	float hT; float phL; float lv; float lt; float Rl; float J;
	bool arm = riseKey(i, hT, phL, lv, lt, Rl, J);
	float an = floor(i / 12.0);
	float aq = (mod(an * 7.0, 25.0) + 0.5) / 25.0; float aps = TAU * fract(an * 0.618034);
	vec3 aN = vec3(0.0); vec3 aT = vec3(0.0);
	float at = arm ? 1.30 + 0.12 * hsh(i, 29.0) : 0.60 + 1.18 * (hT - 0.02) + 0.06 * (hsh(i, 29.0) - 0.7);
	float cl = arm ? 0.0 : hT / 1.7;
	float tc = at - cl;
	float te = tc - 0.42;
	fieldPos(i, ta, pos, dir);
	gait = t * 3.75 + hsh(i, 10.0);
	if (t >= J) return;
	vec2 A; vec2 tg;
	fieldPos(i, ta + (J - t), A, tg);
	if (t < te) { hide = true; return; }
	if (t < tc) {
		float q = (t - te) / 0.42;
		float p1 = phL + 0.7 * (tc - lv) - 1.3 * cl;
		vec2 b; float by; vec3 bN;
		if (arm) armSpot(i, tc, aq, aps, F, b, by, bN, aT); else towerSpot(i, tc, 0.02, p1, F, b, by, bN);
		float p0 = p1 - 0.7;
		vec2 a = vec2(cos(p0), sin(p0)) * (0.50 + 0.75 * hsh(i, 28.0));
		vec2 m = mix(a, b, 0.55) * 1.05;
		float u = 0.35 * q + 0.65 * q * q;
		pos = (1.0 - u) * (1.0 - u) * a + 2.0 * u * (1.0 - u) * m + u * u * b;
		dir = normalize(2.0 * (1.0 - u) * (m - a) + 2.0 * u * (b - m) + vec2(0.0001, 0.0));
		y = mix(-0.14, 0.0, smoothstep(0.0, 0.35, q)) + 0.02 * smoothstep(0.8, 1.0, q);
		up3 = normalize(vec3(-dir.x, 1.0 / max(0.01, 1.2 * (1.0 - smoothstep(0.0, 0.4, q))), -dir.y));
		fw3 = normalize(vec3(dir.x, 1.2 * (1.0 - smoothstep(0.0, 0.4, q)), dir.y));
		return;
	}
	float tt = min(t, lv);
	float age = max(tt - at, 0.0);
	float phi = phL + 0.7 * (tt - lv) + 1.3 * min(0.0, tt - at);
	float h = tt < at ? 0.02 + (tt - tc) * 1.7 * (hT - 0.02) / hT : hT + 0.018 * sin(age * 5.0 + TAU * hsh(i, 22.0)) * min(1.0, age * 3.0);
	vec3 N;
	phi += 0.05 * sin(age * 3.5 + TAU * hsh(i, 30.0)) * min(1.0, age * 2.0);
	float fat = smoothstep(0.0, 0.25, t - tc) * (1.0 - smoothstep(0.0, lt, t - lv));
	sc = 1.0 + 0.42 * fat; wd = 1.0 + 0.62 * fat;
	towerSpot(i, tt, max(h, 0.02), phi, F, pos, y, N);
	if (arm) armSpot(i, tt, clamp(aq + 0.05 * sin(age * 4.0 + i), 0.0, 1.0), aps + 0.25 * sin(age * 3.0 + i * 2.0), F, pos, y, N, aT);
	vec3 side = vec3(-sin(phi), 0.0, cos(phi));
	vec3 rise3 = normalize(cross(side, N)); if (dot(rise3, vec3(0.0, 1.0, 0.0)) - 0.3 * dot(rise3, vec3(N.x, 0.0, N.z)) < 0.0) rise3 = -rise3;
	float ps = 0.25 + ((hsh(i, 25.0) - 0.5) * 1.3 + 0.22 * sin(age * 8.0 + i)) * min(1.0, age * 3.0);
	vec3 wf = rise3 * cos(ps) + side * sin(ps);
	if (arm) wf = normalize(aT * (hsh(i, 24.0) < 0.5 ? -1.0 : 1.0) + cross(N, aT) * ((hsh(i, 25.0) - 0.5) * 1.4 + 0.3 * sin(age * 8.0 + i)));
	vec2 e = vec2(cos(phi), sin(phi));
	if (t < lv) {
		float m = arm || tt < at ? smoothstep(0.0, 0.10, t - tc) : 1.0;
		up3 = normalize(mix(vec3(0.0, 1.0, 0.0), N, m));
		fw3 = mix(vec3(-e.x, 0.2, -e.y), wf, m);
		gait = t * 4.5 + hsh(i, 10.0);
		return;
	}
	vec2 L = e * Rl;
	if (t < lv + lt) {
		float q = (t - lv) / lt;
		pos = mix(pos, L, q);
		y = y * (1.0 - q * q) + 0.30 * q * (1.0 - q);
		dir = e;
		float m = smoothstep(0.0, 0.55, q);
		up3 = normalize(mix(N, vec3(0.0, 1.0, 0.0), m));
		fw3 = mix(wf, vec3(e.x, -0.4 * (1.0 - q), e.y), m);
		gait = 0.0;
		return;
	}
	float q = (t - lv - lt) / (J - lv - lt);
	vec2 B = A - tg * min(0.45 * distance(L, A), 0.6);
	pos = (1.0 - q) * (1.0 - q) * L + 2.0 * q * (1.0 - q) * B + q * q * A;
	y = 0.0;
	dir = normalize(2.0 * (1.0 - q) * (B - L) + 2.0 * q * (A - B) + vec2(0.0001, 0.0));
	gait = q * distance(L, A) * 1.92 + hsh(i, 10.0);
}

float waveY(float i, float D, float s, float e) {
	float H = 0.13 + 0.30 * exp(-pow((s - 0.30) / 0.24, 2.0));
	H *= smoothstep(0.05, 1.3, D) * (1.0 - 0.75 * e * e);
	float y = H * (0.5 - 0.5 * cos(TAU * (D / 1.7 + hsh(i, 31.0))));
	float c = D / 1.25 + hsh(i, 32.0);
	float n = floor(c);
	if (n >= 1.0 && hsh(i + 17.0 * n, 33.0) < 0.08) {
		float a = 0.35 * hsh(i + 17.0 * n, 34.0);
		float q = clamp((c - n - a) / 0.65, 0.0, 1.0);
		y += (0.12 + 0.16 * hsh(i + 17.0 * n, 35.0)) * 4.0 * q * (1.0 - q);
	}
	return y;
}

float geyR(float h) { return mix(0.285, 0.020, clamp(h / 1.28, 0.0, 1.0)); }
const float GTW = 7.0;
const float GN = 80.0;
const float GHI = 0.95;
const float GSP = 6.5;

float geyC(float g) { float x = clamp((g - 0.48) / 0.80, 0.0, 1.0); return x * x * (3.0 - 2.0 * x); }

vec2 geyAx(vec2 mv, float L, float u, float hp, float up) {
	const float LAND = 0.90;
	float T = up + 0.30 + 0.16 * hp;
	return mv * LAND * u / T;
}
vec3 geyPos(float i, float g, float a, float L, float hp, float up, float dn, float lay, float b0, vec2 mv) {
	float u = g - L;
	float q = clamp(u / up, 0.0, 1.0);
	float y = mix(b0, hp, 1.0 - (1.0 - q) * (1.0 - q));
	float r = geyR(max(y, 0.0) * 1.28 / GHI) + lay * mix(1.0, 0.35, clamp(y / GHI, 0.0, 1.0));
	float th = a + GTW * y + GSP * g;
	vec2 c = geyAx(mv, L, u, hp, up);
	if (u > up) {
		q = (u - up) / dn;
		y = hp - (hp + 0.20) * q * q;
		r = geyR(max(y, 0.0) * 1.28 / GHI) + lay * mix(1.0, 0.35, clamp(y / GHI, 0.0, 1.0));
		th = a + GTW * (2.0 * hp - y) + GSP * g;
	}
	return vec3(cos(th) * r + c.x, y, sin(th) * r + c.y);
}
void geyser(float i, float g, vec2 mv, out vec2 pos, out float y, out vec2 dir, out vec3 up3, out vec3 fw3, out float gait, out float sc, out float wd, out bool hide) {
	float j = (mod(i * 73.0, GN) + 0.5) / GN;
	bool pre = mod(i, 5.0) == 0.0;
	float L = pre ? 0.38 + 0.12 * hsh(i, 40.0) : 0.40 + 0.48 * j;
	float hp = GHI * (0.93 + 0.07 * hsh(i, 41.0));
	float up = 0.26 + 0.16 * hp;
	float dn = 0.30 + 0.16 * hp;
	bool str = mod(i, 10.0) < 7.5;
	float w = hsh(i, 47.0) * 2.0 - 1.0;
	float a = str ? TAU * mod(floor(i / 10.0) + i, 3.0) / 3.0 + 0.42 * w : mod(i * 2.3999632, TAU);
	float lay = str ? 0.030 + 0.105 * (1.0 - w * w) * (0.45 + 0.55 * hsh(i, 42.0)) : -0.015;
	float b0 = pre ? 0.0 : -0.16;
	pos = vec2(0.0); y = 0.0; dir = vec2(1.0, 0.0); up3 = vec3(0.0, 1.0, 0.0); fw3 = vec3(0.0); sc = 1.0; wd = 1.0; hide = false;
	gait = g * 5.0 + hsh(i, 10.0);
	if (i >= GN) { hide = true; return; }
	if (g < L) {
		float t0 = 0.16 * hsh(i, 43.0);
		if (!pre || g < t0) { hide = true; return; }
		float q = (g - t0) / (L - t0);
		float r0 = 0.42 + 0.26 * hsh(i, 44.0);
		float u = 0.35 * q + 0.65 * q * q;
		float r = mix(r0, geyR(0.0) + lay, u);
		float au = mod(i * 2.3999632, TAU);
		float da = mod(a - au + 3.14159265, TAU) - 3.14159265;
		float th = a + GSP * L - (2.4 + da) * (1.0 - u);
		vec2 e = vec2(cos(th), sin(th));
		pos = e * r;
		dir = normalize(-e * (r0 - 0.2) + vec2(-e.y, e.x) * r * 2.4);
		float n = 1.0 - smoothstep(0.0, 0.45, q);
		y = -0.13 * n;
		up3 = normalize(vec3(-dir.x * 1.2 * n, 1.0, -dir.y * 1.2 * n));
		fw3 = normalize(vec3(dir.x, 1.2 * n, dir.y));
		return;
	}
	float u = g - L;
	if (u >= up + dn) { hide = true; return; }
	float fat = smoothstep(0.0, 0.08, u) * (1.0 - smoothstep(up + dn * 0.75, up + dn, u));
	sc = 1.0 + 0.12 * fat; wd = 1.0 + 0.12 * fat;
	vec3 P = geyPos(i, g, a, L, hp, up, dn, lay, b0, mv);
	vec3 Q = geyPos(i, g + 0.012, a, L, hp, up, dn, lay, b0, mv);
	pos = P.xz; y = P.y;
	vec2 c = geyAx(mv, L, u, hp, up);
	vec2 dc = (geyAx(mv, L, u + 0.012, hp, up) - c) * 0.4 * (1.0 - smoothstep(up * 0.6, up, u));
	fw3 = normalize(Q - P - vec3(dc.x, 0.0, dc.y));
	vec3 e = normalize(vec3(P.x - c.x, 0.0, P.z - c.y));
	up3 = normalize(e - fw3 * dot(e, fw3));
}

// Nirvana: when the cultist dies 297 dead rats burst out and drop within 2 units (3 tiles). g = seconds since the burst, 50+ = sinking away,
// 100 + n = the first n rats have been replaced by real corpses. Landing spots must match KnoxPlagueRat.corpseSpot (shared Lua).
// fract(i * c) instead of hsh() where Lua has to get the same number (hsh is not stable between float and double).
// lim0/lim1 = reachable distance for 16 directions, 3 bits each (7 = full), so nothing lands behind walls.
const vec3 NVC = vec3(0.0, 0.045, 0.0);
void nirvana(float i, float g, float lim0, float lim1, out vec2 pos, out float y, out vec3 up3, out vec3 fw3, out float gait, out float sc, out bool hide) {
	float done = g > 99.0 ? g - 100.0 : 0.0;
	float sk = g > 99.0 ? 0.0 : max(g - 50.0, 0.0);
	if (g > 49.0) g = 40.0;
	float L = 0.16 * hsh(i, 50.0);
	float Tf = 0.55 + 0.35 * hsh(i, 51.0);
	float an = mod(i * 2.3999632 + 0.5 * (fract(i * 0.7548777) - 0.5) + TAU, TAU);
	float R = 1.82 * sqrt(clamp(0.02 + 0.98 * (i + 0.5 + 24.0 * (fract(i * 0.5698403) - 0.5)) / RN, 0.02, 1.0));
	float k = min(floor(an / TAU * 16.0), 15.0);
	float q = k < 8.0 ? lim0 : lim1;
	for (int n = int(mod(k, 8.0)); n > 0; n--) q = floor(q * 0.125);
	float lv = q - 8.0 * floor(q * 0.125);
	R *= lv / 7.0;
	float u = clamp((g - L) / Tf, 0.0, 1.0);
	float v = clamp((g - L - Tf) / 0.22, 0.0, 1.0);
	float H = 0.55 + 0.45 * hsh(i, 54.0);
	float r = R * (0.86 * u + 0.14 * v * (2.0 - v));
	pos = vec2(cos(an), sin(an)) * (r + 0.05 * (1.0 - u));
	float kind = hsh(i, 55.0);
	float j = hsh(i, 56.0) * 2.0 - 1.0;
	float ro = kind < 0.90 ? (kind < 0.45 ? 1.0 : -1.0) * (1.5 + 0.20 * j) : 3.14159265 + 0.45 * j;
	float rest = 0.048 * abs(cos(ro)) + 0.029 * abs(sin(ro));
	y = 0.33 * (1.0 - u) + 4.0 * (H - 0.165) * u * (1.0 - u) + 0.05 * 4.0 * v * (1.0 - v) + rest - 0.16 * sk;
	float ps = TAU * floor(fract(i * 0.8191725) * 16.0) / 16.0;
	vec3 f = vec3(cos(ps), 0.0, sin(ps));
	vec3 s = vec3(-f.z, 0.0, f.x);
	vec3 n = vec3(0.0, 1.0, 0.0) * cos(ro) + s * sin(ro);
	float sp = -TAU * (hsh(i, 58.0) < 0.5 ? 1.0 : 2.0) * (1.0 - u);
	fw3 = f * cos(sp) + n * sin(sp);
	up3 = n * cos(sp) - f * sin(sp);
	gait = hsh(i, 10.0);
	sc = 0.90 + 0.16 * hsh(i, 59.0);
	hide = g < L || sk >= 1.0 || mod(i, 100.0) == 7.0 || i - floor((i + 92.0) / 100.0) < done - 0.5;
}

void main()
{
	float T = -AmbientColour.x;
	float S = -AmbientColour.y;
	vec2 cc = vec2(0.0);
	vec2 cv = vec2(0.0);
	float cm = 0.0;
	float cd = 0.0;
	float pa = -100.0;
	if (AmbientColour.y > 0.0 && AmbientColour.y < 0.9999999) {
		float a = -AmbientColour.z;
		float at = floor(a / 262144.0);
		a -= at * 262144.0;
		float ah = floor(a / 512.0);
		cc = vec2(a - ah * 512.0, ah) / 510.0 * 4.4 - 2.2;
		float b = AmbientColour.y * 16777216.0 - 1.0;
		float bh = floor(b / 64.0);
		float bt = floor(bh / 1024.0);
		float sp = (b - bh * 64.0) / 62.0 * 8.0 - 4.0;
		float cl = max(length(cc), 0.02);
		cv = cc / cl * sp;
		gM = at + (bh - bt * 1024.0) / 1024.0;
		cm = bt / 254.0;
		cd = sp / cl * cm;
		pa = 0.0;
	} else if (AmbientColour.z < -1.5 && AmbientColour.y < -999.0) {
		float a = -AmbientColour.z - 2.0;
		float ah = floor(a / 4096.0);
		float b = a - ah * 4096.0;
		float bh = floor(b / 64.0);
		float at = floor(ah / 512.0);
		pa = (ah - at * 512.0) / 512.0 * TAU;
		cc = vec2(b - bh * 64.0, bh) / 62.0 * 4.4 - 2.2;
		float g = -AmbientColour.y - 1000.0;
		float gh = floor(g / 2048.0);
		S = (g - gh * 2048.0) / 512.0;
		float g2 = floor(gh / 2.0);
		S += (gh - g2 * 2.0) * 100.0;
		float g3 = floor(g2 / 512.0);
		gM = (at * 512.0 + g2 - g3 * 512.0) / 32.0;
		cm = g3 / 7.0;
	}
	bool cs = S > 450.0;
	if (cs) S -= 500.0;
	bool few = !cs && S > 350.0;
	if (few) S -= 400.0;
	bool vn = !cs && S > 50.0;
	bool rs = !cs && S > 150.0;
	bool gs = !cs && S > 250.0;
	if (vn) S -= gs ? 300.0 : (rs ? 200.0 : 100.0);
	float fa = AmbientColour.z * 3.14159265;
	if (pa > -50.0) fa = pa;
	vec2 F = vec2(cos(fa), sin(fa));
	vec2 R = vec2(F.y, -F.x);

	float i = floor(uv.x + 0.0001);
	vec3 lp = vertex.xyz;
	vec3 ld = normal.xyz;

	float te = 0.255 + 1.7 * mod(i * 73.0, RN) / (RN - 1.0);
	float ta = T - te;
	vec2 pos = vec2(0.0);
	vec2 dir = vec2(1.0, 0.0);
	float y = 0.0;
	float sc = 1.0;
	float wd = 1.0;
	float gait = T * 3.75 + hsh(i, 10.0);
	gait += gM * floor(3.75 * (rushK(sqrt(0.2025 + (9.9225 - 0.2025) * (i + hsh(i, 2.0)) / RN)) - 1.0) * TURN_P + 0.5) / TURN_P;
	bool hide = ta < 0.0;
	vec3 up3 = vec3(0.0, 1.0, 0.0);
	vec3 fw3 = vec3(0.0);

	if (cs) {
		nirvana(i, S, T, -AmbientColour.z, pos, y, up3, fw3, gait, sc, hide);
	} else if (gs) {
		geyser(i, S, F * T, pos, y, dir, up3, fw3, gait, sc, wd, hide);
	} else if (!hide || (vn && !rs)) {    // rats not poured out yet (still in the coat) come out onto the body during the collapse
		fieldPos(i, ta, pos, dir);
		if (rs) {
			rise(i, S, ta, F, pos, y, dir, up3, fw3, gait, sc, wd, hide);
		} else if (S < 0.0) {
			recenter(i, cc, cv, cm, cd, pos, dir);
		} else if (S >= 0.0) {
			float rho = length(pos);
			recenter(i, cc * backK(S), cc * backV(S), cm * backK(S), cm * backV(S), pos, dir);
			float hit = 0.5 + (vn ? 2.45 * sqrt(i / (RN - 1.0)) : 0.97 * i / (RN - 1.0));
			float off = hit - 0.30;
			float lr = 0.40 + 0.13 * mod(i * 7.0, 5.0) / 4.0;
			float st = off - clamp((rho - lr) / RUNV, 0.18, off);
			if (dot(cc, cc) > 0.0) {
				vec2 A0; vec2 t0;
				fieldPos(i, ta - (S - st), A0, t0);
				recenter(i, cc * backK(st), vec2(0.0), cm * backK(st), 0.0, A0, t0);
				rho = length(A0);
				hit = max(hit, 0.30 + max(rho - lr, 0.0) / (RUNV * 1.5));
				off = hit - 0.30;
				st = off - clamp((rho - lr) / RUNV, 0.18, off);
			}
			if (ta < 0.0) hide = S < hit;
			float dsh = few ? DSH_S : DSH;
			float outT = 2.03 + 0.67 / dsh * mod(i * 29.0, RN) / (RN - 1.0);
			if (S >= st) {
				vec2 A; vec2 tg;
				fieldPos(i, ta - (S - st), A, tg);
				recenter(i, cc * backK(st), cc * backV(st), cm * backK(st), cm * backV(st), A, tg);
				float r = max(length(A), 0.001);
				vec2 ux = A / r;
				vec2 C = ux * min(lr, max(r * 0.85, 0.25));
				float top = 0.36 + 0.33 * fract(i * 0.618);
				vec2 land = ux * 0.035;
				vec3 bN = vec3(0.0); vec3 bF = vec3(0.0); float sg = 1.0;
				if (vn) {
					vec3 bP; vec3 bT;
					bodySpot(i, hit, 0.0, bP, bN, bT);
					land = R * bP.x - F * bP.z;
					top = bP.y;
					C += land * 0.8;
					vec2 t2 = R * bT.x - F * bT.z;
					sg = dot(t2, land - C) + bT.y * 0.3 < 0.0 ? -1.0 : 1.0;
					bF = bT * sg;
				}
				if (S < off) {
					float q = (S - st) / (off - st);
					float u = 0.45 * q + 0.55 * q * q;
					vec2 B = A + tg * min(r * 0.25, 0.22);
					pos = (1.0 - u) * (1.0 - u) * A + 2.0 * u * (1.0 - u) * B + u * u * C;
					dir = normalize(2.0 * (1.0 - u) * (B - A) + 2.0 * u * (C - B) + vec2(0.0001, 0.0));
					gait = u * distance(A, C) * 1.92 + hsh(i, 10.0);
				} else if (S < hit) {
					float q = (S - off) / 0.30;
					float arc = 0.10 + 0.05 * mod(i * 3.0, 4.0) / 3.0;
					pos = mix(C, land, q);
					y = top * q + 4.0 * arc * q * (1.0 - q);
					dir = vn ? normalize(land - C) : -ux;
					gait = 0.0;
					if (vn) {
						float m = smoothstep(0.35, 1.0, q);
						vec2 f2 = R * bF.x - F * bF.z;
						vec2 n2 = R * bN.x - F * bN.z;
						up3 = normalize(mix(vec3(0.0, 1.0, 0.0), vec3(n2.x, bN.y, n2.y), m));
						fw3 = mix(vec3(dir.x, 0.0, dir.y), vec3(f2.x, bF.y, f2.y), m);
					} else {
						sc = 1.0 - 0.75 * max(0.0, (q - 0.86) / 0.14);
					}
				} else if (vn) {
					float age = S - hit;
					vec3 bP; vec3 bT;
					bodySpot(i, S, sg * 0.16 * (1.0 - exp(-1.5 * age)), bP, bN, bT);
					float tw = (hsh(i, 25.0) - 0.5) * 1.3 + 0.25 * sin(age * 7.0 + i);
					tw *= min(1.0, age * 4.0);
					bF = normalize(bT * sg + cross(bN, bT) * tw);
					pos = R * bP.x - F * bP.z;
					y = bP.y;
					vec2 f2 = R * bF.x - F * bF.z;
					vec2 n2 = R * bN.x - F * bN.z;
					up3 = vec3(n2.x, bN.y, n2.y);
					fw3 = vec3(f2.x, bF.y, f2.y);
					gait = age * 3.2 + hsh(i, 10.0);
					hide = S > 3.05;
				} else if (S < outT) {
					hide = true;
				} else {
					float x = (S - outT) * dsh;
					float D0 = (few ? FAR_S : FAR) - 1.35 - 0.45 * hsh(i, 36.0);
					float x0 = 0.35 + (D0 - 1.23375) / 4.8;
					float q = clamp((x - x0) / 0.52, 0.0, 1.0);
					float D = x < 0.35 ? 2.25 * x + 2.55 * x * x / 0.7 : 1.23375 + 4.8 * (min(x, x0) - 0.35);
					float s = (outT - 2.03) / 0.67 * dsh;
					float e = fract(i * 0.754877) * 2.0 - 1.0;
					float th = e * FAN;
					float side = fract(i * 0.569840) * 2.0 - 1.0;
					float y0 = waveY(i, D, s, e);
					float sl = (waveY(i, D + 0.04, s, e) - y0) / 0.04;
					if (q > 0.0) {
						float up = 0.34 + 0.34 * hsh(i, 37.0);
						y = y0 * (1.0 - q) + up * 4.0 * q * (1.0 - q) - 0.46 * q * q * q;
						sl = (-y0 + up * 4.0 * (1.0 - 2.0 * q) - 1.38 * q * q) / 1.30;
						D += 1.30 * q;
					} else {
						y = y0;
					}
					hide = q >= 1.0;
					float lat = side * 0.05 * min(1.0, D * 4.0) + sin(th) * D + 0.03 * (sin(D * 5.0 + i) - sin(i));
					pos = F * (HAND.x + 0.02 + cos(th) * D) + R * (HAND.y + lat);
					dir = normalize(F * cos(th) + R * (sin(th) + 0.15 * cos(D * 5.0 + i)));
					y += max(0.0, 0.012 * (1.0 - D * 8.0));
					float cp = 1.0 / sqrt(1.0 + sl * sl);
					fw3 = vec3(dir.x * cp, sl * cp, dir.y * cp);
					up3 = vec3(-dir.x * sl * cp, cp, -dir.y * sl * cp);
					gait = D * 1.01 + hsh(i, 10.0);
				}
			}
		}
	}

	if (few && mod(i, 10.0) > 0.5) hide = true;

	float k = 0.5 - 0.5 * cos(TAU * gait);
	vec3 p = (lp + ld * k) * sc;
	p.x *= wd;
	if (cs) p -= NVC * sc;
	if (dot(fw3, fw3) < 0.0001) fw3 = vec3(dir.x, 0.0, dir.y);
	vec3 rt3 = normalize(cross(fw3, up3) + vec3(0.00001, 0.0, 0.0));
	fw3 = cross(up3, rt3);
	vec3 P = vec3(pos.x, y, pos.y) + rt3 * p.x + up3 * p.y - fw3 * p.z;

	texCoords = vec2(uv.x - i, uv.y);
	vertNormal = vec3(0.0, 1.0, 0.0);
	float word = floor(transform[1][1] + 0.5);
	float part = floor(word / 262144.0);
	if (part < 0.5) {
		vertColour = transform[3].xyz;
	} else {
		float lw = floor(transform[3].z + 0.5);
		vertColour = vec3(mod(lw, 128.0), mod(floor(lw / 128.0), 128.0), floor(lw / 16384.0)) / 127.0;
		if (!hide) {
			float ux = (mod(word, 512.0) + 0.5) / 32.0 - 8.0;
			float uy = (mod(floor(word / 512.0), 512.0) + 0.5) / 32.0 - 8.0;
			float cx = floor(ux + pos.x * 1.5);    // tile = model (x, -z) * 1.5
			float cy = floor(uy - pos.y * 1.5);
			float row = cy + 9.0 - 4.0 * part;      // row inside this pass
			bool mine = part < 1.5 ? row < 3.5 : (part < 2.5 ? (row > -0.5 && row < 3.5) : row > -0.5);
			if (!mine) {
				hide = true;
			} else if (abs(cx) < 5.5 && abs(cy) < 5.5) {
				float q = floor((row < 1.5 ? transform[3].x : transform[3].y) + 0.5);
				if (mod(row, 2.0) > 0.5) q = floor(q / 2048.0);
				for (int n = int(cx + 5.0); n > 0; n--) q = floor(q * 0.5);
				if (mod(q, 2.0) < 0.5) hide = true;
			}
		}
	}

	vec4 positionScaled = vec4(-P.x, P.y, -P.z, 1.0);
	positionScaled.xyz *= FinalScale;
	vec4 o = ModelViewProjection * positionScaled;
	vec4 origin = ModelViewProjection * vec4(0.0, 0.0, 0.0, 1.0);
	o.z += (origin.z - o.z) * HighResDepthMultiplier;
	float clip = ((o.z + 1.0) / 2.0);
	clip += targetDepth - 0.5;
	o.z = (clip * 2.0) - 1.0;
	if (hide) { o = vec4(2.0, 2.0, 2.0, 1.0); }
	gl_Position = o;
}
