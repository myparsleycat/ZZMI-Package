#include "Common.hlsli"

Buffer<float4> Bones : register(t0);
RWByteAddressBuffer CharacterRecords : register(u1);
Texture1D<float4> IniParams : register(t120);
groupshared uint firstRoot;
groupshared uint elected;

[numthreads(64, 1, 1)]
void main(uint index : SV_GroupIndex)
{
	uint count = palette_bones(Bones);
	if (index == 0)
		firstRoot = count;
	GroupMemoryBarrierWithGroupSync();

	for (uint bone = index; bone < count; bone += 64)
	{
		if (is_root(load_bone(Bones, bone)))
			InterlockedMin(firstRoot, bone);
	}
	GroupMemoryBarrierWithGroupSync();

	if (index == 0)
	{
		elected = 0;
		float component = IniParams[0].x;
		float frame = IniParams[0].y;
		float reference = load_float(CharacterRecords, CHARACTER_REFERENCE);
		bool stale = frame - load_float(CharacterRecords, REFERENCE_FRAME) > RECENT;
		if (firstRoot < count)
		{
			float height = rest_height(load_bone(Bones, firstRoot));
			if (reference == 0 || stale || reference == component || height < load_float(CharacterRecords, CHARACTER_ROOT_HEIGHT) - TOLERANCE)
			{
				if (reference != component || stale)
				{
					store_float(CharacterRecords, CHARACTER_WORLD_FRAME, -RECENT - 1);
					store_float(CharacterRecords, CHARACTER_PREVIOUS_FRAME, -RECENT - 1);
				}
				store_float(CharacterRecords, CHARACTER_REFERENCE, component);
				store_float(CharacterRecords, CHARACTER_ROOT_HEIGHT, height);
				store_float(CharacterRecords, REFERENCE_FRAME, frame);
				CharacterRecords.Store(REFERENCE_COUNT, count);
				elected = 1;
			}
		}
		else if (stale || reference == component)
			store_float(CharacterRecords, CHARACTER_REFERENCE, 0);
	}
	GroupMemoryBarrierWithGroupSync();
	if (elected)
		for (uint i = index; i < count; i += 64)
			store_affine(CharacterRecords, REFERENCE_BONES + i * AFFINE_STRIDE, load_bone(Bones, i));
}
