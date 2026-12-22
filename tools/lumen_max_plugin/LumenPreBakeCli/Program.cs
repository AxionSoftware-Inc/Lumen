using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using LumenRevitExporter;

namespace LumenPreBakeCli
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            try
            {
                if (args.Length < 2)
                {
                    Console.Error.WriteLine("Usage: LumenPreBakeCli <input.glb> <output.lumenpkg|output.glb> [--max-tex 1024] [--no-stream] [--no-etc2] [--interior]");
                    return 2;
                }

                string inputPath = Path.GetFullPath(args[0]);
                string outputPath = Path.GetFullPath(args[1]);
                if (!File.Exists(inputPath))
                {
                    Console.Error.WriteLine($"Input GLB not found: {inputPath}");
                    return 3;
                }

                int maxTex = 1024;
                bool enableStream = true;
                bool enableEtc2 = true;
                bool isExterior = true;

                for (int i = 2; i < args.Length; i++)
                {
                    switch (args[i])
                    {
                        case "--max-tex":
                            if (i + 1 < args.Length && int.TryParse(args[++i], out int parsed))
                            {
                                maxTex = Math.Clamp(parsed, 256, 4096);
                            }
                            break;
                        case "--no-stream":
                            enableStream = false;
                            break;
                        case "--no-etc2":
                            enableEtc2 = false;
                            break;
                        case "--interior":
                            isExterior = false;
                            break;
                    }
                }

                byte[] rawGlb = File.ReadAllBytes(inputPath);

                // Step 1: Convert any textures flagged in `extras.lumenBumpImages` from grayscale
                // height/bump maps into tileable OpenGL Y-up tangent-space normal maps (matching Revit).
                rawGlb = ConvertFlaggedBumpMapsToNormals(rawGlb, Math.Min(maxTex, 1024), out int convertedNormals);
                if (convertedNormals > 0)
                {
                    Console.WriteLine($"[LumenPreBakeCli] Converted {convertedNormals} bump map(s) to tangent-space normal maps.");
                }

                string? outDir = Path.GetDirectoryName(outputPath);
                if (!string.IsNullOrEmpty(outDir))
                {
                    Directory.CreateDirectory(outDir);
                }

                if (outputPath.EndsWith(".lumenpkg", StringComparison.OrdinalIgnoreCase))
                {
                    var result = LumenPreBakeEngine.BakeGlbToPackage(
                        rawGlb,
                        outputPath,
                        new LumenPreBakeOptions
                        {
                            IsExterior = isExterior,
                            MaxTextureDimension = maxTex,
                            EnableStreamingSplit = enableStream,
                            CompressTexturesToEtc2 = enableEtc2,
                        });
                    var summary = new
                    {
                        ok = true,
                        mode = "lumenpkg",
                        output = result.PackagePath,
                        sizeBytes = result.PackageSizeBytes,
                        shellBytes = result.ShellSizeBytes,
                        srcTris = result.SourceTriangles,
                        shellTris = result.ShellTriangles,
                        hlodSectors = result.HlodSectors,
                        interiorChunks = result.InteriorChunks,
                        ltexCount = result.LtexCount,
                        normalsConverted = convertedNormals,
                        elapsedMs = result.ElapsedMs,
                    };
                    Console.WriteLine("LUMEN_RESULT=" + JsonSerializer.Serialize(summary));
                }
                else
                {
                    File.WriteAllBytes(outputPath, rawGlb);
                    var summary = new
                    {
                        ok = true,
                        mode = "glb",
                        output = outputPath,
                        sizeBytes = rawGlb.LongLength,
                        normalsConverted = convertedNormals,
                    };
                    Console.WriteLine("LUMEN_RESULT=" + JsonSerializer.Serialize(summary));
                }

                return 0;
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine($"[LumenPreBakeCli] ERROR: {ex}");
                return 1;
            }
        }

        private static byte[] ConvertFlaggedBumpMapsToNormals(byte[] glbBytes, int maxNormalDim, out int convertedCount)
        {
            convertedCount = 0;
            if (glbBytes.Length < 28) return glbBytes;

            var parsed = LumenGeometryOptimizer.ParseGlb(glbBytes);
            var root = parsed.Root;
            var bumpArr = root["extras"]?["lumenBumpImages"]?.AsArray();
            if (bumpArr == null || bumpArr.Count == 0) return glbBytes;

            var images = root["images"]?.AsArray();
            var bvs = root["bufferViews"]?.AsArray();
            if (images == null || bvs == null) return glbBytes;

            var bumpIndices = new HashSet<int>();
            var bumpStrengthByImg = new Dictionary<int, float>();
            foreach (var node in bumpArr)
            {
                if (node is JsonObject obj)
                {
                    int idx = obj["index"]?.GetValue<int>() ?? -1;
                    float str = obj["strength"]?.GetValue<float>() ?? 1.4f;
                    if (idx >= 0 && idx < images.Count)
                    {
                        bumpIndices.Add(idx);
                        bumpStrengthByImg[idx] = Math.Clamp(str, 0.25f, 4.0f);
                    }
                }
                else if (node is JsonValue val && val.TryGetValue(out int idx2))
                {
                    if (idx2 >= 0 && idx2 < images.Count)
                    {
                        bumpIndices.Add(idx2);
                        bumpStrengthByImg[idx2] = 1.4f;
                    }
                }
            }
            if (bumpIndices.Count == 0) return glbBytes;

            var replacedPngs = new Dictionary<int, byte[]>();
            foreach (int imgIdx in bumpIndices)
            {
                int bvIdx = images[imgIdx]?["bufferView"]?.GetValue<int>() ?? -1;
                if (bvIdx < 0 || bvIdx >= bvs.Count) continue;
                int off = bvs[bvIdx]?["byteOffset"]?.GetValue<int>() ?? 0;
                int len = bvs[bvIdx]?["byteLength"]?.GetValue<int>() ?? 0;
                if (len <= 0 || off + len > parsed.Bin.Length) continue;

                byte[] srcBytes = new byte[len];
                Buffer.BlockCopy(parsed.Bin, off, srcBytes, 0, len);
                float strength = bumpStrengthByImg[imgIdx];
                byte[]? normalPng = TryHeightToNormalPng(srcBytes, maxNormalDim, strength);
                if (normalPng != null && normalPng.Length > 0)
                {
                    replacedPngs[imgIdx] = normalPng;
                    convertedCount++;
                }
            }

            if (replacedPngs.Count == 0) return glbBytes;

            // Remove extras.lumenBumpImages so repeated passes stay idempotent.
            if (root["extras"] is JsonObject extrasObj)
            {
                extrasObj.Remove("lumenBumpImages");
                if (extrasObj.Count == 0 && root is JsonObject rootObj)
                {
                    rootObj.Remove("extras");
                }
            }

            var imgBvMap = new Dictionary<int, int>();
            for (int i = 0; i < images.Count; i++)
            {
                int bvIdx = images[i]?["bufferView"]?.GetValue<int>() ?? -1;
                if (bvIdx >= 0) imgBvMap[bvIdx] = i;
            }

            using var newBin = new MemoryStream(parsed.Bin.Length + replacedPngs.Count * 65536);
            int AppendAligned(byte[] data)
            {
                int pad = (4 - ((int)newBin.Length & 3)) & 3;
                for (int i = 0; i < pad; i++) newBin.WriteByte(0);
                int start = (int)newBin.Length;
                newBin.Write(data, 0, data.Length);
                return start;
            }

            for (int bv = 0; bv < bvs.Count; bv++)
            {
                if (imgBvMap.TryGetValue(bv, out int imgIdx) && replacedPngs.TryGetValue(imgIdx, out byte[]? nPng))
                {
                    bvs[bv]!["byteOffset"] = AppendAligned(nPng);
                    bvs[bv]!["byteLength"] = nPng.Length;
                    images[imgIdx]!["mimeType"] = "image/png";
                }
                else
                {
                    int off = bvs[bv]?["byteOffset"]?.GetValue<int>() ?? 0;
                    int len = bvs[bv]?["byteLength"]?.GetValue<int>() ?? 0;
                    byte[] raw = new byte[len];
                    if (len > 0 && off + len <= parsed.Bin.Length)
                    {
                        Buffer.BlockCopy(parsed.Bin, off, raw, 0, len);
                    }
                    bvs[bv]!["byteOffset"] = AppendAligned(raw);
                    bvs[bv]!["byteLength"] = raw.Length;
                }
            }

            int endPad = (4 - ((int)newBin.Length & 3)) & 3;
            for (int i = 0; i < endPad; i++) newBin.WriteByte(0);
            byte[] finalBin = newBin.ToArray();
            root["buffers"]![0]!["byteLength"] = finalBin.Length;

            byte[] rawJson = Encoding.UTF8.GetBytes(root.ToJsonString(new JsonSerializerOptions
            {
                Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
            }));
            int paddedJsonLen = (rawJson.Length + 3) & ~3;
            int totalLength = 12 + 8 + paddedJsonLen + 8 + finalBin.Length;

            using var outMs = new MemoryStream(totalLength);
            using var bw = new BinaryWriter(outMs);
            bw.Write(0x46546C67u);
            bw.Write(2u);
            bw.Write((uint)totalLength);
            bw.Write((uint)paddedJsonLen);
            bw.Write(0x4E4F534Au);
            bw.Write(rawJson);
            for (int i = rawJson.Length; i < paddedJsonLen; i++) bw.Write((byte)0x20);
            bw.Write((uint)finalBin.Length);
            bw.Write(0x004E4942u);
            bw.Write(finalBin);
            bw.Flush();
            return outMs.ToArray();
        }

        private static byte[]? TryHeightToNormalPng(byte[] srcBytes, int maxDim, float strength)
        {
            try
            {
                using var ms = new MemoryStream(srcBytes);
                var decoder = BitmapDecoder.Create(ms, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
                BitmapSource src = decoder.Frames[0];
                int maxSide = Math.Max(src.PixelWidth, src.PixelHeight);
                if (maxSide > maxDim)
                {
                    double scale = (double)maxDim / maxSide;
                    src = new TransformedBitmap(src, new ScaleTransform(scale, scale));
                }
                var bgra = new FormatConvertedBitmap(src, PixelFormats.Bgra32, null, 0);
                int w = bgra.PixelWidth;
                int h = bgra.PixelHeight;
                if (w < 4 || h < 4) return null;

                byte[] pixels = new byte[w * h * 4];
                bgra.CopyPixels(pixels, w * 4, 0);

                // Skip images that are already tangent-space blue-purple normal maps.
                int blueDominant = 0;
                int samples = 0;
                int stepY = Math.Max(1, h / 24);
                int stepX = Math.Max(1, w / 24);
                for (int y = 0; y < h; y += stepY)
                {
                    for (int x = 0; x < w; x += stepX)
                    {
                        int o = (y * w + x) * 4;
                        byte b = pixels[o + 0];
                        byte g = pixels[o + 1];
                        byte r = pixels[o + 2];
                        if (b > 175 && Math.Abs(r - 128) < 55 && Math.Abs(g - 128) < 55) blueDominant++;
                        samples++;
                    }
                }
                if (samples > 0 && blueDominant > samples * 0.72)
                {
                    return null;
                }

                byte[] normalBytes = new byte[w * h * 4];
                for (int y = 0; y < h; y++)
                {
                    int ym = (y - 1 + h) % h;
                    int yp = (y + 1) % h;
                    for (int x = 0; x < w; x++)
                    {
                        int xm = (x - 1 + w) % w;
                        int xp = (x + 1) % w;

                        float hL = Lum(pixels, (y * w + xm) * 4);
                        float hR = Lum(pixels, (y * w + xp) * 4);
                        float hU = Lum(pixels, (ym * w + x) * 4);
                        float hD = Lum(pixels, (yp * w + x) * 4);

                        float dx = (hL - hR) * strength;
                        float dy = (hD - hU) * strength; // OpenGL Y-up convention
                        float dz = 1.0f;
                        float invLen = 1.0f / MathF.Sqrt(dx * dx + dy * dy + dz * dz);

                        int o = (y * w + x) * 4;
                        normalBytes[o + 0] = (byte)Math.Clamp((dz * invLen * 0.5f + 0.5f) * 255f, 0f, 255f); // B
                        normalBytes[o + 1] = (byte)Math.Clamp((dy * invLen * 0.5f + 0.5f) * 255f, 0f, 255f); // G
                        normalBytes[o + 2] = (byte)Math.Clamp((dx * invLen * 0.5f + 0.5f) * 255f, 0f, 255f); // R
                        normalBytes[o + 3] = 255;
                    }
                }

                var normalBmp = BitmapSource.Create(w, h, 96, 96, PixelFormats.Bgra32, null, normalBytes, w * 4);
                var encoder = new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(normalBmp));
                using var outMs = new MemoryStream();
                encoder.Save(outMs);
                return outMs.ToArray();
            }
            catch
            {
                return null;
            }
        }

        private static float Lum(byte[] bgra, int off) =>
            (0.114f * bgra[off] + 0.587f * bgra[off + 1] + 0.299f * bgra[off + 2]) / 255.0f;
    }
}
