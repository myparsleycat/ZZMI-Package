#include "../../Game/Game.hlsli"

// Byte offsets in the per-character record. Zero indicates an unset frame or component.
#define SETTINGS 0
#define REFERENCE 16
#define ORIGIN 32
#define PREVIOUS 48
#define RECENT 4

RWByteAddressBuffer CharacterRecords : register(u1);
RWByteAddressBuffer ComponentRecords : register(u2);
Texture1D<float4> IniParams : register(t120);
