#include "Common.hlsli"

Buffer<float4> Bones : register(t0);
groupshared uint firstRoot;

[numthreads(64, 1, 1)]
void main(uint index : SV_GroupIndex)
{
	uint rows;
	Bones.GetDimensions(rows);
	uint count = rows / BONE_ROWS;
	if (index == 0)
		firstRoot = count;
	GroupMemoryBarrierWithGroupSync();

	for (uint bone = index; bone < count; bone += 64)
	{
		if (is_root(Bones[bone * BONE_ROWS + 2]))
			InterlockedMin(firstRoot, bone);
	}
	GroupMemoryBarrierWithGroupSync();

	if (index != 0 || firstRoot == count)
		return;

	// Select the lowest root on the GPU while the skinning command list is still recording.
	float component = IniParams[0].x;
	float frame = IniParams[0].y + 1;
	float height = Bones[firstRoot * BONE_ROWS].w;
	float3 reference = asfloat(CharacterRecords.Load3(REFERENCE));
	if (reference.x == 0 || reference.x == component || frame - reference.y > RECENT || height < reference.z - TOLERANCE)
		CharacterRecords.Store3(REFERENCE, asuint(float3(component, frame, height)));
}
