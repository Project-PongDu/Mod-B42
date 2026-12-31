#version 110

varying vec3 vertColour;
varying vec3 vertNormal;
varying vec2 texCoords;

uniform sampler2D Texture;
uniform float Alpha;

void main()
{
	vec4 texSample = texture2D(Texture, texCoords);
	if (texSample.w < 0.01)
	{
		discard;
	}
	// Tile-object path: vertColour is the tile lighting (see knox_ratfield_obj_static.vert). AmbientColour holds shader parameters here, not light.
	gl_FragColor = vec4(Alpha * texSample.xyz * vertColour, Alpha * texSample.w);
}
