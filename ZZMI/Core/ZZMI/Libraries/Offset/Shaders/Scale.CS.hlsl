#include "Common.hlsli"

RWBuffer<float> Output : register(u0);

[numthreads(64, 1, 1)]
void main(uint vertex : SV_DispatchThreadID)
{
	float4 transform = asfloat(ComponentRecords.Load4(0));
	if (vertex >= (uint)IniParams[1].z || transform.w == 0)
		return;

	uint at = vertex * (uint)IniParams[1].w;
	float3 position = float3(Output[at], Output[at + 1], Output[at + 2]);
	position = transform.w * position + transform.xyz;
	Output[at] = position.x;
	Output[at + 1] = position.y;
	Output[at + 2] = position.z;
}
