#version 110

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
