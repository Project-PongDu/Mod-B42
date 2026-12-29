#version 330

// Knox scorpia body parts: basicEffect copy that closes the jaw and keeps the forearm blade above the ground. The frag is the untouched basicEffect copy.

layout (location = 0) in vec4 vertex;
layout (location = 1) in vec4 normal;
layout (location = 2) in vec4 boneWeights;
layout (location = 3) in vec4 boneIndices;
layout (location = 4) in vec2 uv;

out vec3 vertColour;
out vec3 vertNormal;
out vec2 texCoords;

uniform mat4 ModelViewProjection;
uniform float targetDepth = 0.5;
uniform float DepthBias;
uniform mat4 MatrixPalette[60];
uniform vec2 UVScale = vec2(1,1);
uniform float HighResDepthMultiplier = 0.0; // 0.5 when drawing models to double-sized chunk textures
uniform float FinalScale = 1.0;

// Mesh rules (exporter must follow): vertex normal length 6 = jaw, 7 = forearm blade, 1 = plain skinning.
// Jaw vertices: SkinWeights block order Head, Prop2. Prop2 share = 0.0002 + 0.002 * (how far this vertex follows the jaw hinge).
// Forearm blade vertices: R_Forearm is the first block, so boneIndices.x is always the forearm.
// Clip signal: Bip01_Prop2 height, y <= 2: jaw hangs open 20 degrees (as modelled), y = 10: closed.
const float KB_JAW_CLOSE = 0.305433;
const vec3 KB_ELBOW = vec3(-0.23663, 0.75882, -0.05275);
const vec3 KB_BLADE_MID = vec3(-0.36053, 0.75511, -0.04910);
const vec3 KB_TIPS[14] = vec3[14](
	vec3(-0.50189, 0.74379, -0.07155),
	vec3(-0.31592, 0.75192, -0.07413),
	vec3(-0.63312, 0.73457, -0.01531),
	vec3(-0.33174, 0.76252, -0.02580),
	vec3(-0.66004, 0.73102, -0.02881),
	vec3(-0.32009, 0.77393, -0.04812),
	vec3(-0.37052, 0.75428, -0.01235),
	vec3(-0.35270, 0.78391, -0.04847),
	vec3(-0.32310, 0.74328, -0.04447),
	vec3(-0.52102, 0.74499, 0.00279),
	vec3(-0.50310, 0.74853, -0.07890),
	vec3(-0.45120, 0.77774, -0.04320),
	vec3(-0.36846, 0.75718, -0.08360),
	vec3(-0.33611, 0.73488, -0.04551));

// everything here works with z pointing forward (flipped back at the end)
vec3 kbJaw(vec3 v, float a, bool isNormal)
{
	vec2 o = isNormal ? vec2(0.0) : vec2(0.8790, -0.0225);
	float y = v.y - o.x, z = v.z - o.y, c = cos(a), s = sin(a);
	return vec3(v.x, o.x + y * c - z * s, o.y + y * s + z * c);
}

// lifts the blade around the elbow when its tips would go below the ground
void kbLay(mat4 fore, float share, inout vec3 p, inout vec3 n)
{
	vec3 e = (fore * vec4(KB_ELBOW, 1.0)).xyz;
	vec3 m = (fore * vec4(KB_BLADE_MID, 1.0)).xyz - e;
	vec2 h = m.xz / max(0.0001, length(m.xz));
	float a = 0.0;
	for (int i = 0; i < 14; i++)
	{
		vec3 q = (fore * vec4(KB_TIPS[i], 1.0)).xyz;
		float u = dot(q.xz - e.xz, h), y = q.y - e.y, r = length(vec2(u, y));
		if (q.y < 0.004) a = max(a, asin(clamp((0.004 - e.y) / r, -1.0, 1.0)) - atan(y, u));
	}
	if (a <= 0.0) return;
	vec3 d = p - e;
	float w = a * share * smoothstep(0.0, 1.0, length(d) / 0.07), c = cos(w), s = sin(w), u = dot(d.xz, h), t = u * c - d.y * s - u;
	p = vec3(p.x + t * h.x, e.y + d.y * c + u * s, p.z + t * h.y);
	u = dot(n.xz, h); t = u * c - n.y * s - u;
	n = vec3(n.x + t * h.x, n.y * c + u * s, n.z + t * h.y);
}

void main()
{
	vec4 position = vec4(vertex.xyz, 1.0);
	vec4 normal = vec4(normal.xyz, 0.0);

	texCoords = uv * UVScale.xy;

	mat4 boneEffect = mat4(0.0);
	if(boneWeights.x > 0.0)
		boneEffect += MatrixPalette[int(boneIndices.x)] * boneWeights.x;
	if(boneWeights.y > 0.0)
		boneEffect += MatrixPalette[int(boneIndices.y)] * boneWeights.y;
	if(boneWeights.z > 0.0)
		boneEffect += MatrixPalette[int(boneIndices.z)] * boneWeights.z;
	if(boneWeights.w > 0.0)
		boneEffect += MatrixPalette[int(boneIndices.w)] * boneWeights.w;

	vec3 kbN = normal.xyz;
	float mark = dot(kbN, kbN);
	vec3 flip = vec3(1.0, 1.0, -1.0);
	vec4 skinned;
	if (mark > 30.25 && mark < 42.25) // jaw
	{
		float follow = clamp((boneWeights.y / (boneWeights.x + boneWeights.y) - 0.0002) / 0.002, 0.0, 1.0);
		float shut = clamp((MatrixPalette[int(boneIndices.y)][3].y - 2.0) / 8.0, 0.0, 1.0);
		float a = -KB_JAW_CLOSE * shut * follow;
		mat4 head = MatrixPalette[int(boneIndices.x)];
		skinned = head * vec4(kbJaw(vertex.xyz * flip, a, false) * flip, 1.0);
		vertNormal = mat3(head) * (kbJaw(kbN * flip, a, true) * flip);
	}
	else
	{
		skinned = boneEffect * position;
		vertNormal = (boneEffect * normal).xyz;
		if (mark > 42.25) // forearm blade
		{
			mat4 mz = mat4(1.0); mz[2][2] = -1.0;
			vec3 p = skinned.xyz * flip, n = vertNormal * flip;
			kbLay(mz * MatrixPalette[int(boneIndices.x)] * mz, boneWeights.x, p, n);
			skinned.xyz = p * flip; vertNormal = n * flip;
		}
	}
	skinned.y = max(skinned.y, 0.004);

#if 1
	vertColour = vec3(1.0);
#else
	vec3 scalevec;
	mat4 m = boneEffect;

    scalevec.x = length(vec3(m[0][0], m[0][1], m[0][2]));
    scalevec.y = length(vec3(m[1][0], m[1][1], m[1][2]));
    scalevec.z = length(vec3(m[2][0], m[2][1], m[2][2]));
    float scale = length(scalevec);
	float blood = scale;
	blood = clamp(blood, 0.0, 0.01)  * 100.0;
	vertColour = vec3(1.0,blood,blood);


#endif

	vec4 positionScaled = skinned;
	positionScaled.xyz *= FinalScale;
	vec4 o = ModelViewProjection * positionScaled;

	vec4 origin = ModelViewProjection * vec4(0, 0, 0, 1);
	o.z += (origin.z - o.z) * HighResDepthMultiplier;

//	o.z -= DepthBias;
//	o.z /= 16.0f;
	float clip = ((o.z+1.0) / 2.0); // -1,+1 -> 0,2 -> 0,1
	clip += targetDepth - 0.5;
	o.z = (clip*2)-1; // 0-1 -> 0-2 -> -1,+1

	gl_Position = o;
}
