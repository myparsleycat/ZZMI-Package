// A component that borrows no bones keeps the result of its first skin.
#include "Common.hlsli"

RWBuffer<uint> args_buffer : register(u0);

Texture1D<float4> IniParams : register(t120);

#define CONSUMER		((uint)IniParams[0].x)
#define VERTEX_COUNT	((uint)IniParams[0].y)
#define COMPUTE_SKIN	(IniParams[0].z != 0)

[numthreads(MAX_COMPONENTS, 1, 1)]
void main(uint group_index : SV_GroupIndex)
{
	load_table(group_index, false);
	bool borrows = borrows_any(group_index, CONSUMER);

	if (group_index == 0)
	{
		// DX12 skins 64 vertices per group. DX11 draws one instance from vertex zero.
		uint count = COMPUTE_SKIN ? (VERTEX_COUNT + 63) / 64 : VERTEX_COUNT;
		args_buffer[0] = borrows ? count : 0;
		args_buffer[1] = 1;
		args_buffer[2] = COMPUTE_SKIN ? 1 : 0;
		args_buffer[3] = 0;
	}
}
