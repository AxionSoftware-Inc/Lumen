#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

/**
 * Shared internal C++ optimization entrypoints inside `liblumen_meshopt.so`
 * called directly (zero JNI heap copy) by `lumen_ooc.cpp` and JNI bridges.
 */
std::vector<uint8_t> lumenNativeDecimatePacket(
    const float* posPtr,
    const float* normPtr,
    const float* uvPtr,
    const uint8_t* colPtr,
    const int32_t* idxPtr,
    int32_t V,
    int32_t I,
    float targetRatio,
    float maxErrorMeters,
    float minIslandMeters);

std::vector<uint8_t> lumenNativeResolveZFightingPacket(
    const uint8_t* ptr,
    size_t len);

void lumenNativeOptimizeVertexCache(
    int32_t* indices,
    int32_t vertexCount,
    int32_t indexCount);
