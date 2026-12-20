using System;
using System.Collections.Generic;

namespace LumenRevitExporter
{
    /// <summary>
    /// Splits indexed triangle geometry (glTF Y-up, meters) into horizontal floor bands using
    /// exact Sutherland-Hodgman clipping against the level cut planes. Triangles fully inside one
    /// band keep their original (shared) vertices; triangles crossing a cut plane are clipped so
    /// continuous facades, curtain walls, columns and structural frames become real per-floor meshes
    /// (required for a professional Exploded View).
    /// </summary>
    public static class LumenLevelSlicer
    {
        public sealed class BandGeometry
        {
            public readonly List<float> Positions = new();
            public readonly List<float> Normals = new();
            public readonly List<float> Uvs = new();
            public readonly List<int> Indices = new();
            internal readonly Dictionary<int, int> Remap = new();
        }

        /// <summary>
        /// Computes strictly ascending Y cut planes between consecutive story elevations.
        /// Each cut sits just below the upper story's slab soffit (or `elev - defaultSlabAllowance`).
        /// </summary>
        public static double[] BuildCutPlanes(
            IReadOnlyList<double> sortedElevationsMeters,
            IReadOnlyList<double>? detectedSlabBottoms = null,
            double defaultSlabAllowance = 0.30)
        {
            int count = sortedElevationsMeters.Count;
            if (count < 2) return Array.Empty<double>();
            var cuts = new double[count - 1];
            for (int i = 1; i < count; i++)
            {
                double upperElev = sortedElevationsMeters[i];
                double lowerElev = sortedElevationsMeters[i - 1];
                double cut = (detectedSlabBottoms != null && i < detectedSlabBottoms.Count && double.IsFinite(detectedSlabBottoms[i]))
                    ? detectedSlabBottoms[i] - 0.02
                    : upperElev - defaultSlabAllowance;
                // Keep cut cleanly between adjacent floors.
                double minAllowed = lowerElev + Math.Min(0.50, (upperElev - lowerElev) * 0.25);
                double maxAllowed = upperElev - 0.05;
                if (cut < minAllowed) cut = minAllowed;
                if (cut > maxAllowed) cut = maxAllowed;
                if (i > 1 && cut <= cuts[i - 2]) cut = cuts[i - 2] + 0.05;
                cuts[i - 1] = cut;
            }
            return cuts;
        }

        /// <summary>Returns true if [minY, maxY] strictly crosses at least one cut plane by `margin` on both sides.</summary>
        public static bool SpansMultipleBands(float minY, float maxY, IReadOnlyList<double> cuts, float margin = 0.08f)
        {
            if (cuts.Count == 0 || maxY - minY <= margin * 2f) return false;
            for (int i = 0; i < cuts.Count; i++)
            {
                float c = (float)cuts[i];
                if (minY < c - margin && maxY > c + margin) return true;
            }
            return false;
        }

        /// <summary>Returns the 0-based band index for a given Y coordinate.</summary>
        public static int BandIndexOf(double y, IReadOnlyList<double> cuts)
        {
            int b = 0;
            while (b < cuts.Count && y >= cuts[b]) b++;
            return b;
        }

        /// <param name="cuts">Ascending Y cut planes; band i is [cuts[i-1], cuts[i]) (open-ended at both extremes).</param>
        public static BandGeometry[] Slice(
            IReadOnlyList<float> pos,
            IReadOnlyList<float> norm,
            IReadOnlyList<float> uv,
            IReadOnlyList<int> idx,
            double[] cuts)
        {
            int bandCount = cuts.Length + 1;
            var bands = new BandGeometry[bandCount];
            for (int i = 0; i < bandCount; i++) bands[i] = new BandGeometry();

            int vertCount = pos.Count / 3;
            bool hasN = norm.Count == pos.Count;
            bool hasUv = uv.Count == vertCount * 2;

            float[] Fetch(int v) => new[]
            {
                pos[v * 3], pos[v * 3 + 1], pos[v * 3 + 2],
                hasN ? norm[v * 3] : 0f, hasN ? norm[v * 3 + 1] : 1f, hasN ? norm[v * 3 + 2] : 0f,
                hasUv ? uv[v * 2] : 0f, hasUv ? uv[v * 2 + 1] : 0f,
            };

            int BandOf(float y)
            {
                int b = 0;
                while (b < cuts.Length && y >= cuts[b]) b++;
                return b;
            }

            int AddShared(BandGeometry g, int v)
            {
                if (g.Remap.TryGetValue(v, out int existing)) return existing;
                int ni = g.Positions.Count / 3;
                g.Positions.Add(pos[v * 3]); g.Positions.Add(pos[v * 3 + 1]); g.Positions.Add(pos[v * 3 + 2]);
                g.Normals.Add(hasN ? norm[v * 3] : 0f);
                g.Normals.Add(hasN ? norm[v * 3 + 1] : 1f);
                g.Normals.Add(hasN ? norm[v * 3 + 2] : 0f);
                g.Uvs.Add(hasUv ? uv[v * 2] : 0f);
                g.Uvs.Add(hasUv ? uv[v * 2 + 1] : 0f);
                g.Remap[v] = ni;
                return ni;
            }

            int AddNew(BandGeometry g, float[] p)
            {
                int ni = g.Positions.Count / 3;
                g.Positions.Add(p[0]); g.Positions.Add(p[1]); g.Positions.Add(p[2]);
                float nx = p[3], ny = p[4], nz = p[5];
                float len = MathF.Sqrt(nx * nx + ny * ny + nz * nz);
                if (len > 1e-6f) { nx /= len; ny /= len; nz /= len; } else { nx = 0f; ny = 1f; nz = 0f; }
                g.Normals.Add(nx); g.Normals.Add(ny); g.Normals.Add(nz);
                g.Uvs.Add(p[6]); g.Uvs.Add(p[7]);
                return ni;
            }

            for (int t = 0; t + 2 < idx.Count; t += 3)
            {
                int a = idx[t], b = idx[t + 1], c = idx[t + 2];
                if (a < 0 || b < 0 || c < 0 || a >= vertCount || b >= vertCount || c >= vertCount) continue;
                int ba = BandOf(pos[a * 3 + 1]);
                int bb = BandOf(pos[b * 3 + 1]);
                int bc = BandOf(pos[c * 3 + 1]);
                if (ba == bb && bb == bc)
                {
                    var g = bands[ba];
                    g.Indices.Add(AddShared(g, a));
                    g.Indices.Add(AddShared(g, b));
                    g.Indices.Add(AddShared(g, c));
                    continue;
                }

                int minBand = Math.Min(ba, Math.Min(bb, bc));
                int maxBand = Math.Max(ba, Math.Max(bb, bc));
                var tri = new List<float[]> { Fetch(a), Fetch(b), Fetch(c) };
                for (int band = minBand; band <= maxBand; band++)
                {
                    var poly = tri;
                    if (band > 0) poly = ClipY(poly, (float)cuts[band - 1], keepAbove: true);
                    if (poly.Count >= 3 && band < cuts.Length) poly = ClipY(poly, (float)cuts[band], keepAbove: false);
                    if (poly.Count < 3) continue;

                    var g = bands[band];
                    int first = AddNew(g, poly[0]);
                    for (int k = 1; k + 1 < poly.Count; k++)
                    {
                        if (TriArea2(poly[0], poly[k], poly[k + 1]) < 1e-10f) continue;
                        int i1 = AddNew(g, poly[k]);
                        int i2 = AddNew(g, poly[k + 1]);
                        g.Indices.Add(first); g.Indices.Add(i1); g.Indices.Add(i2);
                    }
                }
            }

            return bands;
        }

        private static float TriArea2(float[] p0, float[] p1, float[] p2)
        {
            float ux = p1[0] - p0[0], uy = p1[1] - p0[1], uz = p1[2] - p0[2];
            float vx = p2[0] - p0[0], vy = p2[1] - p0[1], vz = p2[2] - p0[2];
            float cx = uy * vz - uz * vy, cy = uz * vx - ux * vz, cz = ux * vy - uy * vx;
            return MathF.Sqrt(cx * cx + cy * cy + cz * cz);
        }

        /// <summary>Clips a convex polygon to the half-space y &gt;= plane (keepAbove) or y &lt; plane.</summary>
        private static List<float[]> ClipY(List<float[]> poly, float plane, bool keepAbove)
        {
            var output = new List<float[]>(poly.Count + 2);
            if (poly.Count == 0) return output;
            bool Inside(float[] p) => keepAbove ? p[1] >= plane : p[1] < plane;
            for (int i = 0; i < poly.Count; i++)
            {
                var cur = poly[i];
                var prev = poly[(i + poly.Count - 1) % poly.Count];
                bool curIn = Inside(cur);
                bool prevIn = Inside(prev);
                if (curIn != prevIn)
                {
                    float dy = cur[1] - prev[1];
                    float s = MathF.Abs(dy) < 1e-9f ? 0f : (plane - prev[1]) / dy;
                    var inter = new float[8];
                    for (int k = 0; k < 8; k++) inter[k] = prev[k] + (cur[k] - prev[k]) * s;
                    inter[1] = plane;
                    output.Add(inter);
                }
                if (curIn) output.Add(cur);
            }
            return output;
        }
    }
}
