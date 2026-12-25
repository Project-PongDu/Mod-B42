#version 110

// 컬티스트 쥐 장판. TintColour 는 버텍스 셰이더가 시간·방향 값으로 쓰므로 여기서는 색에 곱하지 않는다.
varying vec3 vertColour;
varying vec3 vertNormal;
varying vec2 texCoords;

uniform sampler2D Texture;
uniform float Alpha;
uniform vec3 AmbientColour;
uniform vec3 Light4Colour;

void main()
{
	vec4 texSample = texture2D(Texture, texCoords);
	if (texSample.w < 0.01)
	{
		discard;
	}
	vec3 lighting = min(AmbientColour + Light4Colour * 0.7, vec3(1.0));
	gl_FragColor = vec4(Alpha * texSample.xyz * lighting * vertColour, Alpha * texSample.w);
}
