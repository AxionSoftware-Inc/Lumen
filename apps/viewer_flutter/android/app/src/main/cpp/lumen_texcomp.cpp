#include <jni.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace {

constexpr int kEtc1Tables[8][4] = {
    {-8, -2, 2, 8},
    {-17, -5, 5, 17},
    {-29, -9, 9, 29},
    {-42, -13, 13, 42},
    {-60, -18, 18, 60},
    {-80, -24, 24, 80},
    {-106, -33, 33, 106},
    {-183, -47, 47, 183},
};

// Mapping from modifier slot (0..3 -> {-large, -small, +small, +large}) to ETC1 (msb, lsb) bits:
// slot 0 (-large) -> msb=1, lsb=1
// slot 1 (-small) -> msb=1, lsb=0
// slot 2 (+small) -> msb=0, lsb=0
// slot 3 (+large) -> msb=0, lsb=1
constexpr int kSlotMsb[4] = {1, 1, 0, 0};
constexpr int kSlotLsb[4] = {1, 0, 0, 1};

constexpr int kEacModifiers[16][8] = {
    {-3, -6, -9, -15, 2, 5, 8, 14},
    {-3, -7, -10, -13, 2, 6, 9, 12},
    {-2, -5, -8, -13, 1, 4, 7, 12},
    {-2, -4, -6, -13, 1, 3, 5, 12},
    {-3, -6, -8, -12, 2, 5, 7, 11},
    {-3, -7, -9, -11, 2, 6, 8, 10},
    {-4, -7, -8, -11, 3, 6, 7, 10},
    {-3, -5, -8, -11, 2, 4, 7, 10},
    {-2, -6, -8, -10, 1, 5, 7, 9},
    {-2, -5, -8, -10, 1, 4, 7, 9},
    {-2, -4, -8, -10, 1, 3, 7, 9},
    {-2, -5, -7, -10, 1, 4, 6, 9},
    {-3, -4, -7, -10, 2, 3, 6, 9},
    {-1, -2, -3, -10, 0, 1, 2, 9},
    {-4, -6, -8, -9, 3, 5, 7, 8},
    {-3, -5, -7, -9, 2, 4, 6, 8},
};

inline uint8_t clamp8(int v) {
  return static_cast<uint8_t>(v < 0 ? 0 : (v > 255 ? 255 : v));
}

inline int extend4To8(int v4) { return (v4 << 4) | v4; }
inline int extend5To8(int v5) { return (v5 << 3) | (v5 >> 2); }

struct SubBlockFit {
  uint32_t err;
  int tableIdx;
  uint8_t selectors[8];
};

static SubBlockFit fitSubBlock(
    const uint8_t* pixelsRgba,  // 16 texels in column-major order (x*4+y)*4
    const int* texelIndices,    // 8 texel indices into column-major block
    int br, int bg, int bb) {
  SubBlockFit best{};
  best.err = 0xFFFFFFFFu;
  best.tableIdx = 0;

  for (int t = 0; t < 8; ++t) {
    uint32_t totalErr = 0;
    uint8_t sels[8];
    const int* mod = kEtc1Tables[t];

    int candR[4], candG[4], candB[4];
    for (int s = 0; s < 4; ++s) {
      candR[s] = clamp8(br + mod[s]);
      candG[s] = clamp8(bg + mod[s]);
      candB[s] = clamp8(bb + mod[s]);
    }

    for (int k = 0; k < 8; ++k) {
      const int p = texelIndices[k] * 4;
      const int pr = pixelsRgba[p];
      const int pg = pixelsRgba[p + 1];
      const int pb = pixelsRgba[p + 2];

      uint32_t minE = 0xFFFFFFFFu;
      uint8_t bestS = 2;
      for (int s = 0; s < 4; ++s) {
        const int dr = pr - candR[s];
        const int dg = pg - candG[s];
        const int db = pb - candB[s];
        const uint32_t e = static_cast<uint32_t>(dr * dr + dg * dg + db * db);
        if (e < minE) {
          minE = e;
          bestS = static_cast<uint8_t>(s);
        }
      }
      sels[k] = bestS;
      totalErr += minE;
      if (totalErr >= best.err) break;
    }

    if (totalErr < best.err) {
      best.err = totalErr;
      best.tableIdx = t;
      std::memcpy(best.selectors, sels, 8);
    }
  }
  return best;
}

static void encodeEtc2RgbBlock(const uint8_t* blockColMajorRgba, uint8_t* out8) {
  // Subblock index lists in column-major order (i = x*4 + y):
  // flip = 0 (2x4 vertical): left x in 0..1 (0..7), right x in 2..3 (8..15)
  static constexpr int kVert0[8] = {0, 1, 2, 3, 4, 5, 6, 7};
  static constexpr int kVert1[8] = {8, 9, 10, 11, 12, 13, 14, 15};
  // flip = 1 (4x2 horizontal): top y in 0..1, bottom y in 2..3
  static constexpr int kHorz0[8] = {0, 1, 4, 5, 8, 9, 12, 13};
  static constexpr int kHorz1[8] = {2, 3, 6, 7, 10, 11, 14, 15};

  uint32_t bestTotalErr = 0xFFFFFFFFu;
  int bestFlip = 0;
  int bestDiff = 0;
  int bestR1 = 0, bestG1 = 0, bestB1 = 0;
  int bestR2 = 0, bestG2 = 0, bestB2 = 0;
  SubBlockFit bestF0{}, bestF1{};

  for (int flip = 0; flip <= 1; ++flip) {
    const int* idx0 = (flip == 0) ? kVert0 : kHorz0;
    const int* idx1 = (flip == 0) ? kVert1 : kHorz1;

    int sumR0 = 0, sumG0 = 0, sumB0 = 0;
    int sumR1 = 0, sumG1 = 0, sumB1 = 0;
    for (int k = 0; k < 8; ++k) {
      const int p0 = idx0[k] * 4;
      const int p1 = idx1[k] * 4;
      sumR0 += blockColMajorRgba[p0];
      sumG0 += blockColMajorRgba[p0 + 1];
      sumB0 += blockColMajorRgba[p0 + 2];
      sumR1 += blockColMajorRgba[p1];
      sumG1 += blockColMajorRgba[p1 + 1];
      sumB1 += blockColMajorRgba[p1 + 2];
    }
    const int avgR0 = (sumR0 + 4) >> 3;
    const int avgG0 = (sumG0 + 4) >> 3;
    const int avgB0 = (sumB0 + 4) >> 3;
    const int avgR1 = (sumR1 + 4) >> 3;
    const int avgG1 = (sumG1 + 4) >> 3;
    const int avgB1 = (sumB1 + 4) >> 3;

    // Try Differential mode (5:5:5 + signed 3-bit delta [-4..3], guaranteed no overflow in ETC2).
    {
      const int r5 = std::clamp((avgR0 * 31 + 127) / 255, 0, 31);
      const int g5 = std::clamp((avgG0 * 31 + 127) / 255, 0, 31);
      const int b5 = std::clamp((avgB0 * 31 + 127) / 255, 0, 31);
      const int r5_1 = std::clamp((avgR1 * 31 + 127) / 255, 0, 31);
      const int g5_1 = std::clamp((avgG1 * 31 + 127) / 255, 0, 31);
      const int b5_1 = std::clamp((avgB1 * 31 + 127) / 255, 0, 31);
      const int dr = r5_1 - r5;
      const int dg = g5_1 - g5;
      const int db = b5_1 - b5;
      if (dr >= -4 && dr <= 3 && dg >= -4 && dg <= 3 && db >= -4 && db <= 3) {
        const SubBlockFit f0 = fitSubBlock(
            blockColMajorRgba, idx0, extend5To8(r5), extend5To8(g5), extend5To8(b5));
        const SubBlockFit f1 = fitSubBlock(
            blockColMajorRgba, idx1, extend5To8(r5 + dr), extend5To8(g5 + dg), extend5To8(b5 + db));
        const uint32_t err = f0.err + f1.err;
        if (err < bestTotalErr) {
          bestTotalErr = err;
          bestFlip = flip;
          bestDiff = 1;
          bestR1 = r5; bestG1 = g5; bestB1 = b5;
          bestR2 = dr; bestG2 = dg; bestB2 = db;
          bestF0 = f0;
          bestF1 = f1;
        }
      }
    }

    // Try Individual mode (4:4:4 + 4:4:4) for sharp color boundaries.
    {
      const int r4_0 = std::clamp((avgR0 * 15 + 127) / 255, 0, 15);
      const int g4_0 = std::clamp((avgG0 * 15 + 127) / 255, 0, 15);
      const int b4_0 = std::clamp((avgB0 * 15 + 127) / 255, 0, 15);
      const int r4_1 = std::clamp((avgR1 * 15 + 127) / 255, 0, 15);
      const int g4_1 = std::clamp((avgG1 * 15 + 127) / 255, 0, 15);
      const int b4_1 = std::clamp((avgB1 * 15 + 127) / 255, 0, 15);
      const SubBlockFit f0 = fitSubBlock(
          blockColMajorRgba, idx0, extend4To8(r4_0), extend4To8(g4_0), extend4To8(b4_0));
      const SubBlockFit f1 = fitSubBlock(
          blockColMajorRgba, idx1, extend4To8(r4_1), extend4To8(g4_1), extend4To8(b4_1));
      const uint32_t err = f0.err + f1.err;
      if (err < bestTotalErr) {
        bestTotalErr = err;
        bestFlip = flip;
        bestDiff = 0;
        bestR1 = r4_0; bestG1 = g4_0; bestB1 = b4_0;
        bestR2 = r4_1; bestG2 = g4_1; bestB2 = b4_1;
        bestF0 = f0;
        bestF1 = f1;
      }
    }
  }

  if (bestDiff) {
    out8[0] = static_cast<uint8_t>((bestR1 << 3) | (bestR2 & 0x7));
    out8[1] = static_cast<uint8_t>((bestG1 << 3) | (bestG2 & 0x7));
    out8[2] = static_cast<uint8_t>((bestB1 << 3) | (bestB2 & 0x7));
  } else {
    out8[0] = static_cast<uint8_t>((bestR1 << 4) | (bestR2 & 0xF));
    out8[1] = static_cast<uint8_t>((bestG1 << 4) | (bestG2 & 0xF));
    out8[2] = static_cast<uint8_t>((bestB1 << 4) | (bestB2 & 0xF));
  }
  out8[3] = static_cast<uint8_t>(
      ((bestF0.tableIdx & 0x7) << 5) |
      ((bestF1.tableIdx & 0x7) << 2) |
      ((bestDiff & 0x1) << 1) |
      (bestFlip & 0x1));

  uint16_t msbWord = 0;
  uint16_t lsbWord = 0;
  const int* idx0 = (bestFlip == 0) ? kVert0 : kHorz0;
  const int* idx1 = (bestFlip == 0) ? kVert1 : kHorz1;
  for (int k = 0; k < 8; ++k) {
    const int p0 = idx0[k];
    const int s0 = bestF0.selectors[k];
    if (kSlotMsb[s0]) msbWord |= static_cast<uint16_t>(1u << p0);
    if (kSlotLsb[s0]) lsbWord |= static_cast<uint16_t>(1u << p0);

    const int p1 = idx1[k];
    const int s1 = bestF1.selectors[k];
    if (kSlotMsb[s1]) msbWord |= static_cast<uint16_t>(1u << p1);
    if (kSlotLsb[s1]) lsbWord |= static_cast<uint16_t>(1u << p1);
  }
  out8[4] = static_cast<uint8_t>(msbWord >> 8);
  out8[5] = static_cast<uint8_t>(msbWord & 0xFF);
  out8[6] = static_cast<uint8_t>(lsbWord >> 8);
  out8[7] = static_cast<uint8_t>(lsbWord & 0xFF);
}

static void encodeEtc2EacAlphaBlock(const uint8_t* blockColMajorRgba, uint8_t* out8) {
  int minA = 255, maxA = 0;
  for (int i = 0; i < 16; ++i) {
    const int a = blockColMajorRgba[i * 4 + 3];
    if (a < minA) minA = a;
    if (a > maxA) maxA = a;
  }
  if (minA == maxA) {
    out8[0] = static_cast<uint8_t>(minA);
    out8[1] = 0x0D;  // multiplier 0, table 13 (selector 4 -> modifier 0)
    // All 16 3-bit selectors = 4 (0b100) => 0x92, 0x49, 0x24 repeating.
    out8[2] = 0x92;
    out8[3] = 0x49;
    out8[4] = 0x24;
    out8[5] = 0x92;
    out8[6] = 0x49;
    out8[7] = 0x24;
    return;
  }

  const int base = (minA + maxA) >> 1;
  const int halfSpan = std::max(1, (maxA - minA + 1) >> 1);
  // Pick table 13 ({-1,-2,-3,-10, 0,1,2,9}) or table 0 ({-3,-6,-9,-15, 2,5,8,14})
  int bestTable = 0;
  int bestMult = 1;
  uint32_t bestErr = 0xFFFFFFFFu;
  uint8_t bestIdx[16]{};

  for (int t = 0; t < 16; ++t) {
    // Only test symmetric-friendly full range tables for speed (0, 2, 4, 8, 13, 14)
    if (t != 0 && t != 2 && t != 4 && t != 8 && t != 13 && t != 14) continue;
    const int maxMod = std::max(-kEacModifiers[t][3], kEacModifiers[t][7]);
    const int multApprox = std::clamp((halfSpan + maxMod / 2) / maxMod, 1, 15);
    for (int dm = -1; dm <= 1; ++dm) {
      const int mult = std::clamp(multApprox + dm, 1, 15);
      int lut[8];
      for (int s = 0; s < 8; ++s) lut[s] = clamp8(base + kEacModifiers[t][s] * mult);

      uint32_t err = 0;
      uint8_t curIdx[16];
      for (int i = 0; i < 16; ++i) {
        const int a = blockColMajorRgba[i * 4 + 3];
        uint32_t minE = 0xFFFFFFFFu;
        uint8_t b = 0;
        for (int s = 0; s < 8; ++s) {
          const int d = a - lut[s];
          const uint32_t e = static_cast<uint32_t>(d * d);
          if (e < minE) {
            minE = e;
            b = static_cast<uint8_t>(s);
          }
        }
        curIdx[i] = b;
        err += minE;
        if (err >= bestErr) break;
      }
      if (err < bestErr) {
        bestErr = err;
        bestTable = t;
        bestMult = mult;
        std::memcpy(bestIdx, curIdx, 16);
      }
    }
  }

  out8[0] = static_cast<uint8_t>(base);
  out8[1] = static_cast<uint8_t>(((bestMult & 0xF) << 4) | (bestTable & 0xF));
  uint64_t bits = 0;
  for (int i = 0; i < 16; ++i) {
    bits = (bits << 3) | (bestIdx[i] & 0x7u);
  }
  for (int b = 0; b < 6; ++b) {
    out8[2 + b] = static_cast<uint8_t>((bits >> (40 - b * 8)) & 0xFFu);
  }
}

static void compressMipLevelEtc2(
    const uint8_t* rgba, int w, int h, bool hasAlpha, uint8_t* outBlocks) {
  const int bxCount = (w + 3) / 4;
  const int byCount = (h + 3) / 4;
  const int blockBytes = hasAlpha ? 16 : 8;
  uint8_t blockColMajor[16 * 4];

  for (int by = 0; by < byCount; ++by) {
    for (int bx = 0; bx < bxCount; ++bx) {
      for (int x = 0; x < 4; ++x) {
        const int px = std::min(w - 1, bx * 4 + x);
        for (int y = 0; y < 4; ++y) {
          const int py = std::min(h - 1, by * 4 + y);
          const int src = (py * w + px) * 4;
          const int dst = (x * 4 + y) * 4;
          blockColMajor[dst] = rgba[src];
          blockColMajor[dst + 1] = rgba[src + 1];
          blockColMajor[dst + 2] = rgba[src + 2];
          blockColMajor[dst + 3] = rgba[src + 3];
        }
      }
      uint8_t* dstPtr = outBlocks + (by * bxCount + bx) * blockBytes;
      if (hasAlpha) {
        encodeEtc2EacAlphaBlock(blockColMajor, dstPtr);
        encodeEtc2RgbBlock(blockColMajor, dstPtr + 8);
      } else {
        encodeEtc2RgbBlock(blockColMajor, dstPtr);
      }
    }
  }
}

static const float* getSrgbToLinLut() {
  static float lut[256];
  static bool init = false;
  if (!init) {
    for (int i = 0; i < 256; ++i) {
      float u = static_cast<float>(i) / 255.0f;
      lut[i] = (u <= 0.04045f) ? (u / 12.92f) : std::pow((u + 0.055f) / 1.055f, 2.4f);
    }
    init = true;
  }
  return lut;
}

static inline uint8_t linearToSrgbByte(float lin) {
  if (!(lin > 0.0f)) return 0;
  if (lin >= 1.0f) return 255;
  float s = (lin <= 0.0031308f) ? (lin * 12.92f) : (1.055f * std::pow(lin, 1.0f / 2.4f) - 0.055f);
  int v = static_cast<int>(std::lround(s * 255.0f));
  return clamp8(v);
}

static void downsample2x2Rgba(
    const uint8_t* src, int sw, int sh, uint8_t* dst, int dw, int dh,
    bool isSrgb, bool hasAlpha) {
  const float* srgbLut = isSrgb ? getSrgbToLinLut() : nullptr;
  for (int y = 0; y < dh; ++y) {
    const int sy0 = std::min(sh - 1, y * 2);
    const int sy1 = std::min(sh - 1, y * 2 + 1);
    for (int x = 0; x < dw; ++x) {
      const int sx0 = std::min(sw - 1, x * 2);
      const int sx1 = std::min(sw - 1, x * 2 + 1);
      const uint8_t* p[4] = {
          src + (sy0 * sw + sx0) * 4,
          src + (sy0 * sw + sx1) * 4,
          src + (sy1 * sw + sx0) * 4,
          src + (sy1 * sw + sx1) * 4,
      };
      uint8_t* out = dst + (y * dw + x) * 4;
      const int aSum = p[0][3] + p[1][3] + p[2][3] + p[3][3];
      out[3] = static_cast<uint8_t>((aSum + 2) >> 2);

      if (hasAlpha && aSum > 0) {
        const float invW = 1.0f / static_cast<float>(aSum);
        for (int c = 0; c < 3; ++c) {
          float acc = 0.0f;
          for (int k = 0; k < 4; ++k) {
            const float v = srgbLut ? srgbLut[p[k][c]] : (static_cast<float>(p[k][c]) / 255.0f);
            acc += v * static_cast<float>(p[k][3]);
          }
          const float avg = acc * invW;
          out[c] = isSrgb ? linearToSrgbByte(avg) : clamp8(static_cast<int>(std::lround(avg * 255.0f)));
        }
      } else if (isSrgb) {
        for (int c = 0; c < 3; ++c) {
          const float avg = (srgbLut[p[0][c]] + srgbLut[p[1][c]] + srgbLut[p[2][c]] + srgbLut[p[3][c]]) * 0.25f;
          out[c] = linearToSrgbByte(avg);
        }
      } else {
        for (int c = 0; c < 3; ++c) {
          out[c] = static_cast<uint8_t>((p[0][c] + p[1][c] + p[2][c] + p[3][c] + 2) >> 2);
        }
      }
    }
  }
}

inline void writeU32(std::vector<uint8_t>& buf, uint32_t v) {
  buf.push_back(static_cast<uint8_t>(v & 0xFF));
  buf.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
  buf.push_back(static_cast<uint8_t>((v >> 16) & 0xFF));
  buf.push_back(static_cast<uint8_t>((v >> 24) & 0xFF));
}

}  // namespace

extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_example_viewer_1flutter_renderer_materials_LumenTexCompressor_nativeEncodeEtc2Ltex(
    JNIEnv* env,
    jobject /* thiz */,
    jbyteArray rgbaArray,
    jint width,
    jint height,
    jboolean isSrgb,
    jboolean hasAlpha) {
  if (width <= 0 || height <= 0 || rgbaArray == nullptr) return nullptr;
  const jsize len = env->GetArrayLength(rgbaArray);
  if (len < width * height * 4) return nullptr;

  std::vector<uint8_t> cur(static_cast<size_t>(width) * static_cast<size_t>(height) * 4);
  env->GetByteArrayRegion(rgbaArray, 0, width * height * 4, reinterpret_cast<jbyte*>(cur.data()));

  // Compute mip count down to 1x1
  int mipCount = 1;
  {
    int mw = width, mh = height;
    while (mw > 1 || mh > 1) {
      mw = std::max(1, mw >> 1);
      mh = std::max(1, mh >> 1);
      mipCount++;
    }
  }

  const int blockBytes = hasAlpha ? 16 : 8;
  size_t totalCompressed = 0;
  std::vector<uint32_t> levelSizes(mipCount);
  {
    int mw = width, mh = height;
    for (int l = 0; l < mipCount; ++l) {
      const uint32_t bx = static_cast<uint32_t>((mw + 3) / 4);
      const uint32_t by = static_cast<uint32_t>((mh + 3) / 4);
      levelSizes[l] = bx * by * static_cast<uint32_t>(blockBytes);
      totalCompressed += levelSizes[l];
      mw = std::max(1, mw >> 1);
      mh = std::max(1, mh >> 1);
    }
  }

  // LTEX v1 header: magic("LTEX"), version(1), width, height, flags(bit0=srgb, bit1=alpha), mipCount, [levelSizes...]
  std::vector<uint8_t> out;
  out.reserve(24 + mipCount * 4 + totalCompressed);
  out.push_back('L'); out.push_back('T'); out.push_back('E'); out.push_back('X');
  writeU32(out, 1u);
  writeU32(out, static_cast<uint32_t>(width));
  writeU32(out, static_cast<uint32_t>(height));
  writeU32(out, (isSrgb ? 1u : 0u) | (hasAlpha ? 2u : 0u));
  writeU32(out, static_cast<uint32_t>(mipCount));
  for (uint32_t sz : levelSizes) writeU32(out, sz);

  std::vector<uint8_t> next;
  int mw = width, mh = height;
  for (int l = 0; l < mipCount; ++l) {
    const size_t offset = out.size();
    out.resize(offset + levelSizes[l]);
    compressMipLevelEtc2(cur.data(), mw, mh, hasAlpha, out.data() + offset);
    if (l + 1 < mipCount) {
      const int nw = std::max(1, mw >> 1);
      const int nh = std::max(1, mh >> 1);
      next.resize(static_cast<size_t>(nw) * static_cast<size_t>(nh) * 4);
      downsample2x2Rgba(cur.data(), mw, mh, next.data(), nw, nh, isSrgb, hasAlpha);
      cur.swap(next);
      mw = nw;
      mh = nh;
    }
  }

  jbyteArray result = env->NewByteArray(static_cast<jsize>(out.size()));
  if (result == nullptr) return nullptr;
  env->SetByteArrayRegion(result, 0, static_cast<jsize>(out.size()), reinterpret_cast<const jbyte*>(out.data()));
  return result;
}
