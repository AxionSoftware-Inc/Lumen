using System;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.Json;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using LumenRevitExporter;

internal static class Program
{
    private static int Main(string[] args)
    {
        if (args.Length >= 2 && File.Exists(args[0]))
        {
            byte[] srcBytes = File.ReadAllBytes(args[0]);
            var res = LumenPreBakeEngine.BakeGlbToPackage(srcBytes, args[1], new LumenPreBakeOptions
            {
                IsExterior = true,
                MaxTextureDimension = 1024,
                EnableStreamingSplit = true,
                CompressTexturesToEtc2 = true,
            });
            Console.WriteLine(
                $"BAKED: {res.PackagePath} ({res.PackageSizeBytes / 1024}KB, shell={res.ShellSizeBytes / 1024}KB, " +
                $"srcTris={res.SourceTriangles} -> shellTris={res.ShellTriangles}, hlod={res.HlodSectors}, " +
                $"floors={res.InteriorChunks}, ltex={res.LtexCount}) in {res.ElapsedMs}ms");
            return 0;
        }

        // 1. Test GlbWriter basic SHA-256 deduplication and GLB binary structure.
        var glb = new GlbWriter();
        byte[] realPng = CreateSamplePng(256, 256);
        int tex1 = glb.AddTexture(realPng, "image/png", "FacadeBrick");
        int tex2 = glb.AddTexture(realPng, "image/png", "FacadeBrickDup");
        if (tex1 != 0 || tex2 != 0)
        {
            Console.Error.WriteLine($"FAIL: Expected deduplicated texture index 0, got tex1={tex1}, tex2={tex2}");
            return 1;
        }

        int matWall = glb.AddMaterial(new GlbWriter.MaterialSpec
        {
            Name = "BrickWall",
            BaseColorFactor = new[] { 1.0f, 1.0f, 1.0f, 1.0f },
            RoughnessFactor = 0.72f,
            MetallicFactor = 0.0f,
            BaseColorTextureIndex = tex1,
        });
        int matChair = glb.AddMaterial(new GlbWriter.MaterialSpec
        {
            Name = "OakWood",
            BaseColorFactor = new[] { 0.8f, 0.6f, 0.4f, 1.0f },
            RoughnessFactor = 0.45f,
        });

        // Create 400 wall nodes spanning 90m x 90m (triggers HLOD) + 24 interior floor chairs
        int wallMesh = glb.AddMesh("WallPanel", new[]
        {
            new GlbWriter.PrimitiveData
            {
                MaterialIndex = matWall,
                Positions = new float[] { 0, 0, 0, 2, 0, 0, 2, 3, 0, 0, 3, 0 },
                Normals = new float[] { 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1 },
                Uvs = new float[] { 0, 0, 1, 0, 1, 1, 0, 1 },
                Indices = new[] { 0, 1, 2, 0, 2, 3 },
            }
        });
        int chairMesh = glb.AddMesh("ChairMesh", new[]
        {
            new GlbWriter.PrimitiveData
            {
                MaterialIndex = matChair,
                Positions = new float[] { 0, 0, 0, 0.6f, 0, 0, 0.3f, 0.8f, 0.3f },
                Normals = new float[] { 0, 0, 1, 0, 0, 1, 0, 0, 1 },
                Uvs = new float[] { 0, 0, 1, 0, 0.5f, 1 },
                Indices = new[] { 0, 1, 2 },
            }
        });

        (double x, double z)[] quads = { (-45, -45), (45, -45), (-45, 45), (45, 45) };
        foreach (var q in quads)
        {
            for (int i = 0; i < 100; i++)
            {
                glb.AddNode($"FacadeWall_{i}", wallMesh, new double[]
                {
                    1, 0, 0, 0,
                    0, 1, 0, 0,
                    0, 0, 1, 0,
                    q.x + (i % 10) * 0.5, (i / 50) * 3.5, q.z + (i / 10) * 0.5, 1,
                });
            }
        }
        for (int c = 0; c < 24; c++)
        {
            glb.AddNode($"Floor_{1 + (c % 2):D2}_Interior_Chair_{c}", chairMesh, new double[]
            {
                1, 0, 0, 0,
                0, 1, 0, 0,
                0, 0, 1, 0,
                c * 1.2, (c % 2) * 3.5 + 0.5, 1.0, 1,
            });
        }

        using var ms = new MemoryStream();
        glb.WriteToStream(ms);
        byte[] bytes = ms.ToArray();

        string pkgPath = Path.Combine(Path.GetTempPath(), "lumen_smoke_test.lumenpkg");
        if (File.Exists(pkgPath)) File.Delete(pkgPath);
        var bakeResult = LumenPreBakeEngine.BakeGlbToPackage(bytes, pkgPath);
        if (bakeResult.HlodSectors != 4 || bakeResult.InteriorChunks < 2 || bakeResult.LtexCount < 1)
        {
            Console.Error.WriteLine($"FAIL: Unexpected pre-bake result hlod={bakeResult.HlodSectors}, floors={bakeResult.InteriorChunks}, ltex={bakeResult.LtexCount}");
            return 1;
        }

        using (var zip = ZipFile.OpenRead(pkgPath))
        {
            if (zip.GetEntry("manifest.json") == null || zip.GetEntry("shell.opt.glb") == null)
            {
                Console.Error.WriteLine("FAIL: Missing manifest.json or shell.opt.glb in .lumenpkg");
                return 1;
            }
            foreach (var entry in zip.Entries)
            {
                if (!entry.FullName.EndsWith(".ltex", StringComparison.Ordinal)) continue;
                using var es = entry.Open();
                byte[] hdr = new byte[8];
                if (es.Read(hdr, 0, 8) != 8 || hdr[0] != 'L' || hdr[1] != 'T' || hdr[2] != 'E' || hdr[3] != 'X')
                {
                    Console.Error.WriteLine($"FAIL: Invalid LTEX magic in {entry.FullName}");
                    return 1;
                }
            }
        }
        File.Delete(pkgPath);

        Console.WriteLine(
            $"PASS: GlbWriter + .lumenpkg pre-bake verified (pkg={bakeResult.PackageSizeBytes}B, " +
            $"hlod={bakeResult.HlodSectors}, floors={bakeResult.InteriorChunks}, ltex={bakeResult.LtexCount}, {bakeResult.ElapsedMs}ms).");
        return 0;
    }

    private static byte[] CreateSamplePng(int w, int h)
    {
        byte[] bgra = new byte[w * h * 4];
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                int i = (y * w + x) * 4;
                bgra[i] = (byte)(x & 0xFF);
                bgra[i + 1] = (byte)(y & 0xFF);
                bgra[i + 2] = 180;
                bgra[i + 3] = 255;
            }
        }
        var bmp = BitmapSource.Create(w, h, 96, 96, PixelFormats.Bgra32, null, bgra, w * 4);
        var enc = new PngBitmapEncoder();
        enc.Frames.Add(BitmapFrame.Create(bmp));
        using var outMs = new MemoryStream();
        enc.Save(outMs);
        return outMs.ToArray();
    }
}
