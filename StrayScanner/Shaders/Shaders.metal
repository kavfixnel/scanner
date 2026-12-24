//
//  Shaders.metal
//  Stray Scanner
//
//  Created by Kenneth Blomqvist on 11/28/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//

#include <metal_stdlib>
#import "ShaderTypes.h"

using namespace metal;

// The depth range covered by the colors, in meters.
constant float NearDepth = 0.3;
constant float FarDepth = 6.0;

// Colors from near to far. The legend in NewSession.swift uses the same ones.
constant int DepthColorCount = 6;
constant float DepthColorStops[DepthColorCount] = { 0.0, 0.18, 0.38, 0.58, 0.78, 1.0 };
constant float3 DepthColors[DepthColorCount] = {
    float3(1.000, 0.925, 0.588),
    float3(1.000, 0.690, 0.282),
    float3(0.941, 0.361, 0.314),
    float3(0.659, 0.212, 0.549),
    float3(0.322, 0.180, 0.588),
    float3(0.094, 0.094, 0.329)
};

struct VertexIn {
    float2 vertexCoordinates [[attribute(0)]]; // Position index 0.
    float2 textureCoordinates [[attribute(1)]]; // Texture coordinate index 1.
};

struct VertexOut {
    float4 vertexCoordinate [[position]];
    float2 textureCoordinate;
};

struct ImageColorOut {
    float4 color;
    float2 textureCoordinate;
};

vertex VertexOut drawRectangle(const device VertexIn* vertexIn[[ buffer(0) ]],
    uint vertexIndex [[ vertex_id ]]) {
    VertexOut out;
    VertexIn v = vertexIn[vertexIndex];
    out.vertexCoordinate = float4(v.vertexCoordinates, 0.0, 1.0);
    out.textureCoordinate = v.textureCoordinates;
    return out;
}

static float3 depthColor(float depth) {
    float t = saturate(log(max(depth, NearDepth) / NearDepth) / log(FarDepth / NearDepth));
    float3 color = DepthColors[0];
    for (int i = 1; i < DepthColorCount; i++) {
        float position = saturate((t - DepthColorStops[i - 1]) / (DepthColorStops[i] - DepthColorStops[i - 1]));
        color = mix(color, DepthColors[i], position);
    }
    return color;
}

// Draws the depth map over the camera image. A depthOpacity of 0 shows only the camera, 1 only the depth.
fragment half4 cameraAndDepthFragment(VertexOut in [[stage_in]],
                            texture2d<float, access::sample> capturedImageTextureY [[ texture(kTextureIndexY) ]],
                            texture2d<float, access::sample> capturedImageTextureCbCr [[ texture(kTextureIndexCbCr) ]],
                            depth2d<float, access::sample> depthFrame [[ texture(kTextureIndexDepth) ]],
                            constant float &depthOpacity [[ buffer(0) ]]) {

    constexpr sampler colorSampler(address::clamp_to_edge, filter::linear);
    constexpr sampler depthSampler(address::clamp_to_edge, filter::bicubic);

    float4 ycbcr = float4(capturedImageTextureY.sample(colorSampler, in.textureCoordinate).r,
                          capturedImageTextureCbCr.sample(colorSampler, in.textureCoordinate).rg, 1.0);

    const float4x4 ycbcrToRGBTransform = float4x4(
        float4(+1.0000f, +1.0000f, +1.0000f, +0.0000f),
        float4(+0.0000f, -0.3441f, +1.7720f, +0.0000f),
        float4(+1.4020f, -0.7141f, +0.0000f, +0.0000f),
        float4(-0.7010f, +0.5291f, -0.8860f, +1.0000f)
    );
    float3 color = saturate((ycbcrToRGBTransform * ycbcr).rgb);

    if (depthOpacity > 0.0) {
        float depth = depthFrame.sample(depthSampler, in.textureCoordinate);
        color = mix(color, depthColor(depth), depthOpacity);
    }
    return half4(half3(color), 1.0);
}
