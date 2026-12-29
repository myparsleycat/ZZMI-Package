#ifndef GAME_HLSLI
#define GAME_HLSLI

#define TOLERANCE 1e-3
#define BONE_ROWS 3

// The DX12 runtime exposes each bone as three affine rows at vs-t0.
// The bind pose swaps z and -x. Root translation along x gives the pelvis height.
bool is_root(float4 thirdRow)
{
	return all(abs(thirdRow - float4(-1, 0, 0, 0)) < TOLERANCE);
}

#endif
