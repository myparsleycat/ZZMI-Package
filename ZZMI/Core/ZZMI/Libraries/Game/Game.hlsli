// ZZZ: how the game lays out what the libraries' shaders read.
#ifndef GAME_HLSLI
#define GAME_HLSLI

#include "../Character/Shaders/Bones.hlsli"

// the skinning shader's palette: float4x3 bones[1024], three float4 rows a bone
#define MAX_BONES		1024
#define BONE_ROWS		3
// a vertex's blend: its float weights, then as many uint bone indices
#define INFLUENCES		4
// the two-bone skinning shader's blend, told apart by its stride in words
#define TWO_BONE_INFLUENCES	2
#define TWO_BONE_STRIDE		4
// a skinned vertex's position, in floats from its start
#define POSITION_OFFSET	0
#define WORLD_UP		float3(0, 1, 0)

// this draw's object->world as CommandList\Game\BindPlacement binds it: rows 0-3, row vectors
cbuffer Placement : register(b0)
{
	float4 placement[4];
}

float4x4 object_to_world()
{
	return float4x4(placement[0], placement[1], placement[2], placement[3]);
}

Affine load_bone(Buffer<float4> palette, uint bone)
{
	float4	row0	= palette[bone * BONE_ROWS];
	float4	row1	= palette[bone * BONE_ROWS + 1];
	float4	row2	= palette[bone * BONE_ROWS + 2];

	Affine affine;
	affine.rotation = float3x3(row0.xyz, row1.xyz, row2.xyz);
	affine.translation = float3(row0.w, row1.w, row2.w);
	return affine;
}

void store_bone(RWBuffer<float4> palette, uint bone, Affine affine)
{
	palette[bone * BONE_ROWS] = float4(affine.rotation[0], affine.translation.x);
	palette[bone * BONE_ROWS + 1] = float4(affine.rotation[1], affine.translation.y);
	palette[bone * BONE_ROWS + 2] = float4(affine.rotation[2], affine.translation.z);
}

uint palette_bones(Buffer<float4> palette)
{
	uint rows;
	palette.GetDimensions(rows);
	return min(rows / BONE_ROWS, MAX_BONES);
}

// a component is skinned in its root's space, at hip height: the bind's axis swap (z-up to -x) gives the root the third row (-1, 0, 0, 0).
bool is_root(float4 third_row)
{
	return all(abs(third_row - float4(-1, 0, 0, 0)) < TOLERANCE);
}

bool is_root(Affine bone)
{
	return is_root(float4(bone.rotation[2], bone.translation.z));
}

// a root translates to the floor point under it: its rest height is along x
float rest_height(Affine root)
{
	return root.translation.x;
}

uint blend_influences(uint stride)
{
	// Rigid streams store the index in the first word, with an optional second word on DX11.
	if (stride == 1 || stride == 2)
		return 1;
	return stride == TWO_BONE_STRIDE ? TWO_BONE_INFLUENCES : INFLUENCES;
}

float blend_weight(Buffer<uint> blends, uint blend, uint k)
{
	return asfloat(blends[blend + k]);
}

uint blend_bone(Buffer<uint> blends, uint blend, uint influences, uint k)
{
	return blends[blend + (influences == 1 ? 0 : influences + k)];
}

uint blend_bone(Buffer<uint> blends, uint blend, uint k)
{
	return blend_bone(blends, blend, INFLUENCES, k);
}

#endif
