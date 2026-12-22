#version 330

// PongDu override of the vanilla aim outline shader (skinned variant). Vanilla 42.23 copy + two blocks.
// The outline pass swaps every character model's shader for this one, so the slammer's upper-body
// scale (pongdu_slammerscale.vert) was missing from the outline. Slammer meshes mark themselves with
// vertex normals of length 2 (every other mesh: 1); marked vertices get the same scale here.
// Keep the PONGDU_ constants and the formula identical to pongdu_slammerscale.vert.
// The rumbler mesh uses normals of length 3 and is scaled as a whole; keep PONGDU_RUMBLER_SCALE identical to pongdu_rumblerscale.vert.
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
	position.xyz = position.xyz * FinalScale;

	vec4 o = ModelViewProjection * position;
//	o.z -= DepthBias;
	gl_Position = o;
}

