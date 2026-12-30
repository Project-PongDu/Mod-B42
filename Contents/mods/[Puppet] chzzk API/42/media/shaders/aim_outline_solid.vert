#version 330

// PongDu override of the vanilla aim outline shader (skinned variant). Vanilla 42.23 copy + two blocks.
// The outline pass swaps every character model's shader for this one, so the slammer's upper-body
// scale (pongdu_slammerscale.vert) was missing from the outline. Slammer meshes mark themselves with
// vertex normals of length 2 (every other mesh: 1); marked vertices get the same scale here.
// Keep the PONGDU_ constants and the formula identical to pongdu_slammerscale.vert.
// The rumbler mesh uses normals of length 3 and is scaled as a whole; keep PONGDU_RUMBLER_SCALE identical to pongdu_rumblerscale.vert.
// The scorpia spike uses normals of length 4 (tube) and 5 (thorns, blade) and is bent by the shared block below (same as knox_scorpiaspike.vert).
// This same file ships in both PongDu and Knox Variants: only one copy of a vanilla shader path is loaded.
const float PONGDU_SCALE = 1.2;
const vec4 PONGDU_SPINE1_BIND = vec4(0.0, 0.663, 0.0174, 1.0);
const float PONGDU_Y_LO = 0.62;
const float PONGDU_Y_HI = 0.70;
const float PONGDU_ARM_LO = 0.20;
const float PONGDU_ARM_HI = 0.25;
const float PONGDU_RUMBLER_SCALE = 1.2;

float pongduUpperWeight(vec3 bindPos)
{
	return max(smoothstep(PONGDU_Y_LO, PONGDU_Y_HI, bindPos.y), smoothstep(PONGDU_ARM_LO, PONGDU_ARM_HI, abs(bindPos.x)));
}

varying vec2 texCoords;


layout (location = 0) in vec4 vertex;
layout (location = 1) in vec4 normal;
layout (location = 2) in vec4 boneWeights;
layout (location = 3) in vec4 boneIndices;
layout (location = 4) in vec2 uv;

uniform mat4 ModelViewProjection;
//uniform float DepthBias;
uniform mat4 MatrixPalette[60];
uniform float FinalScale;

// ---- Scorpia spike: shared by knox_scorpiaspike.vert and aim_outline_solid.vert, keep both copies identical ----
// The spike is one long tube of vertebrae plus a twin blade. No bone chain exists for it, so the curve is rebuilt here from two bones:
//   Bip01_BackPack = where the blade root goes, Bip01_Prop1 height = how strongly the clip steers it (y <= 2: idle sway, y >= 9.8: full control),
//   Bip01_Prop1 sideways = how taut the line is while steered (|x| <= 1: hanging curve, |x| >= 8: straight from a hook above the back to the blade),
//   Bip01_Prop1 height above 10 = how far that hook is yanked backwards (18: all the way, then the line folds over the head to the blade),
//   Bip01_Prop1 depth = how far the steered line is wound around the body (|z| <= 1: not at all, |z| >= 8: one full turn from the back down to the right ankle).
// Mesh rules (exporter must follow): SkinWeights block order Spine1, BackPack, Pelvis, Prop1 and every spike vertex uses all four, so
// boneIndices.xyzw are always those bones no matter how a body mod orders the skeleton. BackPack share = 1 - distance from blade / bind length.
// Spare vertebrae sit at the root in the bind pose and only come out when the line is long: their distance goes past the bind length by
// (Pelvis share / Prop1 share - 1) / 100. Every other vertex has Pelvis share == Prop1 share.
// Vertex normal length marks the part: 4 = tube, 5 = thorns and blade, 1 = plain skinning (flesh at the root).
// Everything is computed with z pointing forward (KS_FLIP), in Spine1 bind space.
const float KS_BIND_LEN = 1.12811;
const float KS_REST_LEN = 1.0657;
const float KS_BIND_THIN = 0.98792;
const float KS_BLADE_LEN = 0.2400;
const vec3 KS_IN = vec3(-0.04600, 0.72200, -0.04500);
const vec3 KS_ROOT = vec3(-0.05200, 0.74500, -0.10400);
const vec3 KS_ROOT_DIR = vec3(-0.45846, 0.58680, -0.66744);
const vec3 KS_TIP = vec3(-0.28903, 1.04838, 0.26200);
const vec3 KS_TIP_DIR = vec3(0.17022, -0.42055, 0.89116);
const vec3 KS_TIP_UP = vec3(0.00000, 0.90436, 0.42678);
const vec3 KS_BLADE_DIR = vec3(0.17430, -0.37008, 0.91250);
const vec3 KS_CP[6] = vec3[6](
	vec3(-0.13511, 0.85138, -0.22500),
	vec3(-0.24805, 0.99852, -0.26696),
	vec3(-0.34292, 1.12614, -0.16624),
	vec3(-0.37355, 1.17123, 0.00703),
	vec3(-0.33901, 1.12815, 0.15935),
	vec3(-0.28304, 1.05008, 0.27134));
const vec3 KS_FOLD_P[6] = vec3[6](
	vec3(-0.07800, 0.78500, -0.16800),
	vec3(-0.09400, 0.73500, -0.18400),
	vec3(-0.09000, 0.66500, -0.15200),
	vec3(-0.06600, 0.59200, -0.13800),
	vec3(-0.03600, 0.52500, -0.15000),
	vec3(-0.00600, 0.46200, -0.15000));
const vec3 KS_FOLD_S[6] = vec3[6](
	vec3(-0.08200, 0.78500, -0.10000),
	vec3(-0.12200, 0.84500, -0.09200),
	vec3(-0.15800, 0.92000, -0.09000),
	vec3(-0.15800, 1.00000, -0.09000),
	vec3(-0.11800, 1.06500, -0.09000),
	vec3(-0.05000, 1.09500, -0.09000));
const float KS_FOLD_PELVIS[6] = float[6](0.0, 0.0, 0.12, 0.4, 0.75, 1.0);
// winding path around the body, top to bottom. KS_COIL_FOLLOW: 0 = moves with Spine1, 1 = with Pelvis, 2 = stays with the ground
const vec3 KS_COIL[9] = vec3[9](
	vec3(-0.16400, 0.83800, -0.24400),
	vec3(-0.19800, 0.94700, -0.11600),
	vec3(-0.15900, 0.88200, 0.10700),
	vec3(0.07200, 0.76700, 0.19500),
	vec3(0.17600, 0.55100, -0.00900),
	vec3(0.07000, 0.44400, -0.17000),
	vec3(-0.11100, 0.35900, -0.16500),
	vec3(-0.20800, 0.26200, -0.03500),
	vec3(-0.19800, 0.08200, 0.11200));
const float KS_COIL_FOLLOW[9] = float[9](0.0, 0.0, 0.0, 0.4, 1.0, 1.0, 1.5, 2.0, 2.0);
const float KS_COIL_LEN = 1.7;
const vec3 KS_BIND_C[33] = vec3[33](
	vec3(-0.28304, 1.05008, 0.27134),
	vec3(-0.29504, 1.06817, 0.24362),
	vec3(-0.30933, 1.08818, 0.21836),
	vec3(-0.32387, 1.10789, 0.19301),
	vec3(-0.33682, 1.12522, 0.16523),
	vec3(-0.34740, 1.13923, 0.13467),
	vec3(-0.35710, 1.15165, 0.10314),
	vec3(-0.36536, 1.16190, 0.07045),
	vec3(-0.37127, 1.16891, 0.03644),
	vec3(-0.37364, 1.17122, 0.00140),
	vec3(-0.37245, 1.16880, -0.03372),
	vec3(-0.36878, 1.16302, -0.06828),
	vec3(-0.36289, 1.15429, -0.10191),
	vec3(-0.35471, 1.14258, -0.13411),
	vec3(-0.34388, 1.12746, -0.16402),
	vec3(-0.33018, 1.10871, -0.19049),
	vec3(-0.31446, 1.08736, -0.21369),
	vec3(-0.29722, 1.06412, -0.23380),
	vec3(-0.27866, 1.03923, -0.25045),
	vec3(-0.25887, 1.01285, -0.26280),
	vec3(-0.23797, 0.98521, -0.26886),
	vec3(-0.21662, 0.95722, -0.26789),
	vec3(-0.19550, 0.92966, -0.26195),
	vec3(-0.17481, 0.90279, -0.25236),
	vec3(-0.15467, 0.87668, -0.23994),
	vec3(-0.13514, 0.85142, -0.22501),
	vec3(-0.11646, 0.82782, -0.20669),
	vec3(-0.09879, 0.80609, -0.18532),
	vec3(-0.08220, 0.78571, -0.16183),
	vec3(-0.06700, 0.76644, -0.13654),
	vec3(-0.05402, 0.74826, -0.10929),
	vec3(-0.04653, 0.73265, -0.07874),
	vec3(-0.04618, 0.72215, -0.04493));
const vec3 KS_BIND_T[33] = vec3[33](
	vec3(0.33400, -0.50777, 0.79411),
	vec3(0.38200, -0.55116, 0.74182),
	vec3(0.41653, -0.57202, 0.70661),
	vec3(0.40146, -0.53970, 0.73996),
	vec3(0.32344, -0.43260, 0.84157),
	vec3(0.29111, -0.37995, 0.87801),
	vec3(0.25720, -0.32407, 0.91040),
	vec3(0.21015, -0.25650, 0.94342),
	vec3(0.12940, -0.14742, 0.98057),
	vec3(0.01515, 0.00263, 0.99988),
	vec3(-0.07324, 0.12251, 0.98976),
	vec3(-0.13519, 0.20543, 0.96929),
	vec3(-0.19837, 0.28861, 0.93667),
	vec3(-0.26590, 0.37600, 0.88765),
	vec3(-0.35295, 0.48681, 0.79902),
	vec3(-0.42155, 0.57437, 0.70171),
	vec3(-0.46799, 0.63316, 0.61652),
	vec3(-0.50699, 0.68193, 0.52719),
	vec3(-0.54413, 0.72752, 0.41790),
	vec3(-0.57997, 0.76999, 0.26599),
	vec3(-0.60397, 0.79488, 0.05814),
	vec3(-0.60371, 0.78914, -0.11310),
	vec3(-0.59305, 0.77181, -0.22935),
	vec3(-0.58016, 0.75290, -0.31074),
	vec3(-0.56288, 0.72883, -0.38984),
	vec3(-0.54283, 0.69807, -0.46693),
	vec3(-0.51573, 0.63975, -0.56987),
	vec3(-0.48571, 0.59490, -0.64045),
	vec3(-0.45125, 0.56038, -0.69451),
	vec3(-0.40690, 0.53142, -0.74298),
	vec3(-0.30834, 0.49340, -0.81332),
	vec3(-0.05499, 0.33614, -0.94020),
	vec3(-0.07602, 0.34833, -0.93428));

vec3 ksSeg0[7]; vec3 ksSeg1[7]; vec3 ksSeg2[7]; vec3 ksSeg3[7];
vec3 ksEval(int s, float u) { return ksSeg0[s] + u * (ksSeg1[s] + u * (ksSeg2[s] + u * ksSeg3[s])); }
vec3 ksEvalD(int s, float u) { return ksSeg1[s] + u * (2.0 * ksSeg2[s] + u * 3.0 * ksSeg3[s]); }
vec3 ksCoilPt[9];
vec3 ksCoil(float x)
{
	x = clamp(x * 8.0, 0.0, 7.9999);
	int i = int(x);
	float f = x - float(i);
	vec3 a = ksCoilPt[max(i - 1, 0)], b = ksCoilPt[i], c = ksCoilPt[i + 1], d = ksCoilPt[min(i + 2, 8)];
	return b + 0.5 * f * (c - a + f * (2.0 * a - 5.0 * b + 4.0 * c - d + f * (3.0 * (b - c) + d - a)));
}
float ksAngle(vec3 axis, vec3 a, vec3 b) { return atan(dot(cross(a, b), axis), dot(a, b)); }
vec3 ksFloor(vec3 p, float r, mat4 m, mat4 inv) { vec4 q = m * vec4(p, 1.0); if (q.y >= r) return p; q.y = r; return (inv * q).xyz; }
vec3 ksUp(vec3 y) { return normalize(cross(y, vec3(1.0, 0.0, 0.0))); }
float ksSize(float d) { return (0.56 + 0.18 * min(1.0, d / KS_REST_LEN)) * (1.0 - 0.33 * exp(-d / 0.10)); }
float ksRoot(float d, float len, float thin) { return 1.0 - 0.72 * (1.0 - thin) * smoothstep(0.0, 1.0, (len - d - 0.13) / 0.26); }

// returns the position in model space (same space as boneEffect * position), outN = matching normal
vec3 ksSpike(vec3 vtx, vec3 nrm, vec4 bw, vec4 bi, out vec3 outN)
{
	mat4 flip = mat4(1.0); flip[2][2] = -1.0;
	mat4 body = flip * MatrixPalette[int(bi.x)] * flip;
	mat4 inv = inverse(body);
	mat4 sway = inv * flip * MatrixPalette[int(bi.y)] * flip;
	mat4 pelv = inv * flip * MatrixPalette[int(bi.z)] * flip;
	float steer = clamp((MatrixPalette[int(bi.w)][3].y - 2.0) / 7.8, 0.0, 1.0);
	float taut = clamp((abs(MatrixPalette[int(bi.w)][3].x) - 1.0) / 7.0, 0.0, 1.0);
	float yank = clamp((MatrixPalette[int(bi.w)][3].y - 10.0) / 8.0, 0.0, 1.0);
	float coil = clamp((abs(MatrixPalette[int(bi.w)][3].z) - 1.0) / 7.0, 0.0, 1.0);
	vec3 v = vec3(vtx.xy, -vtx.z);
	vec3 n = normalize(vec3(nrm.xy, -nrm.z));
	bool thorn = dot(nrm, nrm) > 20.25;
	float dist = (1.0 - bw.y / (bw.x + bw.y)) * KS_BIND_LEN + max(0.0, bw.z / bw.w - 1.0) * 0.01;
	bool blade = dist < 0.004;

	// 1. where this vertex sits on the bind curve
	float g = clamp(dist / KS_BIND_LEN, 0.0, 1.0) * 32.0;
	int gi = int(min(g, 31.0));
	vec3 bc = mix(KS_BIND_C[gi], KS_BIND_C[gi + 1], g - float(gi));
	vec3 by = normalize(mix(KS_BIND_T[gi], KS_BIND_T[gi + 1], g - float(gi)));
	if (blade) { bc = KS_BIND_C[0]; by = KS_BLADE_DIR; }
	vec3 bz = ksUp(by);
	vec3 bx = cross(by, bz);
	vec3 loc = v - bc; loc = vec3(dot(loc, bx), dot(loc, by), dot(loc, bz));
	vec3 ln = vec3(dot(n, bx), dot(n, by), dot(n, bz));

	// 2. how much the spike folds against the back (body lying down)
	float up = body[1][1];
	float low = 9.0;
	for (int i = 0; i < 6; i++) low = min(low, (body * vec4(KS_CP[i], 1.0)).y);
	low = min(low, (body * vec4(KS_TIP + KS_TIP_DIR * KS_BLADE_LEN, 1.0)).y);
	float fold = max(max(1.0 - smoothstep(0.10, 0.60, up), 1.0 - smoothstep(0.02, 0.14, low)), 1.0 - smoothstep(0.27, 0.52, body[3][1] + 0.663 * up - 0.0188 * body[2][1])) * (1.0 - steer);
	float back = smoothstep(0.25, 0.75, body[2][1]);

	// 3. control points of the curve
	vec3 pt[10];
	vec3 dir = normalize(mix(KS_BLADE_DIR, normalize(mat3(sway) * KS_BLADE_DIR), 1.0 - fold));
	vec3 tip = (sway * vec4(KS_TIP, 1.0)).xyz;
	vec3 tipDir = normalize(mat3(sway) * KS_TIP_DIR);
	vec3 tipUp = normalize(mat3(sway) * KS_TIP_UP);
	float h = distance(KS_ROOT, tip);
	vec3 ca = KS_ROOT + KS_ROOT_DIR * min(0.70, 0.45 * h + 0.10);
	vec3 cb = tip - tipDir * ((h < 1.1 ? 0.45 * h : 0.495 - 0.36 * smoothstep(1.1, 1.75, h)) + 0.06);
	// taut line: out of the back, over the hook, then straight to the blade root
	vec3 hk = KS_ROOT + KS_ROOT_DIR * 0.29;
	vec3 lineDir = tip - hk;
	float lineLen = max(0.2, length(lineDir));
	lineDir = normalize(lineDir);
	float lineOff = min(0.15, lineLen * 0.5);
	vec3 lineAt = hk + lineDir * lineOff;
	lineLen -= lineOff;
	vec3 ha = KS_ROOT + KS_ROOT_DIR * 0.21;
	vec3 hb = lineAt - lineDir * 0.25;
	// yanked line: up and back out of the root, a tight turn far behind, then forward over the head (world directions)
	vec3 ky = mat3(inv) * vec3(-0.09, 0.37, -0.56);
	vec3 kyUp = mat3(inv) * vec3(0.0, 1.0, 0.0);
	vec3 kyTop = KS_ROOT + ky + kyUp * 0.075 + mat3(inv) * vec3(0.0, 0.0, 0.12);
	// wound line: follows the path as far as it is wound, then leaves it smoothly for the blade
	float coilTo = max(0.0, (coil - 0.1) / 0.9), coilIn = coilTo * KS_COIL_LEN, coilOut = 1.0;
	vec3 coilA = vec3(0.0), coilB = vec3(0.0), coilC = vec3(0.0);
	if (coil > 0.0)
	{
		for (int i = 0; i < 9; i++)
		{
			vec4 q = vec4(KS_COIL[i], 1.0);
			vec3 a = (pelv * q).xyz;
			ksCoilPt[i] = KS_COIL_FOLLOW[i] <= 1.0 ? mix(q.xyz, a, KS_COIL_FOLLOW[i]) : mix(a, (inv * q).xyz, KS_COIL_FOLLOW[i] - 1.0);
		}
		coilA = ksCoil(coilTo);
		coilOut = max(0.001, distance(coilA, tip));
		coilB = coilA + normalize(ksCoil(min(1.0, coilTo + 0.03)) - ksCoil(max(0.0, coilTo - 0.03))) * min(0.5, coilOut * 0.30);
		coilC = tip - tipDir * min(0.9, coilOut * 0.38);
	}
	vec3 foldUp = vec3(0.0, 0.0, -1.0);
	float foldRoll = 0.0;
	if (fold > 0.0) foldUp = normalize(mix(vec3(0.0, 0.0, -1.0), vec3(-0.85749, 0.51450, 0.00000), back));
	for (int i = 0; i < 6; i++)
	{
		float t = float(i + 1) / 6.0;
		vec3 p = mix(KS_CP[i], (sway * vec4(KS_CP[i], 1.0)).xyz, pow(t, 1.3) * (1.0 - fold));
		if (steer > 0.0)
		{
			float s = 1.0 - t;
			vec3 q = KS_ROOT * (s * s * s) + ca * (3.0 * s * s * t) + cb * (3.0 * s * t * t) + tip * (t * t * t);
			if (taut > 0.0)
			{
				float r = min(1.0, float(i + 1) / 3.0), w = 1.0 - r;
				vec3 l = i < 3 ? KS_ROOT * (w * w * w) + ha * (3.0 * w * w * r) + hb * (3.0 * w * r * r) + lineAt * (r * r * r)
					: lineAt + lineDir * (i == 3 ? min(0.30, lineLen / 3.0) : i == 4 ? lineLen * 0.55 : lineLen);
				q = mix(q, l, taut);
			}
			if (yank > 0.0 && i < 5)
			{
				vec3 l = i == 0 ? KS_ROOT + ky * 0.36 : i == 1 ? KS_ROOT + ky * 0.78 - kyUp * 0.02 : i == 2 ? KS_ROOT + ky
					: i == 3 ? kyTop : mix(kyTop, tip, 0.45) - kyUp * 0.05;
				q = mix(q, l, yank);
			}
			p = mix(p, q, steer);
			if (coil > 0.0 && i < 5)
			{
				float a = float(i) / 5.0 * (coilIn + coilOut);
				float r = (a - coilIn) / coilOut, w = 1.0 - r;
				vec3 l = a <= coilIn ? ksCoil(a / KS_COIL_LEN) : coilA * (w * w * w) + coilB * (3.0 * w * w * r) + coilC * (3.0 * w * r * r) + tip * (r * r * r);
				p = mix(p, l, smoothstep(0.0, 0.1, coil) * steer);
			}
		}
		if (fold > 0.0)
		{
			// swing around the spine from the "face down" shape to the "face up" shape
			vec3 o = vec3(-0.052, 0.745, 0.0);
			vec3 a = mix(KS_FOLD_P[i], (pelv * vec4(KS_FOLD_P[i], 1.0)).xyz, KS_FOLD_PELVIS[i]) - o;
			vec3 b = KS_FOLD_S[i] - o;
			float aa = atan(a.y, a.x); if (aa < -0.3) aa += 6.28318;
			float ab = atan(b.y, b.x); if (ab < -0.3) ab += 6.28318;
			float an = mix(aa, ab, back);
			float r = mix(length(a.xy), length(b.xy), back);
			vec3 q = vec3(o.x + cos(an) * r, o.y + sin(an) * r, mix(a.z, b.z, back) - 0.05 * sin(3.14159 * back));
			p = mix(p, q, fold) + vec3(-0.10, 0.36, -0.14) * (sin(3.14159 * fold) * float(i) / 5.0 * (1.0 - back));
		}
		pt[i + 3] = p;
	}
	if (steer > 0.0) dir = normalize(mix(dir, tipDir, steer));
	if (fold > 0.0)
	{
		dir = normalize(mix(dir, normalize(mix(normalize(mat3(pelv) * vec3(0.26958, -0.96279, 0.01926)), vec3(0.99875, 0.04994, 0.00000), back)), fold));
		foldRoll = 1.5708 * (1.0 - back) * fold;
		pt[8] = ksFloor(pt[8], 0.032 + 0.012 * (1.0 - fold), body, inv);
		dir = normalize(ksFloor(pt[8] + dir * KS_BLADE_LEN, 0.032, body, inv) - pt[8]);
	}
	vec3 bladeAt = pt[8];
	pt[1] = KS_IN; pt[2] = KS_ROOT; pt[0] = 2.0 * pt[1] - pt[2]; pt[9] = pt[8] + dir * 0.12;

	// 4. centripetal Catmull-Rom through them, 7 segments, measured with 4 samples each
	for (int s = 0; s < 7; s++)
	{
		vec3 p0 = pt[s], p1 = pt[s + 1], p2 = pt[s + 2], p3 = pt[s + 3];
		float d0 = sqrt(distance(p0, p1)), d1 = sqrt(distance(p1, p2)), d2 = sqrt(distance(p2, p3));
		if (d1 < 0.0001) d1 = 1.0;
		if (d0 < 0.0001) d0 = d1;
		if (d2 < 0.0001) d2 = d1;
		vec3 t1 = ((p1 - p0) / d0 - (p2 - p0) / (d0 + d1) + (p2 - p1) / d1) * d1;
		vec3 t2 = ((p2 - p1) / d1 - (p3 - p1) / (d1 + d2) + (p3 - p2) / d2) * d1;
		ksSeg0[s] = p1; ksSeg1[s] = t1; ksSeg2[s] = -3.0 * p1 + 3.0 * p2 - 2.0 * t1 - t2; ksSeg3[s] = 2.0 * p1 - 2.0 * p2 + t1 + t2;
	}
	bool guided = steer > 0.0 || fold > 0.0;
	vec3 sp[29]; float sl[29];
	sp[0] = pt[1]; if (guided) sp[0] = ksFloor(sp[0], 0.026, body, inv);
	sl[0] = 0.0;
	for (int i = 1; i < 29; i++)
	{
		int s = (i - 1) / 4;
		sp[i] = ksEval(s, float(i - s * 4) * 0.25);
		if (guided) sp[i] = ksFloor(sp[i], 0.026, body, inv);
		sl[i] = sl[i - 1] + distance(sp[i], sp[i - 1]);
	}
	float len = sl[28];
	float stretch = clamp(len / KS_REST_LEN, 1.0, 4.7); // 4.7: the whole tube (bind length + spare vertebrae = 2.4424) covers the longest line, 15 tiles = 10.62
	float thin = 1.0 / sqrt(1.0 + 0.42 * (stretch - 1.0));
	float dn = blade ? 0.0 : dist * stretch * (KS_REST_LEN / KS_BIND_LEN); // longer curve: vertebrae spread out up to 4.7 times, then the spare ones come out. shorter: the rest stays inside the back
	float at = clamp(len - dn, 0.0, len);

	// 5. position, direction and twist at that distance
	int k = 0;
	for (int i = 1; i < 28; i++) if (sl[i] <= at) k = i;
	float f = clamp((at - sl[k]) / max(0.000001, sl[k + 1] - sl[k]), 0.0, 1.0);
	vec3 c = ksEval(k / 4, (float(k - (k / 4) * 4) + f) * 0.25);
	vec3 y; vec3 z;
	if (!guided)
	{
		y = blade ? dir : normalize(ksEvalD(k / 4, (float(k - (k / 4) * 4) + f) * 0.25));
		z = ksUp(y);
	}
	else
	{
		c = ksFloor(c, 0.026, body, inv);
		// twist-free frame carried along the curve, then turned towards what the thorns should face
		vec3 ty = normalize(sp[1] - sp[0]); vec3 tz = ksUp(ty);
		float a0 = 0.0, a1 = 0.0, w0 = 1.0 - smoothstep(0.0, 0.35, fold), w1 = smoothstep(0.3, 1.0, fold);
		vec3 ya = ty, yb = ty, za = tz, zb = tz; float ra = 0.0, rb = 0.0;
		for (int i = 0; i < 29; i++)
		{
			vec3 ny = normalize(sp[min(28, i + 1)] - sp[max(0, i - 1)]);
			if (i > 0)
			{
				vec3 e = sp[i] - sp[i - 1]; float c1 = dot(e, e);
				vec3 rz = tz, ry = ty;
				if (c1 > 1e-10) { rz -= 2.0 / c1 * dot(e, tz) * e; ry -= 2.0 / c1 * dot(e, ty) * e; }
				vec3 e2 = ny - ry; float c2 = dot(e2, e2);
				if (c2 > 1e-10) rz -= 2.0 / c2 * dot(e2, rz) * e2;
				tz = normalize(rz - ny * dot(rz, ny));
			}
			ty = ny;
			float q = ksAngle(ty, tz, ksUp(ty)); a0 = q + 6.28318 * floor((a0 - q) / 6.28318 + 0.5);
			if (fold > 0.0)
			{
				vec3 rr = foldUp - ty * dot(foldUp, ty);
				if (dot(rr, rr) > 0.0225) { q = ksAngle(ty, tz, normalize(rr)); a1 = q + 6.28318 * floor((a1 - q) / 6.28318 + 0.5); }
			}
			float r = a0 * w0 * (1.0 - steer) + a1 * w1 * smoothstep(0.0, 1.0, float(i) / 28.0 * 2.2);
			if (i == k) { ya = ty; za = tz; ra = r; }
			if (i == k + 1) { yb = ty; zb = tz; rb = r; }
		}
		vec3 endUp = normalize(tipUp - ty * dot(tipUp, ty));
		float endTurn = ksAngle(ty, tz, endUp) * steer;
		float turn = mix(ra, rb, f) + endTurn * smoothstep(0.0, 1.0, (float(k) + f) / 28.0 * 1.15);
		y = blade ? dir : normalize(mix(ya, yb, f));
		z = mix(za, zb, f); z = normalize(z - y * dot(z, y));
		if (blade) turn += foldRoll;
		z = z * cos(turn) + cross(y, z) * sin(turn);
	}
	if (blade) c = bladeAt;
	vec3 x = cross(y, z);

	// 6. size, then back to the body
	float s = 1.0;
	if (!blade)
	{
		s = ksSize(dn) / ksSize(dist);
		if (thorn) s *= smoothstep(0.020, 0.045, len - dn);
		else s *= ksRoot(dn, len, thin) / ksRoot(dist, KS_BIND_LEN, KS_BIND_THIN);
	}
	loc *= s;
	vec4 o = body * vec4(c + x * loc.x + y * loc.y + z * loc.z, 1.0);
	if (steer < 0.5) o.y = max(o.y, 0.004);
	outN = mat3(body) * (x * ln.x + y * ln.y + z * ln.z);
	outN.z = -outN.z;
	return vec3(o.xy, -o.z);
}
// ---- end of the shared spike block ----

void main()
{
	vec4 position = vec4(vertex.xyz, 1.0);
	vec4 normal = vec4(normal.xyz, 0.0);
	vec3 pongduBindNormal = normal.xyz; // bind-space normal, before skinning

	texCoords = uv;

	mat4 boneEffect = mat4(0.0);
	if(boneWeights.x > 0.0)
		boneEffect += MatrixPalette[int(boneIndices.x)] * boneWeights.x;
	if(boneWeights.y > 0.0)
		boneEffect += MatrixPalette[int(boneIndices.y)] * boneWeights.y;
	if(boneWeights.z > 0.0)
		boneEffect += MatrixPalette[int(boneIndices.z)] * boneWeights.z;
	if(boneWeights.w > 0.0)
		boneEffect += MatrixPalette[int(boneIndices.w)] * boneWeights.w;

	normal = boneEffect * normal;

	position = boneEffect * position;
	float pongduN2 = dot(pongduBindNormal, pongduBindNormal);
	if(pongduN2 > 3.24 && pongduN2 < 4.84) // normal length 1.8..2.2 = slammer mesh
	{
		vec3 pongduPivot = (MatrixPalette[int(boneIndices.x)] * PONGDU_SPINE1_BIND).xyz;
		float pongduK = 1.0 + (PONGDU_SCALE - 1.0) * pongduUpperWeight(vertex.xyz);
		position.xyz = pongduPivot + (position.xyz - pongduPivot) * pongduK;
	}
	else if(pongduN2 > 7.29 && pongduN2 < 10.89) // normal length 2.7..3.3 = rumbler mesh
		position.xyz *= PONGDU_RUMBLER_SCALE;
	else if(pongduN2 > 12.25 && pongduN2 < 30.25) // normal length 3.5..5.5 = scorpia spike
	{
		vec3 ksUnused;
		position.xyz = ksSpike(vertex.xyz, pongduBindNormal, boneWeights, boneIndices, ksUnused);
	}
	position.xyz = position.xyz * FinalScale;

	vec4 o = ModelViewProjection * position;
//	o.z -= DepthBias;
	gl_Position = o;
}

