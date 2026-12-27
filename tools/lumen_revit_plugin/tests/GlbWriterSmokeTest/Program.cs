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

        glb.RootExtras = new System.Collections.Generic.Dictionary<string, object>
        {
            ["lumenLevels"] = new[]
            {
                new System.Collections.Generic.Dictionary<string, object> { ["index"] = 1, ["tag"] = "Floor_01", ["name"] = "Level 1", ["elevation"] = 0.0 },
                new System.Collections.Generic.Dictionary<string, object> { ["index"] = 2, ["tag"] = "Floor_02", ["name"] = "Level 2", ["elevation"] = 3.5 },
            },
        };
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
            var manifestEntry = zip.GetEntry("manifest.json");
            if (manifestEntry == null || zip.GetEntry("shell.opt.glb") == null)
            {
                Console.Error.WriteLine("FAIL: Missing manifest.json or shell.opt.glb in .lumenpkg");
                return 1;
            }
            using (var msReader = new StreamReader(manifestEntry.Open(), Encoding.UTF8))
            {
                string manifestText = msReader.ReadToEnd();
                if (!manifestText.Contains("\"levels\"") || !manifestText.Contains("Floor_01") || !manifestText.Contains("Floor_02"))
                {
                    Console.Error.WriteLine($"FAIL: manifest.json missing Revit levels metadata: {manifestText}");
                    return 1;
                }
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

        // 2. Verify non-HLOD multi-floor building keeps Floor_01 / Floor_02 intact and preserves BLEND glass material.
        var bldg = new GlbWriter();
        int mBrick = bldg.AddMaterial(new GlbWriter.MaterialSpec { Name = "Brick", BaseColorFactor = new[] { 0.6f, 0.3f, 0.2f, 1f }, RoughnessFactor = 0.85f });
        int mGlass = bldg.AddMaterial(new GlbWriter.MaterialSpec { Name = "WindowGlass", BaseColorFactor = new[] { 0.8f, 0.9f, 1f, 0.35f }, RoughnessFactor = 0.05f, AlphaMode = "BLEND", DoubleSided = true });
        for (int i = 0; i < 30; i++)
        {
            bldg.AddMaterial(new GlbWriter.MaterialSpec { Name = $"Paint_{i}", BaseColorFactor = new[] { i / 30f, 0.5f, 0.5f, 1f }, RoughnessFactor = 0.7f });
        }
        int f1Wall = bldg.AddMesh("W1", new[] { new GlbWriter.PrimitiveData { MaterialIndex = mBrick, Positions = new float[] { 0, 0, 0, 4, 0, 0, 4, 3, 0, 0, 3, 0 }, Normals = new float[] { 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1 }, Indices = new[] { 0, 1, 2, 0, 2, 3 } } });
        int f2Wall = bldg.AddMesh("W2", new[] { new GlbWriter.PrimitiveData { MaterialIndex = mBrick, Positions = new float[] { 0, 3.5f, 0, 4, 3.5f, 0, 4, 6.5f, 0, 0, 6.5f, 0 }, Normals = new float[] { 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1 }, Indices = new[] { 0, 1, 2, 0, 2, 3 } } });
        int win = bldg.AddMesh("Win", new[] { new GlbWriter.PrimitiveData { MaterialIndex = mGlass, Positions = new float[] { 1, 1, 0, 2, 1, 0, 2, 2, 0, 1, 2, 0 }, Normals = new float[] { 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1 }, Indices = new[] { 0, 1, 2, 0, 2, 3 } } });
        bldg.AddNode("Floor_01", f1Wall);
        bldg.AddNode("Floor_01_Win", win);
        bldg.AddNode("Floor_02", f2Wall);
        bldg.RootExtras = new System.Collections.Generic.Dictionary<string, object>
        {
            ["lumenLevels"] = new[]
            {
                new System.Collections.Generic.Dictionary<string, object> { ["index"] = 1, ["tag"] = "Floor_01", ["name"] = "Level 1", ["elevation"] = 0.0 },
                new System.Collections.Generic.Dictionary<string, object> { ["index"] = 2, ["tag"] = "Floor_02", ["name"] = "Level 2", ["elevation"] = 3.5 },
            },
        };
        using var msB = new MemoryStream();
        bldg.WriteToStream(msB);
        var parsedB = LumenGeometryOptimizer.ParseGlb(msB.ToArray());
        byte[] optB = LumenGeometryOptimizer.OptimizeChunk(parsedB, parsedB.Nodes, maxStaticBuckets: 10, enableHybridInstancing: true, preserveFloorGroups: true);
        var parsedOpt = LumenGeometryOptimizer.ParseGlb(optB);
        var outNames = new System.Collections.Generic.HashSet<string>(parsedOpt.Nodes.ConvertAll(n => n.Name));
        if (!outNames.Contains("Floor_01") || !outNames.Contains("Floor_02"))
        {
            Console.Error.WriteLine($"FAIL: Expected Floor_01 and Floor_02 preserved, got: {string.Join(", ", outNames)}");
            return 1;
        }
        bool sawBlend = false;
        foreach (var mat in parsedOpt.Root["materials"]!.AsArray())
        {
            if (mat?["alphaMode"]?.GetValue<string>() == "BLEND") sawBlend = true;
        }
        if (!sawBlend)
        {
            Console.Error.WriteLine("FAIL: BLEND glass material was lost/folded into opaque material!");
            return 1;
        }

        // 3. Verify optimizer NEVER merges saturated Parking Stripe onto neutral Steel frames
        //    and NEVER collapses world-baked Identity-matrix handrails on different floors.
        var trTest = new GlbWriter();
        int mSteel = trTest.AddMaterial(new GlbWriter.MaterialSpec { Name = "Steel Dark Gray", BaseColorFactor = new[] { 0.1f, 0.1f, 0.1f, 1f }, RoughnessFactor = 0.55f, MetallicFactor = 0.0f });
        int mYellow = trTest.AddMaterial(new GlbWriter.MaterialSpec { Name = "Parking Stripe", BaseColorFactor = new[] { 0.85f, 0.45f, 0.02f, 1f }, RoughnessFactor = 0.55f, MetallicFactor = 0.0f });
        for (int i = 0; i < 30; i++)
        {
            trTest.AddMaterial(new GlbWriter.MaterialSpec { Name = $"Extra_{i}", BaseColorFactor = new[] { 0.5f, 0.5f, 0.5f, 1f }, RoughnessFactor = 0.6f });
        }
        // Build two 240-tri rails with identical size at different Y (y=6 vs y=14) with Identity matrices
        float[] MakeBoxPos(float ox, float oy, float oz)
        {
            var pts = new System.Collections.Generic.List<float>(240 * 3);
            for (int t = 0; t < 240; t++)
            {
                float x = (t % 20) * 0.1f;
                float y = (t / 20) * 0.08f;
                pts.Add(ox + x); pts.Add(oy + y); pts.Add(oz);
                pts.Add(ox + x + 0.08f); pts.Add(oy + y); pts.Add(oz);
                pts.Add(ox + x); pts.Add(oy + y + 0.06f); pts.Add(oz + 0.02f);
            }
            return pts.ToArray();
        }
        int[] MakeIdx(int tris) { var a = new int[tris * 3]; for (int i = 0; i < a.Length; i++) a[i] = i; return a; }
        float[] MakeNorm(int tris) { var a = new float[tris * 9]; for (int i = 2; i < a.Length; i += 3) a[i] = 1f; return a; }

        int mYellowMesh = trTest.AddMesh("Stripe", new[] { new GlbWriter.PrimitiveData { MaterialIndex = mYellow, Positions = MakeBoxPos(0, 0, 0), Normals = MakeNorm(240), Indices = MakeIdx(240) } });
        int mSteelMeshA = trTest.AddMesh("RailA", new[] { new GlbWriter.PrimitiveData { MaterialIndex = mSteel, Positions = MakeBoxPos(0, 6f, 0), Normals = MakeNorm(240), Indices = MakeIdx(240) } });
        int mSteelMeshB = trTest.AddMesh("RailB", new[] { new GlbWriter.PrimitiveData { MaterialIndex = mSteel, Positions = MakeBoxPos(0, 14f, 0), Normals = MakeNorm(240), Indices = MakeIdx(240) } });
        trTest.AddNode("Floor_01_Stripe", mYellowMesh);
        for (int i = 0; i < 6; i++)
        {
            trTest.AddNode($"F07_Rail_{i}", mSteelMeshA);
            trTest.AddNode($"F10_Rail_{i}", mSteelMeshB);
        }
        using var msT = new MemoryStream();
        trTest.WriteToStream(msT);
        var parsedT = LumenGeometryOptimizer.ParseGlb(msT.ToArray());
        byte[] optT = LumenGeometryOptimizer.OptimizeChunk(parsedT, parsedT.Nodes, maxStaticBuckets: 10, enableHybridInstancing: true, preserveFloorGroups: true);
        var parsedTOpt = LumenGeometryOptimizer.ParseGlb(optT);
        bool sawYellow = false, sawDarkSteel = false;
        foreach (var mat in parsedTOpt.Root["materials"]!.AsArray())
        {
            var bc = mat?["pbrMetallicRoughness"]?["baseColorFactor"]?.AsArray();
            if (bc == null || bc.Count < 3) continue;
            float r = bc[0]!.GetValue<float>(), g = bc[1]!.GetValue<float>(), b = bc[2]!.GetValue<float>();
            if (r > 0.7f && g > 0.3f && b < 0.1f) sawYellow = true;
            if (r < 0.25f && g < 0.25f && b < 0.25f) sawDarkSteel = true;
        }
        if (!sawYellow || !sawDarkSteel)
        {
            Console.Error.WriteLine($"FAIL: Accent color bled into neutral steel (sawYellow={sawYellow}, sawDarkSteel={sawDarkSteel})");
            return 1;
        }
        // Verify Floor_10 vertices still exist around y=14 (not collapsed to y=6!)
        var f10Node = parsedTOpt.Nodes.Find(n => n.Name == "Floor_10");
        if (f10Node == null || f10Node.MinY < 13.5f)
        {
            Console.Error.WriteLine($"FAIL: Identity-baked F10 handrail collapsed onto another floor (node={f10Node?.Name}, minY={f10Node?.MinY})");
            return 1;
        }

        // Verify strict multi-storey facade slicing across 4 levels with custom slab soffit.
        double[] elevs = { -3.2, 0.0, 3.6, 7.2 };
        double[] soffits = { double.NaN, -0.40, 3.20, 6.80 }; // 40 cm thick transfer slabs
        double[] cuts = LumenLevelSlicer.BuildCutPlanes(elevs, soffits);
        if (cuts.Length != 3 || Math.Abs(cuts[0] - (-0.42)) > 0.02 || Math.Abs(cuts[1] - 3.18) > 0.02)
        {
            Console.Error.WriteLine($"FAIL: Unexpected slab-soffit cut planes: [{string.Join(", ", cuts)}]");
            return 1;
        }
        // Single monolithic 14m-tall subdivided facade (> 4,000 tris per band so DecimateQem runs!)
        // spanning [-3.2, 10.8] under Floor_01: verifies DecimateQem preserves FloorTag!
        var monoGlb = new GlbWriter();
        int mMat = monoGlb.AddMaterial(new GlbWriter.MaterialSpec { Name = "ConcreteWall", RoughnessFactor = 0.85f });
        var mPos = new System.Collections.Generic.List<float>();
        var mNorm = new System.Collections.Generic.List<float>();
        var mUv = new System.Collections.Generic.List<float>();
        var mIdx = new System.Collections.Generic.List<int>();
        int cols = 60, rows = 80; // 60 * 80 * 2 = 9,600 tris (~2,400..4,500 tris per band; trigger QEM!)
        for (int r = 0; r <= rows; r++)
        {
            float y = -3.2f + (14.0f * r / rows);
            for (int c = 0; c <= cols; c++)
            {
                float x = 10.0f * c / cols;
                mPos.Add(x); mPos.Add(y); mPos.Add(0f);
                mNorm.Add(0f); mNorm.Add(0f); mNorm.Add(1f);
                mUv.Add(c / (float)cols); mUv.Add(r / (float)rows);
            }
        }
        for (int r = 0; r < rows; r++)
        {
            for (int c = 0; c < cols; c++)
            {
                int i0 = r * (cols + 1) + c;
                int i1 = i0 + 1;
                int i2 = i0 + cols + 1;
                int i3 = i2 + 1;
                mIdx.Add(i0); mIdx.Add(i1); mIdx.Add(i3);
                mIdx.Add(i0); mIdx.Add(i3); mIdx.Add(i2);
            }
        }
        int monoMesh = monoGlb.AddMesh("MonoFacade", new[]
        {
            new GlbWriter.PrimitiveData
            {
                MaterialIndex = mMat,
                Positions = mPos.ToArray(),
                Normals = mNorm.ToArray(),
                Uvs = mUv.ToArray(),
                Indices = mIdx.ToArray(),
            }
        });
        monoGlb.AddNode("Floor_01", monoMesh, null);
        monoGlb.RootExtras = new System.Collections.Generic.Dictionary<string, object>
        {
            ["lumenLevels"] = new[]
            {
                new System.Collections.Generic.Dictionary<string, object> { ["index"] = 1, ["tag"] = "Floor_01", ["name"] = "Parking", ["elevation"] = -3.2 },
                new System.Collections.Generic.Dictionary<string, object> { ["index"] = 2, ["tag"] = "Floor_02", ["name"] = "L1", ["elevation"] = 0.0 },
                new System.Collections.Generic.Dictionary<string, object> { ["index"] = 3, ["tag"] = "Floor_03", ["name"] = "L2", ["elevation"] = 3.6 },
                new System.Collections.Generic.Dictionary<string, object> { ["index"] = 4, ["tag"] = "Floor_04", ["name"] = "L3", ["elevation"] = 7.2 },
            },
        };
        using var monoMs = new MemoryStream();
        monoGlb.WriteToStream(monoMs);
        var monoParsed = LumenGeometryOptimizer.ParseGlb(monoMs.ToArray());
        // Force QEM (overrideQemRatio = 0.50f) to verify DecimateQem preserves FloorTag!
        byte[] slicedOpt = LumenGeometryOptimizer.OptimizeChunk(
            monoParsed, monoParsed.Nodes, overrideQemRatio: 0.50f, preserveFloorGroups: true);
        var slicedParsed = LumenGeometryOptimizer.ParseGlb(slicedOpt);
        for (int f = 1; f <= 4; f++)
        {
            var fn = slicedParsed.Nodes.Find(n => n.Name == $"Floor_{f:D2}");
            if (fn == null)
            {
                Console.Error.WriteLine($"FAIL: Monolithic facade did not slice into Floor_{f:D2}!");
                return 1;
            }
            if (f < 4 && fn.MaxY > elevs[f] - 0.15)
            {
                Console.Error.WriteLine($"FAIL: Floor_{f:D2} leaked past upper floor cut (maxY={fn.MaxY}, upperElev={elevs[f]})");
                return 1;
            }
        }

        // 5. Verify KHR_lights_punctual + lumenLights survive GlbWriter -> PreBake -> shell.opt.glb & manifest.json.
        var lightGlb = new GlbWriter();
        int lMat = lightGlb.AddMaterial(new GlbWriter.MaterialSpec { Name = "CeilingPlaster", RoughnessFactor = 0.85f });
        int lMesh = lightGlb.AddMesh("Room", new[] { new GlbWriter.PrimitiveData { MaterialIndex = lMat, Positions = new float[] { 0, 0, 0, 4, 0, 0, 4, 0, 4 }, Normals = new float[] { 0, 1, 0, 0, 1, 0, 0, 1, 0 }, Indices = new[] { 0, 1, 2 } } });
        lightGlb.AddNode("Floor_01", lMesh);
        var lSpec = new GlbWriter.LightSpec
        {
            Id = "revit_101_0",
            Name = "Dining_Chandelier",
            Source = "revit",
            Type = "spot",
            Category = "chandelier",
            Position = new[] { 2.0f, 2.75f, 2.0f },
            Direction = new[] { 0f, -1f, 0f },
            Color = new[] { 1f, 0.86f, 0.68f },
            Kelvin = 2900,
            Lumens = 1400f,
            CastShadows = true,
            FloorTag = "Floor_01",
        };
        int lpIdx = lightGlb.AddPunctualLight(lSpec);
        lightGlb.AddLightNode(lSpec.Name, lpIdx, lSpec.Position, lSpec.Direction);
        lightGlb.RootExtras = new System.Collections.Generic.Dictionary<string, object>
        {
            ["lumenLights"] = new[] { lSpec.ToLumenJson() },
        };
        using var lightMs = new MemoryStream();
        lightGlb.WriteToStream(lightMs);
        string lightPkg = Path.Combine(Path.GetTempPath(), "lumen_lights_smoke.lumenpkg");
        if (File.Exists(lightPkg)) File.Delete(lightPkg);
        LumenPreBakeEngine.BakeGlbToPackage(lightMs.ToArray(), lightPkg, new LumenPreBakeOptions { IsExterior = false });
        using (var lzip = ZipFile.OpenRead(lightPkg))
        {
            using var lr = new StreamReader(lzip.GetEntry("manifest.json")!.Open(), Encoding.UTF8);
            string lm = lr.ReadToEnd();
            if (!lm.Contains("\"lights\"") || !lm.Contains("chandelier") || !lm.Contains("Dining_Chandelier"))
            {
                Console.Error.WriteLine($"FAIL: manifest.json missing preserved lights: {lm}");
                return 1;
            }
            using var shellStream = lzip.GetEntry("shell.opt.glb")!.Open();
            using var shellMs = new MemoryStream();
            shellStream.CopyTo(shellMs);
            var shellParsed = LumenGeometryOptimizer.ParseGlb(shellMs.ToArray());
            if (shellParsed.Root["extensions"]?["KHR_lights_punctual"]?["lights"]?.AsArray()?.Count != 1 ||
                shellParsed.Root["extras"]?["lumenLights"]?.AsArray()?.Count != 1)
            {
                Console.Error.WriteLine("FAIL: shell.opt.glb dropped KHR_lights_punctual or lumenLights!");
                return 1;
            }
        }
        File.Delete(lightPkg);

        // 5. Verify mirrored Door/Window instance (Matrix3Det < 0) keeps positive winding vs normal
        //    and small Doors/Windows (<200 tris) with generic materials survive optimization without QEM loss.
        var dwGlb = new GlbWriter();
        int mDoorWood = dwGlb.AddMaterial(new GlbWriter.MaterialSpec { Name = "Wood - Birch", BaseColorFactor = new[] { 0.72f, 0.52f, 0.34f, 1f }, RoughnessFactor = 0.65f });
        int mDoorGlass = dwGlb.AddMaterial(new GlbWriter.MaterialSpec { Name = "Glazing_Clear", BaseColorFactor = new[] { 0.75f, 0.9f, 1f, 0.35f }, RoughnessFactor = 0.08f, AlphaMode = "BLEND", DoubleSided = true });
        int doorMesh = dwGlb.AddMesh("DoorUnit", new[]
        {
            new GlbWriter.PrimitiveData
            {
                MaterialIndex = mDoorWood,
                Positions = new float[] { 0, 0, 0, 0.9f, 0, 0, 0.9f, 2.1f, 0, 0, 2.1f, 0 },
                Normals = new float[] { 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1 },
                Indices = new[] { 0, 1, 2, 0, 2, 3 },
            },
            new GlbWriter.PrimitiveData
            {
                MaterialIndex = mDoorGlass,
                Positions = new float[] { 0.2f, 0.5f, 0.02f, 0.7f, 0.5f, 0.02f, 0.7f, 1.8f, 0.02f, 0.2f, 1.8f, 0.02f },
                Normals = new float[] { 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1 },
                Indices = new[] { 0, 1, 2, 0, 2, 3 },
            },
        });
        // Mirrored X matrix (det = -1)
        dwGlb.AddNode("F01_Doors_1001_50", doorMesh, new double[] { -1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 2, 0, 0, 1 });
        using var dwMs = new MemoryStream();
        dwGlb.WriteToStream(dwMs);
        var dwParsed = LumenGeometryOptimizer.ParseGlb(dwMs.ToArray());
        byte[] dwOpt = LumenGeometryOptimizer.OptimizeChunk(dwParsed, dwParsed.Nodes, maxStaticBuckets: 10, enableHybridInstancing: true, preserveFloorGroups: true);
        var dwOptParsed = LumenGeometryOptimizer.ParseGlb(dwOpt);
        int dwTris = 0;
        foreach (var dn in dwOptParsed.Nodes) dwTris += dn.TriCount;
        if (dwTris < 4)
        {
            Console.Error.WriteLine($"FAIL: Door/Window triangles lost during optimization (got {dwTris})!");
            return 1;
        }
        // Check winding matches transformed normal on Floor_01 output
        var dwAcc = dwOptParsed.Root["accessors"]!.AsArray();
        var dwBv = dwOptParsed.Root["bufferViews"]!.AsArray();
        var dwPrims = dwOptParsed.Root["meshes"]![0]!["primitives"]!.AsArray();
        foreach (var dp in dwPrims)
        {
            int pa = dp!["attributes"]!["POSITION"]!.GetValue<int>();
            int na = dp["attributes"]!["NORMAL"]!.GetValue<int>();
            int ia = dp["indices"]!.GetValue<int>();
            int bvP = dwBv[dwAcc[pa]!["bufferView"]!.GetValue<int>()]!["byteOffset"]?.GetValue<int>() ?? 0;
            int bvN = dwBv[dwAcc[na]!["bufferView"]!.GetValue<int>()]!["byteOffset"]?.GetValue<int>() ?? 0;
            int bvI = dwBv[dwAcc[ia]!["bufferView"]!.GetValue<int>()]!["byteOffset"]?.GetValue<int>() ?? 0;
            int i0 = BitConverter.ToUInt16(dwOptParsed.Bin, bvI);
            int i1 = BitConverter.ToUInt16(dwOptParsed.Bin, bvI + 2);
            int i2 = BitConverter.ToUInt16(dwOptParsed.Bin, bvI + 4);
            float ReadF(int baseOff, int vIdx, int comp) => BitConverter.ToSingle(dwOptParsed.Bin, baseOff + (vIdx * 3 + comp) * 4);
            double ux = ReadF(bvP, i1, 0) - ReadF(bvP, i0, 0), uy = ReadF(bvP, i1, 1) - ReadF(bvP, i0, 1), uz = ReadF(bvP, i1, 2) - ReadF(bvP, i0, 2);
            double vx = ReadF(bvP, i2, 0) - ReadF(bvP, i0, 0), vy = ReadF(bvP, i2, 1) - ReadF(bvP, i0, 1), vz = ReadF(bvP, i2, 2) - ReadF(bvP, i0, 2);
            double gx = uy * vz - uz * vy, gy = uz * vx - ux * vz, gz = ux * vy - uy * vx;
            double dotN = gx * ReadF(bvN, i0, 0) + gy * ReadF(bvN, i0, 1) + gz * ReadF(bvN, i0, 2);
            if (dotN <= 0.0)
            {
                Console.Error.WriteLine($"FAIL: Mirrored door winding opposes normal (dotN={dotN})!");
                return 1;
            }
        }

        Console.WriteLine(
            $"PASS: GlbWriter + .lumenpkg + floor/glass/color/instancing/level-slicing/lights verified (pkg={bakeResult.PackageSizeBytes}B, " +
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
