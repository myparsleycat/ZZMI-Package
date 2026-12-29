#include "Common.hlsli"

cbuffer Placement : register(b0)
{
	float4 world[4];
}

[numthreads(1, 1, 1)]
void main()
{
	float4 options = IniParams[0];
	float3 settings = asfloat(CharacterRecords.Load3(SETTINGS));
	if (options.x > 0)
		settings.x = options.x;
	if (options.y > -1000)
		settings.y = options.y;
	if (options.z >= 0)
		settings.z = options.z;
	CharacterRecords.Store3(SETTINGS, asuint(settings));

	ComponentRecords.Store4(0, 0);
	float3x3 rotation = float3x3(world[0].xyz, world[1].xyz, world[2].xyz);
	float3 cofactor = cross(rotation[1], rotation[2]);
	float det = dot(rotation[0], cofactor);
	if (abs(det) < TOLERANCE || any(abs(float4(world[0].w, world[1].w, world[2].w, world[3].w - 1)) >= TOLERANCE))
		return;

	float frame = IniParams[1].x + 1;
	float3 reference = asfloat(CharacterRecords.Load3(REFERENCE));
	float4 origin = asfloat(CharacterRecords.Load4(ORIGIN));
	if (reference.x == options.w && reference.y == frame)
	{
		if (origin.w != frame)
			CharacterRecords.Store4(PREVIOUS, asuint(origin));
		origin = float4(world[3].xyz, frame);
		CharacterRecords.Store4(ORIGIN, asuint(origin));
	}

	float scale = settings.x > 0 ? settings.x : 1;
	float3 shift = float3(0, settings.y, 0);
	if (scale != 1)
	{
		if (origin.w == 0 || frame - origin.w > RECENT)
			return;

		// A part drawn before the reference can predict its origin from consecutive frames.
		float3 pivot = origin.xyz;
		float4 previous = asfloat(CharacterRecords.Load4(PREVIOUS));
		if (frame - origin.w == 1 && previous.w > 0 && origin.w - previous.w == 1)
			pivot += origin.xyz - previous.xyz;
		pivot.y += settings.z - reference.z;
		shift += (1 - scale) * (pivot - world[3].xyz);
	}

	float3x3 inverse = transpose(float3x3(cofactor, cross(rotation[2], rotation[0]), cross(rotation[0], rotation[1]))) / det;
	ComponentRecords.Store4(0, asuint(float4(mul(shift, inverse), scale)));
}
