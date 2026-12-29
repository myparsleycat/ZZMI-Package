// PetraScyll, LeoTorrez, SinOfSeven
#ifdef SHAPE_KEY_NATIVE_CB
cbuffer ShapeKey : register(b0) {
  uint2 dispatch;
  float weight;
};
#else
Texture1D<float4> IniParams : register(t120);
#endif

Buffer<uint4> OffsetB : register(t100);
RWBuffer<uint4> Subranges : register(u6);
RWBuffer<float> MultipliersRW : register(u7);

#define NO_ROW 0xFFFFFFFF

[numthreads(1, 1, 1)] void main(uint3 ThreadId : SV_DispatchThreadID) {
  uint len = 0;
  OffsetB.GetDimensions(len);

  // No early exit: with a break in this loop, some AMD GPUs store the multiplier in every row.
  uint row = NO_ROW;
  uint split = NO_ROW;
#ifndef SHAPE_KEY_NATIVE_CB
  uint2 dispatch = (uint2)IniParams[0].xy;
  float weight = IniParams[0].z;
#endif
  for (uint i = 0; i < len; i++) {
    uint4 key = OffsetB[i];
    if (all(dispatch == key.xy)) {
      row = min(row, i);
    } else if (key.y > dispatch.y && dispatch.x >= key.x &&
               dispatch.x - key.x <= key.y - dispatch.y && key.w % key.y == 0) {
      split = min(split, i);
    }
  }

  if (row < len) {
    MultipliersRW[row] = weight;
  } else if (split < len) {
    uint count = Subranges[0].x;
    if (count < 64) {
      Subranges[count + 1] = uint4(split, dispatch.x - OffsetB[split].x, dispatch.y, asuint(weight));
      Subranges[0] = uint4(count + 1, 0, 0, 0);
    }
  }
}
