using System;
using System.IO;
using System.IO.Compression;
using ArvelaRevitExporter;

var project = new BinaryProjectDocument { ProjectName = "Smoke" };
project.Levels.Add((7, "Level 1", 3.0));
project.Elements.Add(new BinaryElementRecord
{
    Id = 123, Kind = ArvelaBinaryConstants.KindWall, Name = "Wall",
    LevelId = 7, Vertices = new float[] { 0, 0, 0, 1, 0, 0, 0, 1, 0 },
    Indices = new int[] { 0, 1, 2 }
});
project.Symbols.Add(new BinarySymbolMeshRecord
{
    SymbolId = 42, Vertices = new float[] { 0, 0, 0, 1, 0, 0, 0, 1, 0 },
    Indices = new int[] { 0, 1, 2 }
});
project.SymbolInstances.Add(new BinarySymbolInstanceRecord
{
    Id = 124, SymbolId = 42, Kind = ArvelaBinaryConstants.KindWindow,
    Transform3x4 = new float[] { 1, 0, 0, 5, 0, 1, 0, 6, 0, 0, 1, 7 }
});

using var raw = new MemoryStream();
ArvelaBinaryWriter.Write(raw, project);
byte[] rawBytes = raw.ToArray();
var read = ArvelaBinaryReader.Read(new MemoryStream(rawBytes));
if (read.ProjectName != "Smoke" || read.Levels.Count != 1 || read.Elements.Count != 1 ||
    read.Symbols.Count != 1 || read.SymbolInstances.Count != 1)
    throw new Exception("TBEB v2 round trip failed");

using var gzBuffer = new MemoryStream();
using (var gzip = new GZipStream(gzBuffer, CompressionMode.Compress, leaveOpen: true))
    gzip.Write(rawBytes);
gzBuffer.Position = 0;
using var decompressed = new GZipStream(gzBuffer, CompressionMode.Decompress);
var fromGzip = ArvelaBinaryReader.Read(decompressed);
if (fromGzip.Elements.Count != 1 || fromGzip.SymbolInstances.Count != 1)
    throw new Exception("Non-seekable GZip import failed");

byte[] corrupted = (byte[])rawBytes.Clone();
// First v2 chunk length starts after 16-byte file header and 8-byte chunk prefix.
for (int i = 24; i < 32; i++) corrupted[i] = 0xff;
try
{
    ArvelaBinaryReader.Read(new MemoryStream(corrupted));
    throw new Exception("Corrupt chunk length was accepted");
}
catch (InvalidDataException) { }

Console.WriteLine("TBEB smoke tests passed");
