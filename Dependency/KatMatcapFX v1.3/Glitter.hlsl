// ShaderRegex payload source. build_glitter.py compiles/remaps its assembly.
// This is a stylized approximation, not a literal lilToon port.
Texture1D<float4> IniParams : register(t120);
Texture2D<float4> GlitterMask : register(t119);
SamplerState MaskSampler : register(s0);

float3 Hash(float2 cell)
{
    uint2 q = (uint2)((int2)cell);
    uint n = (q.x * 1597334677u) ^ (q.y * 3812015801u);
    return float3(n * 1597334677u, n * 3812015801u, n * 2912667907u) / 4294967295.0;
}

float4 main(float4 uvInput : TEXCOORD0, float4 normalInput : TEXCOORD1) : SV_Target
{
    float2 uv = uvInput.xy;
    float2 viewNormalXY = normalInput.xy;
    // 121: enabled, tiling, radius in UV cells, brightness
    // 122: time in seconds, speed, sparkle sharpness, camera-angle sensitivity
    // 123: RGB tint, optional mask strength
    float4 p = IniParams.Load(int2(121, 0));
    float4 result = 0;
    if (p.x >= 0.5)
    {
    float4 animation = IniParams.Load(int2(122, 0));
    float4 tint = IniParams.Load(int2(123, 0));
    float2 pos = uv * p.y;
    float2 cell = floor(pos);
    float best = 1e20;
    float3 seed = 0;
    // 3x3 neighboring cells avoid clipping particles at cell boundaries.
    [unroll] for (int y = -1; y <= 1; ++y)
    [unroll] for (int x = -1; x <= 1; ++x)
    {
        float2 offset = float2(x, y);
        float3 noise = Hash(cell + offset);
        float2 delta = frac(pos) - offset - noise.xy;
        float distance2 = dot(delta, delta);
        if (distance2 < best) { best = distance2; seed = noise; }
    }
    float distance = sqrt(best);
    float aa = max(fwidth(distance), 0.00001);
    float particle = 1 - smoothstep(max(0, p.z - aa), p.z + aa, distance);
    // ponytail: derivative fade suppresses subpixel flicker instead of rebuilding
    // the procedural pattern at lower LOD; distant particles fade out.
    float footprint = max(length(ddx(pos)), length(ddy(pos)));
    particle *= saturate(p.z / max(footprint, 0.00001));
    float2 direction = seed.xy * 2 - 1;
    float phase = seed.z * 6.2831853 + animation.x * animation.y * 6.2831853;
    phase += dot(direction, viewNormalXY) * animation.w;
    float sparkle = pow(saturate(0.5 + 0.5 * cos(phase)), max(animation.z, 1));
    uint width, height;
    GlitterMask.GetDimensions(width, height);
    float mask = 1;
    if (width > 0 && height > 0)
        mask = saturate(GlitterMask.SampleLevel(MaskSampler, uv, 0).r * tint.a);
    result = float4(tint.rgb * (p.w * particle * sparkle * mask), 0);
    }
    return result;
}
