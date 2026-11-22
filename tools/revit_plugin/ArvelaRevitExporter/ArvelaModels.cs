using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace ArvelaRevitExporter
{
    public class ArvelaScene
    {
        [JsonPropertyName("scene_version")]
        public int SceneVersion { get; set; } = 1;

        [JsonPropertyName("units")]
        public string Units { get; set; } = "m";

        [JsonPropertyName("coordinate_system")]
        public string CoordinateSystem { get; set; } = "z_up_right_handed";

        [JsonPropertyName("object_count")]
        public int ObjectCount { get; set; }

        [JsonPropertyName("vertex_count")]
        public int VertexCount { get; set; }

        [JsonPropertyName("index_count")]
        public int IndexCount { get; set; }

        [JsonPropertyName("bounds")]
        public ArvelaBounds Bounds { get; set; } = new ArvelaBounds();

        [JsonPropertyName("levels")]
        public List<ArvelaLevel> Levels { get; set; } = new List<ArvelaLevel>();

        [JsonPropertyName("materials")]
        public List<ArvelaMaterial> Materials { get; set; } = new List<ArvelaMaterial>();

        [JsonPropertyName("wall_types")]
        public List<object> WallTypes { get; set; } = new List<object>();

        [JsonPropertyName("floor_types")]
        public List<object> FloorTypes { get; set; } = new List<object>();

        [JsonPropertyName("roof_types")]
        public List<object> RoofTypes { get; set; } = new List<object>();

        [JsonPropertyName("sections")]
        public List<object> Sections { get; set; } = new List<object>();

        [JsonPropertyName("objects")]
        public List<ArvelaObject> Objects { get; set; } = new List<ArvelaObject>();
    }

    public class ArvelaBounds
    {
        [JsonPropertyName("min")]
        public ArvelaPoint Min { get; set; } = new ArvelaPoint(0, 0, 0);

        [JsonPropertyName("max")]
        public ArvelaPoint Max { get; set; } = new ArvelaPoint(0, 0, 0);
    }

    public class ArvelaPoint
    {
        [JsonPropertyName("x")]
        public double X { get; set; }

        [JsonPropertyName("y")]
        public double Y { get; set; }

        [JsonPropertyName("z")]
        public double Z { get; set; }

        public ArvelaPoint(double x, double y, double z)
        {
            X = x;
            Y = y;
            Z = z;
        }
    }

    public class ArvelaLevel
    {
        [JsonPropertyName("id")]
        public int Id { get; set; }

        [JsonPropertyName("name")]
        public string Name { get; set; } = string.Empty;

        [JsonPropertyName("elevation")]
        public double Elevation { get; set; }
    }

    public class ArvelaMaterial
    {
        [JsonPropertyName("id")]
        public int Id { get; set; }

        [JsonPropertyName("name")]
        public string Name { get; set; } = string.Empty;

        [JsonPropertyName("color")]
        public List<double> Color { get; set; } = new List<double> { 0.8, 0.8, 0.8, 1.0 };

        [JsonPropertyName("roughness")]
        public double Roughness { get; set; } = 0.7;

        [JsonPropertyName("metallic")]
        public double Metallic { get; set; } = 0.1;
    }

    public class ArvelaObject
    {
        [JsonPropertyName("element_id")]
        public long ElementId { get; set; }

        [JsonPropertyName("kind")]
        public string Kind { get; set; } = "generic";

        [JsonPropertyName("level_id")]
        public int? LevelId { get; set; }

        [JsonPropertyName("selectable")]
        public bool Selectable { get; set; } = true;

        [JsonPropertyName("visible_by_default")]
        public bool VisibleByDefault { get; set; } = true;

        [JsonPropertyName("revision")]
        public int Revision { get; set; } = 1;

        [JsonPropertyName("bounds")]
        public ArvelaBounds Bounds { get; set; } = new ArvelaBounds();

        [JsonPropertyName("mesh")]
        public ArvelaMesh Mesh { get; set; } = new ArvelaMesh();

        [JsonPropertyName("material_category")]
        public string MaterialCategory { get; set; } = string.Empty;

        [JsonPropertyName("metadata")]
        public Dictionary<string, object?> Metadata { get; set; } = new Dictionary<string, object?>();

        [JsonPropertyName("feature_edges")]
        public List<ArvelaFeatureEdge> FeatureEdges { get; set; } = new List<ArvelaFeatureEdge>();
    }

    public class ArvelaMesh
    {
        [JsonPropertyName("positions")]
        public List<double> Positions { get; set; } = new List<double>();

        [JsonPropertyName("normals")]
        public List<double> Normals { get; set; } = new List<double>();

        [JsonPropertyName("indices")]
        public List<int> Indices { get; set; } = new List<int>();
    }

    public class ArvelaFeatureEdge
    {
        [JsonPropertyName("start")]
        public ArvelaPoint Start { get; set; } = new ArvelaPoint(0, 0, 0);

        [JsonPropertyName("end")]
        public ArvelaPoint End { get; set; } = new ArvelaPoint(0, 0, 0);
    }
}
