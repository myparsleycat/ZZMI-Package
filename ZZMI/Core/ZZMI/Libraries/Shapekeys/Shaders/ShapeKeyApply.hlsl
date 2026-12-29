// LeoTorrez, SinsOfSeven
struct Delta {
  uint vertexIndex;
  float3 pos;
  float3 norm;
  float3 tan;
};

RWByteAddressBuffer output : register(u7);
StructuredBuffer<Delta> deltas : register(t100);
// x = old offset, y = old count, z = offset, w = count
Buffer<uint4> identity : register(t101);
Buffer<float> multipliers : register(t102);
Buffer<float> overrides : register(t103);
Buffer<uint4> subranges : register(t104);

void InterlockedAddFloat(RWByteAddressBuffer buffer, uint addr, float value) {
  // https://www.gamedev.net/forums/topic/613648-dx11-interlockedadd-on-floats-in-pixel-shader-workaround/
  uint comp, orig = buffer.Load(addr);
  [allow_uav_condition] do {
    uint sum = asuint(asfloat(orig) + value);
    comp = orig;
    buffer.InterlockedCompareExchange(addr, comp, sum, orig);
  }
  while (orig != comp)
    ;
}

float GetWeightForDelta(uint deltaIndex, uint shapeKeyTotal) {
  uint left = 0;
  uint right = shapeKeyTotal;
  while (left < right) {
    uint mid = left + (right - left) / 2;
    uint2 range = identity[mid].zw;
    // Unused rows at the end of the identity table contain two zeros.
    if (all(range == 0) || deltaIndex < range.x) {
      right = mid;
    } else if (deltaIndex - range.x >= range.y) {
      left = mid + 1;
    } else {
      float value = overrides[mid];
      if (abs(value) > 0.0001f)
        return value;
      // A mod can concatenate independent game keys and repeat the block for each mesh copy.
      float weight = multipliers[mid];
      uint count = min(subranges[0].x, 64u);
      for (uint i = 1; i <= count; ++i) {
        uint4 part = subranges[i];
        if (part.x == mid && (deltaIndex - range.x) % identity[mid].y - part.y < part.z)
          weight = asfloat(part.w);
      }
      return weight;
    }
  }
  return 0.0;
}

[numthreads(64, 1, 1)] void main(uint3 dispatchThreadID : SV_DispatchThreadID) {
  uint deltaIndex = dispatchThreadID.x;
  uint deltaLen, deltaStride;
  deltas.GetDimensions(deltaLen, deltaStride);
  if (deltaIndex >= deltaLen) {
    return;
  }

  Delta delta = deltas[deltaIndex];
  uint length;
  identity.GetDimensions(length);
  float weight = GetWeightForDelta(deltaIndex, length);

  if (abs(weight) < 0.0001f) {
    return;
  }
  uint byteOffset = delta.vertexIndex * 40;
  InterlockedAddFloat(output, byteOffset + 0, delta.pos.x * weight);
  InterlockedAddFloat(output, byteOffset + 4, delta.pos.y * weight);
  InterlockedAddFloat(output, byteOffset + 8, delta.pos.z * weight);

  InterlockedAddFloat(output, byteOffset + 12, delta.norm.x * weight);
  InterlockedAddFloat(output, byteOffset + 16, delta.norm.y * weight);
  InterlockedAddFloat(output, byteOffset + 20, delta.norm.z * weight);

  InterlockedAddFloat(output, byteOffset + 24, delta.tan.x * weight);
  InterlockedAddFloat(output, byteOffset + 28, delta.tan.y * weight);
  InterlockedAddFloat(output, byteOffset + 32, delta.tan.z * weight);

  return;
}
