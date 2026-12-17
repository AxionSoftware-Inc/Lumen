using System;
using System.IO;
using System.Text;
using System.Text.Json;
using LumenRevitExporter;

internal static class Program
{
    private static int Main()
    {
        var glb = new GlbWriter();

        // 1. Test SHA-256 texture deduplication.
        byte[] fakePng = { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4 };
        int tex1 = glb.AddTexture(fakePng, "image/png", "Wood");
        int tex2 = glb.AddTexture(fakePng, "image/png", "WoodDuplicate");
        if (tex1 != 0 || tex2 != 0)
        {
            Console.Error.WriteLine($"FAIL: Expected deduplicated texture index 0, got tex1={tex1}, tex2={tex2}");
            return 1;
        }

        // 2. Test PBR Material + Instanced Mesh Nodes.
        int matIdx = glb.AddMaterial(new GlbWriter.MaterialSpec
        {
            Name = "OakWood",
            BaseColorFactor = new[] { 1.0f, 1.0f, 1.0f, 1.0f },
            RoughnessFactor = 0.45f,
            MetallicFactor = 0.0f,
            BaseColorTextureIndex = tex1,
        });

        int meshIdx = glb.AddMesh("Symbol_Chair", new[]
        {
            new GlbWriter.PrimitiveData
            {
                MaterialIndex = matIdx,
                Positions = new float[] { 0, 0, 0, 1, 0, 0, 0, 1, 0 },
                Normals = new float[] { 0, 0, 1, 0, 0, 1, 0, 0, 1 },
                Uvs = new float[] { 0, 0, 1, 0, 0, 1 },
                Indices = new[] { 0, 1, 2 },
            }
        });

        glb.AddNode("Floor_01_Interior_Furniture_1001_50", meshIdx, null);
        glb.AddNode("Floor_01_Interior_Furniture_1002_50", meshIdx, new double[]
        {
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            2.5, 0, -1.2, 1,
        });

        using var ms = new MemoryStream();
        glb.WriteToStream(ms);
        byte[] bytes = ms.ToArray();

        // 3. Validate glTF 2.0 GLB binary header & JSON chunk.
        if (bytes.Length < 28)
        {
            Console.Error.WriteLine("FAIL: GLB too short");
            return 1;
        }
        uint magic = BitConverter.ToUInt32(bytes, 0);
        uint version = BitConverter.ToUInt32(bytes, 4);
        uint totalLen = BitConverter.ToUInt32(bytes, 8);
        uint jsonLen = BitConverter.ToUInt32(bytes, 12);
        uint jsonType = BitConverter.ToUInt32(bytes, 16);

        if (magic != 0x46546C67 || version != 2 || totalLen != bytes.Length || jsonType != 0x4E4F534A)
        {
            Console.Error.WriteLine($"FAIL: Invalid GLB header magic=0x{magic:X8} ver={version} len={totalLen}/{bytes.Length}");
            return 1;
        }

        string jsonText = Encoding.UTF8.GetString(bytes, 20, (int)jsonLen).TrimEnd();
        using var doc = JsonDocument.Parse(jsonText);
        var root = doc.RootElement;
        int meshCount = root.GetProperty("meshes").GetArrayLength();
        int nodeCount = root.GetProperty("nodes").GetArrayLength();
        int imgCount = root.GetProperty("images").GetArrayLength();

        if (meshCount != 1 || nodeCount != 2 || imgCount != 1)
        {
            Console.Error.WriteLine($"FAIL: Unexpected counts meshes={meshCount} nodes={nodeCount} images={imgCount}");
            return 1;
        }

        Console.WriteLine($"PASS: GLB valid ({bytes.Length} bytes, {meshCount} instanced mesh, {nodeCount} nodes, {imgCount} deduplicated image).");
        return 0;
    }
}
