using System;
using System.IO;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace LumenRevitExporter
{
    /// <summary>
    /// PC-side hardware texture pre-baker producing byte-identical `.ltex` v1
    /// ETC2 / EAC mipmapped blobs consumed directly by Filament on Lumen Tablet.
    /// </summary>
    public static class LumenLtexEncoder
    {
        private static readonly int[][] Etc1Tables =
        {
            new[] { -8, -2, 2, 8 },
            new[] { -17, -5, 5, 17 },
            new[] { -29, -9, 9, 29 },
            new[] { -42, -13, 13, 42 },
            new[] { -60, -18, 18, 60 },
            new[] { -80, -24, 24, 80 },
            new[] { -106, -33, 33, 106 },
            new[] { -183, -47, 47, 183 },
        };

        private static readonly int[] SlotMsb = { 1, 1, 0, 0 };
        private static readonly int[] SlotLsb = { 1, 0, 0, 1 };

        private static readonly int[][] EacModifiers =
        {
            new[] { -3, -6, -9, -15, 2, 5, 8, 14 },
            new[] { -3, -7, -10, -13, 2, 6, 9, 12 },
            new[] { -2, -5, -8, -13, 1, 4, 7, 12 },
            new[] { -2, -4, -6, -13, 1, 3, 5, 12 },
            new[] { -3, -6, -8, -12, 2, 5, 7, 11 },
            new[] { -3, -7, -9, -11, 2, 6, 8, 10 },
            new[] { -4, -7, -8, -11, 3, 6, 7, 10 },
            new[] { -3, -5, -8, -11, 2, 4, 7, 10 },
            new[] { -2, -6, -8, -10, 1, 5, 7, 9 },
            new[] { -2, -5, -8, -10, 1, 4, 7, 9 },
            new[] { -2, -4, -8, -10, 1, 3, 7, 9 },
            new[] { -2, -5, -7, -10, 1, 4, 6, 9 },
            new[] { -3, -4, -7, -10, 2, 3, 6, 9 },
            new[] { -1, -2, -3, -10, 0, 1, 2, 9 },
            new[] { -4, -6, -8, -9, 3, 5, 7, 8 },
            new[] { -3, -5, -7, -9, 2, 4, 6, 8 },
        };

        private static readonly int[] Vert0 = { 0, 1, 2, 3, 4, 5, 6, 7 };
        private static readonly int[] Vert1 = { 8, 9, 10, 11, 12, 13, 14, 15 };
        private static readonly int[] Horz0 = { 0, 1, 4, 5, 8, 9, 12, 13 };
        private static readonly int[] Horz1 = { 2, 3, 6, 7, 10, 11, 14, 15 };

        public static byte[] EncodeEncodedImageToLtex(
            byte[] encodedImageBytes,
            bool isSrgb,
            bool preserveAlpha,
            int maxDimension,
            out byte[]? microThumbPng,
            out int outWidth,
            out int outHeight)
        {
            byte[] rgba = DecodeToRgba(encodedImageBytes, maxDimension, out outWidth, out outHeight, out bool detectedAlpha, out microThumbPng);
            if (rgba.Length == 0 || outWidth <= 0 || outHeight <= 0)
            {
                return Array.Empty<byte>();
            }
            return EncodeRgbaToLtex(rgba, outWidth, outHeight, isSrgb, preserveAlpha && detectedAlpha);
        }

        public static byte[] EncodeRgbaToLtex(byte[] rgba, int width, int height, bool isSrgb, bool hasAlpha)
        {
            if (width <= 0 || height <= 0 || rgba.Length < width * height * 4)
            {
                return Array.Empty<byte>();
            }

            int mipCount = 1;
            {
                int mw = width, mh = height;
                while (mw > 1 || mh > 1)
                {
                    mw = Math.Max(1, mw >> 1);
                    mh = Math.Max(1, mh >> 1);
                    mipCount++;
                }
            }

            int blockBytes = hasAlpha ? 16 : 8;
            var levelSizes = new uint[mipCount];
            int totalCompressed = 0;
            {
                int mw = width, mh = height;
                for (int l = 0; l < mipCount; l++)
                {
                    int bx = (mw + 3) / 4;
                    int by = (mh + 3) / 4;
                    int sz = bx * by * blockBytes;
                    levelSizes[l] = (uint)sz;
                    totalCompressed += sz;
                    mw = Math.Max(1, mw >> 1);
                    mh = Math.Max(1, mh >> 1);
                }
            }

            using var ms = new MemoryStream(24 + mipCount * 4 + totalCompressed);
            using var bw = new BinaryWriter(ms);
            bw.Write((byte)'L'); bw.Write((byte)'T'); bw.Write((byte)'E'); bw.Write((byte)'X');
            bw.Write(1u);
            bw.Write((uint)width);
            bw.Write((uint)height);
            bw.Write((isSrgb ? 1u : 0u) | (hasAlpha ? 2u : 0u));
            bw.Write((uint)mipCount);
            for (int l = 0; l < mipCount; l++)
            {
                bw.Write(levelSizes[l]);
            }

            byte[] cur = rgba;
            int cw = width, ch = height;
            for (int l = 0; l < mipCount; l++)
            {
                byte[] levelBlocks = new byte[levelSizes[l]];
                CompressMipLevelEtc2(cur, cw, ch, hasAlpha, levelBlocks);
                bw.Write(levelBlocks);

                if (l + 1 < mipCount)
                {
                    int nw = Math.Max(1, cw >> 1);
                    int nh = Math.Max(1, ch >> 1);
                    cur = Downsample2x2Rgba(cur, cw, ch, nw, nh);
                    cw = nw;
                    ch = nh;
                }
            }

            bw.Flush();
            return ms.ToArray();
        }

        private static byte[] DecodeToRgba(
            byte[] encodedBytes,
            int maxDimension,
            out int width,
            out int height,
            out bool hasAlpha,
            out byte[]? microThumbPng)
        {
            width = 0;
            height = 0;
            hasAlpha = false;
            microThumbPng = null;

            try
            {
                using var ms = new MemoryStream(encodedBytes, writable: false);
                var decoder = BitmapDecoder.Create(ms, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
                if (decoder.Frames.Count == 0) return Array.Empty<byte>();
                BitmapSource frame = decoder.Frames[0];

                int curMax = Math.Max(frame.PixelWidth, frame.PixelHeight);
                if (curMax < 128)
                {
                    return Array.Empty<byte>();
                }

                if (curMax > maxDimension)
                {
                    double scale = (double)maxDimension / curMax;
                    frame = new TransformedBitmap(frame, new ScaleTransform(scale, scale));
                }

                var bgra = new FormatConvertedBitmap(frame, PixelFormats.Bgra32, null, 0);
                width = bgra.PixelWidth;
                height = bgra.PixelHeight;
                int stride = width * 4;
                byte[] pixels = new byte[height * stride];
                bgra.CopyPixels(pixels, stride, 0);

                byte[] rgba = new byte[pixels.Length];
                for (int i = 0; i < pixels.Length; i += 4)
                {
                    byte b = pixels[i];
                    byte g = pixels[i + 1];
                    byte r = pixels[i + 2];
                    byte a = pixels[i + 3];
                    if (a < 252) hasAlpha = true;
                    rgba[i] = r;
                    rgba[i + 1] = g;
                    rgba[i + 2] = b;
                    rgba[i + 3] = a;
                }

                // 16x16 placeholder PNG keeps GLB tiny while ResourceLoader loads initial shell cleanly
                double microScaleX = 16.0 / Math.Max(1, bgra.PixelWidth);
                double microScaleY = 16.0 / Math.Max(1, bgra.PixelHeight);
                var tiny = new TransformedBitmap(bgra, new ScaleTransform(microScaleX, microScaleY));
                var encoder = new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(tiny));
                using var outMs = new MemoryStream(512);
                encoder.Save(outMs);
                microThumbPng = outMs.ToArray();
                return rgba;
            }
            catch
            {
                return Array.Empty<byte>();
            }
        }

        private static byte[] Downsample2x2Rgba(byte[] src, int sw, int sh, int dw, int dh)
        {
            byte[] dst = new byte[dw * dh * 4];
            for (int y = 0; y < dh; y++)
            {
                int sy0 = Math.Min(sh - 1, y * 2);
                int sy1 = Math.Min(sh - 1, y * 2 + 1);
                for (int x = 0; x < dw; x++)
                {
                    int sx0 = Math.Min(sw - 1, x * 2);
                    int sx1 = Math.Min(sw - 1, x * 2 + 1);
                    int p00 = (sy0 * sw + sx0) * 4;
                    int p10 = (sy0 * sw + sx1) * 4;
                    int p01 = (sy1 * sw + sx0) * 4;
                    int p11 = (sy1 * sw + sx1) * 4;
                    int o = (y * dw + x) * 4;
                    for (int c = 0; c < 4; c++)
                    {
                        dst[o + c] = (byte)((src[p00 + c] + src[p10 + c] + src[p01 + c] + src[p11 + c] + 2) >> 2);
                    }
                }
            }
            return dst;
        }

        private static void CompressMipLevelEtc2(byte[] rgba, int w, int h, bool hasAlpha, byte[] outBlocks)
        {
            int bxCount = (w + 3) / 4;
            int byCount = (h + 3) / 4;
            int blockBytes = hasAlpha ? 16 : 8;

            System.Threading.Tasks.Parallel.For(0, byCount, by =>
            {
                Span<byte> blockColMajor = stackalloc byte[64];
                for (int bx = 0; bx < bxCount; bx++)
                {
                    for (int x = 0; x < 4; x++)
                    {
                        int px = Math.Min(w - 1, bx * 4 + x);
                        for (int y = 0; y < 4; y++)
                        {
                            int py = Math.Min(h - 1, by * 4 + y);
                            int src = (py * w + px) * 4;
                            int dst = (x * 4 + y) * 4;
                            blockColMajor[dst] = rgba[src];
                            blockColMajor[dst + 1] = rgba[src + 1];
                            blockColMajor[dst + 2] = rgba[src + 2];
                            blockColMajor[dst + 3] = rgba[src + 3];
                        }
                    }

                    int dstOffset = (by * bxCount + bx) * blockBytes;
                    if (hasAlpha)
                    {
                        EncodeEtc2EacAlphaBlock(blockColMajor, outBlocks, dstOffset);
                        EncodeEtc2RgbBlock(blockColMajor, outBlocks, dstOffset + 8);
                    }
                    else
                    {
                        EncodeEtc2RgbBlock(blockColMajor, outBlocks, dstOffset);
                    }
                }
            });
        }

        private static byte Clamp8(int v) => (byte)(v < 0 ? 0 : (v > 255 ? 255 : v));
        private static int Extend4To8(int v4) => (v4 << 4) | v4;
        private static int Extend5To8(int v5) => (v5 << 3) | (v5 >> 2);

        private static void FitSubBlock(
            ReadOnlySpan<byte> pixelsRgba,
            ReadOnlySpan<int> texelIndices,
            int br,
            int bg,
            int bb,
            Span<byte> bestSels,
            out uint bestErr,
            out int bestTable)
        {
            bestErr = uint.MaxValue;
            bestTable = 0;
            Span<int> candR = stackalloc int[4];
            Span<int> candG = stackalloc int[4];
            Span<int> candB = stackalloc int[4];
            Span<byte> sels = stackalloc byte[8];

            for (int t = 0; t < 8; t++)
            {
                int[] mod = Etc1Tables[t];
                for (int s = 0; s < 4; s++)
                {
                    candR[s] = Clamp8(br + mod[s]);
                    candG[s] = Clamp8(bg + mod[s]);
                    candB[s] = Clamp8(bb + mod[s]);
                }

                uint totalErr = 0;
                for (int k = 0; k < 8; k++)
                {
                    int p = texelIndices[k] * 4;
                    int pr = pixelsRgba[p];
                    int pg = pixelsRgba[p + 1];
                    int pb = pixelsRgba[p + 2];

                    uint minE = uint.MaxValue;
                    byte bestS = 2;
                    for (int s = 0; s < 4; s++)
                    {
                        int dr = pr - candR[s];
                        int dg = pg - candG[s];
                        int db = pb - candB[s];
                        uint e = (uint)(dr * dr + dg * dg + db * db);
                        if (e < minE)
                        {
                            minE = e;
                            bestS = (byte)s;
                        }
                    }
                    sels[k] = bestS;
                    totalErr += minE;
                    if (totalErr >= bestErr) break;
                }

                if (totalErr < bestErr)
                {
                    bestErr = totalErr;
                    bestTable = t;
                    sels.CopyTo(bestSels);
                }
            }
        }

        private static void EncodeEtc2RgbBlock(ReadOnlySpan<byte> blockColMajorRgba, byte[] outBuf, int offset)
        {
            uint bestTotalErr = uint.MaxValue;
            int bestFlip = 0, bestDiff = 0;
            int bestR1 = 0, bestG1 = 0, bestB1 = 0;
            int bestR2 = 0, bestG2 = 0, bestB2 = 0;
            int bestT0 = 0, bestT1 = 0;
            Span<byte> bestS0 = stackalloc byte[8];
            Span<byte> bestS1 = stackalloc byte[8];
            Span<byte> tmpS0 = stackalloc byte[8];
            Span<byte> tmpS1 = stackalloc byte[8];

            for (int flip = 0; flip <= 1; flip++)
            {
                ReadOnlySpan<int> idx0 = flip == 0 ? Vert0 : Horz0;
                ReadOnlySpan<int> idx1 = flip == 0 ? Vert1 : Horz1;

                int sumR0 = 0, sumG0 = 0, sumB0 = 0;
                int sumR1 = 0, sumG1 = 0, sumB1 = 0;
                for (int k = 0; k < 8; k++)
                {
                    int p0 = idx0[k] * 4;
                    int p1 = idx1[k] * 4;
                    sumR0 += blockColMajorRgba[p0]; sumG0 += blockColMajorRgba[p0 + 1]; sumB0 += blockColMajorRgba[p0 + 2];
                    sumR1 += blockColMajorRgba[p1]; sumG1 += blockColMajorRgba[p1 + 1]; sumB1 += blockColMajorRgba[p1 + 2];
                }
                int avgR0 = (sumR0 + 4) >> 3, avgG0 = (sumG0 + 4) >> 3, avgB0 = (sumB0 + 4) >> 3;
                int avgR1 = (sumR1 + 4) >> 3, avgG1 = (sumG1 + 4) >> 3, avgB1 = (sumB1 + 4) >> 3;

                int r5 = Math.Clamp((avgR0 * 31 + 127) / 255, 0, 31);
                int g5 = Math.Clamp((avgG0 * 31 + 127) / 255, 0, 31);
                int b5 = Math.Clamp((avgB0 * 31 + 127) / 255, 0, 31);
                int dr = Math.Clamp((avgR1 * 31 + 127) / 255, 0, 31) - r5;
                int dg = Math.Clamp((avgG1 * 31 + 127) / 255, 0, 31) - g5;
                int db = Math.Clamp((avgB1 * 31 + 127) / 255, 0, 31) - b5;
                if (dr >= -4 && dr <= 3 && dg >= -4 && dg <= 3 && db >= -4 && db <= 3)
                {
                    FitSubBlock(blockColMajorRgba, idx0, Extend5To8(r5), Extend5To8(g5), Extend5To8(b5), tmpS0, out uint e0, out int t0);
                    FitSubBlock(blockColMajorRgba, idx1, Extend5To8(r5 + dr), Extend5To8(g5 + dg), Extend5To8(b5 + db), tmpS1, out uint e1, out int t1);
                    if (e0 + e1 < bestTotalErr)
                    {
                        bestTotalErr = e0 + e1;
                        bestFlip = flip; bestDiff = 1;
                        bestR1 = r5; bestG1 = g5; bestB1 = b5;
                        bestR2 = dr; bestG2 = dg; bestB2 = db;
                        bestT0 = t0; bestT1 = t1;
                        tmpS0.CopyTo(bestS0);
                        tmpS1.CopyTo(bestS1);
                    }
                }

                int r4_0 = Math.Clamp((avgR0 * 15 + 127) / 255, 0, 15);
                int g4_0 = Math.Clamp((avgG0 * 15 + 127) / 255, 0, 15);
                int b4_0 = Math.Clamp((avgB0 * 15 + 127) / 255, 0, 15);
                int r4_1 = Math.Clamp((avgR1 * 15 + 127) / 255, 0, 15);
                int g4_1 = Math.Clamp((avgG1 * 15 + 127) / 255, 0, 15);
                int b4_1 = Math.Clamp((avgB1 * 15 + 127) / 255, 0, 15);
                FitSubBlock(blockColMajorRgba, idx0, Extend4To8(r4_0), Extend4To8(g4_0), Extend4To8(b4_0), tmpS0, out uint ie0, out int it0);
                FitSubBlock(blockColMajorRgba, idx1, Extend4To8(r4_1), Extend4To8(g4_1), Extend4To8(b4_1), tmpS1, out uint ie1, out int it1);
                if (ie0 + ie1 < bestTotalErr)
                {
                    bestTotalErr = ie0 + ie1;
                    bestFlip = flip; bestDiff = 0;
                    bestR1 = r4_0; bestG1 = g4_0; bestB1 = b4_0;
                    bestR2 = r4_1; bestG2 = g4_1; bestB2 = b4_1;
                    bestT0 = it0; bestT1 = it1;
                    tmpS0.CopyTo(bestS0);
                    tmpS1.CopyTo(bestS1);
                }
            }

            if (bestDiff != 0)
            {
                outBuf[offset + 0] = (byte)((bestR1 << 3) | (bestR2 & 0x7));
                outBuf[offset + 1] = (byte)((bestG1 << 3) | (bestG2 & 0x7));
                outBuf[offset + 2] = (byte)((bestB1 << 3) | (bestB2 & 0x7));
            }
            else
            {
                outBuf[offset + 0] = (byte)((bestR1 << 4) | (bestR2 & 0xF));
                outBuf[offset + 1] = (byte)((bestG1 << 4) | (bestG2 & 0xF));
                outBuf[offset + 2] = (byte)((bestB1 << 4) | (bestB2 & 0xF));
            }
            outBuf[offset + 3] = (byte)(((bestT0 & 0x7) << 5) | ((bestT1 & 0x7) << 2) | ((bestDiff & 0x1) << 1) | (bestFlip & 0x1));

            ushort msbWord = 0, lsbWord = 0;
            ReadOnlySpan<int> fIdx0 = bestFlip == 0 ? Vert0 : Horz0;
            ReadOnlySpan<int> fIdx1 = bestFlip == 0 ? Vert1 : Horz1;
            for (int k = 0; k < 8; k++)
            {
                int p0 = fIdx0[k]; int s0 = bestS0[k];
                if (SlotMsb[s0] != 0) msbWord |= (ushort)(1 << p0);
                if (SlotLsb[s0] != 0) lsbWord |= (ushort)(1 << p0);

                int p1 = fIdx1[k]; int s1 = bestS1[k];
                if (SlotMsb[s1] != 0) msbWord |= (ushort)(1 << p1);
                if (SlotLsb[s1] != 0) lsbWord |= (ushort)(1 << p1);
            }
            outBuf[offset + 4] = (byte)(msbWord >> 8);
            outBuf[offset + 5] = (byte)(msbWord & 0xFF);
            outBuf[offset + 6] = (byte)(lsbWord >> 8);
            outBuf[offset + 7] = (byte)(lsbWord & 0xFF);
        }

        private static void EncodeEtc2EacAlphaBlock(ReadOnlySpan<byte> blockColMajorRgba, byte[] outBuf, int offset)
        {
            int minA = 255, maxA = 0;
            for (int i = 0; i < 16; i++)
            {
                int a = blockColMajorRgba[i * 4 + 3];
                if (a < minA) minA = a;
                if (a > maxA) maxA = a;
            }
            if (minA == maxA)
            {
                outBuf[offset + 0] = (byte)minA;
                outBuf[offset + 1] = 0;
                Array.Clear(outBuf, offset + 2, 6);
                return;
            }

            int baseVal = (minA + maxA) >> 1;
            int halfSpan = Math.Max(1, (maxA - minA + 1) >> 1);
            int bestTable = 0, bestMult = 1;
            uint bestErr = uint.MaxValue;
            Span<byte> bestIdx = stackalloc byte[16];
            Span<byte> curIdx = stackalloc byte[16];
            Span<int> lut = stackalloc int[8];

            int[] tables = { 0, 2, 4, 8, 13, 14 };
            foreach (int t in tables)
            {
                int maxMod = Math.Max(-EacModifiers[t][3], EacModifiers[t][7]);
                int multApprox = Math.Clamp((halfSpan + maxMod / 2) / maxMod, 1, 15);
                for (int dm = -1; dm <= 1; dm++)
                {
                    int mult = Math.Clamp(multApprox + dm, 1, 15);
                    for (int s = 0; s < 8; s++) lut[s] = Clamp8(baseVal + EacModifiers[t][s] * mult);

                    uint err = 0;
                    for (int i = 0; i < 16; i++)
                    {
                        int a = blockColMajorRgba[i * 4 + 3];
                        uint minE = uint.MaxValue;
                        byte b = 0;
                        for (int s = 0; s < 8; s++)
                        {
                            int d = a - lut[s];
                            uint e = (uint)(d * d);
                            if (e < minE)
                            {
                                minE = e;
                                b = (byte)s;
                            }
                        }
                        curIdx[i] = b;
                        err += minE;
                        if (err >= bestErr) break;
                    }
                    if (err < bestErr)
                    {
                        bestErr = err;
                        bestTable = t;
                        bestMult = mult;
                        curIdx.CopyTo(bestIdx);
                    }
                }
            }

            outBuf[offset + 0] = (byte)baseVal;
            outBuf[offset + 1] = (byte)(((bestMult & 0xF) << 4) | (bestTable & 0xF));
            ulong bits = 0;
            for (int i = 0; i < 16; i++)
            {
                bits = (bits << 3) | (bestIdx[i] & 0x7UL);
            }
            for (int b = 0; b < 6; b++)
            {
                outBuf[offset + 2 + b] = (byte)((bits >> (40 - b * 8)) & 0xFFUL);
            }
        }

        public static string ComputeLtexFileName(byte[] rawBytes, bool isSrgb, bool preserveAlpha, int maxDim)
        {
            using var sha = SHA1.Create();
            byte[] hash = sha.ComputeHash(rawBytes);
            string hex = Convert.ToHexString(hash).ToLowerInvariant()[..16];
            return $"{hex}_{maxDim}_{(isSrgb ? 's' : 'l')}{(preserveAlpha ? 'a' : 'o')}.ltex";
        }
    }
}
