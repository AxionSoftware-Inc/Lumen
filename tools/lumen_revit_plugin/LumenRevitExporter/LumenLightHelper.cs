using System;
using System.Collections.Generic;
using Autodesk.Revit.DB;
using Autodesk.Revit.DB.Lighting;

namespace LumenRevitExporter
{
    /// <summary>
    /// Extracts Revit LightNode and LightingFixture photometric metadata into
    /// Lumen's canonical light specification with category classification.
    /// </summary>
    internal static class LumenLightHelper
    {
        private const float FeetToMeters = 0.3048f;

        public static string InferCategory(string familyAndTypeName, string lightTypeHint, float localHeightOverFloorMeters = 2.4f)
        {
            string l = (familyAndTypeName ?? string.Empty).ToLowerInvariant();
            if (l.Contains("chandelier") || l.Contains("lyustra") || l.Contains("lustre") || l.Contains("candelabra"))
                return "chandelier";
            if (l.Contains("pendant") || l.Contains("suspend") || l.Contains("osma") || l.Contains("drop"))
                return "pendant";
            if (l.Contains("sconce") || l.Contains("wall") || l.Contains("bra") || l.Contains("devor"))
                return "sconce";
            if (l.Contains("floor") || l.Contains("standing") || l.Contains("torsher") || l.Contains("torchiere"))
                return "floor_lamp";
            if (l.Contains("table") || l.Contains("desk") || l.Contains("bedside") || l.Contains("night") || l.Contains("stol"))
                return "table_lamp";
            if (l.Contains("linear") || l.Contains("strip") || l.Contains("cove") || l.Contains("batten") || l.Contains("troffer") || l.Contains("tube") || l.Contains("lenta"))
                return "linear";
            if (l.Contains("downlight") || l.Contains("recessed") || l.Contains("can_") || l.Contains("pot_") || l.Contains("potlight"))
                return "downlight";
            if (l.Contains("track") || l.Contains("spot") || l.Contains("projector"))
                return "spotlight";

            if (lightTypeHint == "area") return "linear";
            if (lightTypeHint == "spot") return localHeightOverFloorMeters >= 1.9f ? "downlight" : "spotlight";
            if (localHeightOverFloorMeters >= 2.15f) return "pendant";
            if (localHeightOverFloorMeters >= 1.35f) return "sconce";
            if (localHeightOverFloorMeters >= 0.65f) return "table_lamp";
            return "floor_lamp";
        }

        public static float[] KelvinToLinearRgb(int kelvin)
        {
            double temp = Math.Clamp(kelvin, 1500, 12000) / 100.0;
            double r, g, b;
            if (temp <= 66.0)
            {
                r = 1.0;
                g = Math.Clamp((99.4708025861 * Math.Log(Math.Max(temp, 1.0)) - 161.1195681661) / 255.0, 0.0, 1.0);
                b = temp <= 19.0
                    ? 0.0
                    : Math.Clamp((138.5177312231 * Math.Log(Math.Max(temp - 10.0, 1.0)) - 305.0447927307) / 255.0, 0.0, 1.0);
            }
            else
            {
                r = Math.Clamp((329.698727446 * Math.Pow(temp - 60.0, -0.1332047592)) / 255.0, 0.0, 1.0);
                g = Math.Clamp((288.1221695283 * Math.Pow(temp - 60.0, -0.0755148492)) / 255.0, 0.0, 1.0);
                b = 1.0;
            }
            return new[]
            {
                MathF.Round(MathF.Pow((float)r, 2.2f), 4),
                MathF.Round(MathF.Pow((float)g, 2.2f), 4),
                MathF.Round(MathF.Pow((float)b, 2.2f), 4),
            };
        }

        public static GlbWriter.LightSpec BuildFromRevitLightNode(
            Document doc,
            long elementId,
            string displayName,
            string floorTag,
            Transform worldTransform,
            LightNode node,
            int indexInElement)
        {
            XYZ org = worldTransform.Origin;
            float px = (float)org.X * FeetToMeters;
            float py = (float)org.Z * FeetToMeters;
            float pz = (float)(-org.Y) * FeetToMeters;

            // Revit light local -Z emits downward; convert into glTF Y-up direction.
            XYZ revitAim = worldTransform.OfVector(new XYZ(0, 0, -1));
            float dx = (float)revitAim.X;
            float dy = (float)revitAim.Z;
            float dz = (float)(-revitAim.Y);
            float dlen = MathF.Sqrt(dx * dx + dy * dy + dz * dz);
            if (dlen < 1e-4f) { dx = 0f; dy = -1f; dz = 0f; dlen = 1f; }
            dx /= dlen; dy /= dlen; dz /= dlen;

            string lightType = "point";
            int kelvin = 3000;
            float lumens = 1100f;
            float innerRad = 0.34f;
            float outerRad = 0.88f;
            float[]? filterColor = null;

            try
            {
                if (elementId > 0)
                {
                    ElementId eid = new ElementId(elementId);
                    LightType? lt = null;
                    try { lt = LightType.GetLightTypeFromInstance(doc, eid); } catch { }
                    if (lt == null)
                    {
                        Element? elem = doc.GetElement(eid);
                        if (elem != null)
                        {
                            ElementId typeId = elem.GetTypeId();
                            if (typeId != ElementId.InvalidElementId)
                            {
                                try { lt = LightType.GetLightType(doc, typeId); } catch { }
                            }
                        }
                    }

                    if (lt != null)
                    {
                        try
                        {
                            var dist = lt.GetLightDistribution();
                            if (dist is SpotLightDistribution spot)
                            {
                                lightType = "spot";
                                double fieldAngle = Math.Clamp(spot.SpotFieldAngle, 0.25, 2.75);
                                double beamAngle = Math.Clamp(spot.SpotBeamAngle, 0.08, fieldAngle * 0.90);
                                outerRad = (float)(fieldAngle * 0.5);
                                innerRad = (float)(beamAngle * 0.5);
                            }
                            else if (dist is HemisphericalLightDistribution)
                            {
                                lightType = "spot";
                                innerRad = 0.55f;
                                outerRad = 1.25f;
                            }
                        }
                        catch { }

                        try
                        {
                            var shape = lt.GetLightShape();
                            if (shape is LineLightShape or RectangleLightShape && lightType != "spot")
                            {
                                lightType = "area";
                            }
                        }
                        catch { }

                        try
                        {
                            var ic = lt.GetInitialColor();
                            if (ic != null)
                            {
                                kelvin = (int)Math.Clamp(Math.Round(ic.TemperatureValue), 1800, 9000);
                            }
                        }
                        catch { }

                        try
                        {
                            var cf = lt.ColorFilter;
                            if (cf != null && cf.IsValid)
                            {
                                filterColor = new[]
                                {
                                    MathF.Pow(cf.Red / 255f, 2.2f),
                                    MathF.Pow(cf.Green / 255f, 2.2f),
                                    MathF.Pow(cf.Blue / 255f, 2.2f),
                                };
                            }
                        }
                        catch { }

                        try
                        {
                            var ii = lt.GetInitialIntensity();
                            if (ii != null && ii.InitialIntensityValue > 1.0)
                            {
                                // Revit InitialIntensityValue can be in lumens/candelas/watts depending on style.
                                double v = ii.InitialIntensityValue;
                                lumens = (float)Math.Clamp(v < 250 ? v * 15.0 : v, 280.0, 5200.0);
                            }
                        }
                        catch { }
                    }
                }
            }
            catch { }

            float[] color = KelvinToLinearRgb(kelvin);
            if (filterColor != null)
            {
                float mx = MathF.Max(0.05f, MathF.Max(color[0] * filterColor[0], MathF.Max(color[1] * filterColor[1], color[2] * filterColor[2])));
                color = new[]
                {
                    MathF.Round((color[0] * filterColor[0]) / mx, 4),
                    MathF.Round((color[1] * filterColor[1]) / mx, 4),
                    MathF.Round((color[2] * filterColor[2]) / mx, 4),
                };
            }

            string category = InferCategory(displayName, lightType);
            if (category is "downlight" or "spotlight" && lightType == "point")
            {
                lightType = "spot";
            }

            return new GlbWriter.LightSpec
            {
                Id = $"revit_{elementId}_{indexInElement}",
                Name = string.IsNullOrWhiteSpace(displayName) ? $"RevitLight_{elementId}" : displayName,
                Source = "revit",
                Type = lightType,
                Category = category,
                Position = new[] { MathF.Round(px, 5), MathF.Round(py, 5), MathF.Round(pz, 5) },
                Direction = new[] { MathF.Round(dx, 5), MathF.Round(dy, 5), MathF.Round(dz, 5) },
                Color = color,
                Kelvin = kelvin,
                Lumens = MathF.Round(lumens, 1),
                Range = category is "chandelier" or "linear" ? 7.5f : 6.0f,
                InnerConeRad = MathF.Round(innerRad, 4),
                OuterConeRad = MathF.Round(outerRad, 4),
                CastShadows = category is not ("table_lamp" or "linear"),
                FloorTag = floorTag,
            };
        }

        public static GlbWriter.LightSpec BuildFallbackFromFixtureElement(
            Document doc,
            Element elem,
            string displayName,
            string floorTag,
            float worldX,
            float worldY,
            float worldZ)
        {
            int kelvin = 3000;
            float lumens = 1100f;
            string lightType = "spot";
            float innerRad = 0.36f;
            float outerRad = 0.92f;

            try
            {
                LightType? lt = LightType.GetLightTypeFromInstance(doc, elem.Id);
                if (lt != null)
                {
                    try
                    {
                        var ic = lt.GetInitialColor();
                        if (ic != null) kelvin = (int)Math.Clamp(Math.Round(ic.TemperatureValue), 1800, 9000);
                    }
                    catch { }
                    try
                    {
                        var dist = lt.GetLightDistribution();
                        if (dist is SpotLightDistribution spot)
                        {
                            lightType = "spot";
                            outerRad = (float)(Math.Clamp(spot.SpotFieldAngle, 0.25, 2.75) * 0.5);
                            innerRad = (float)(Math.Clamp(spot.SpotBeamAngle, 0.08, outerRad * 1.8) * 0.5);
                        }
                        else if (dist is SphericalLightDistribution)
                        {
                            lightType = "point";
                        }
                    }
                    catch { }
                    try
                    {
                        var ii = lt.GetInitialIntensity();
                        if (ii != null && ii.InitialIntensityValue > 1.0)
                        {
                            double v = ii.InitialIntensityValue;
                            lumens = (float)Math.Clamp(v < 250 ? v * 15.0 : v, 280.0, 5200.0);
                        }
                    }
                    catch { }
                }
            }
            catch { }

            string category = InferCategory(displayName, lightType);
            if (category is "downlight" or "spotlight" or "pendant") lightType = "spot";
            else if (category is "table_lamp" or "chandelier") lightType = "point";

            return new GlbWriter.LightSpec
            {
                Id = $"revit_fix_{elem.Id.GetId()}",
                Name = string.IsNullOrWhiteSpace(displayName) ? $"LightingFixture_{elem.Id.GetId()}" : displayName,
                Source = "revit",
                Type = lightType,
                Category = category,
                Position = new[] { MathF.Round(worldX, 5), MathF.Round(worldY, 5), MathF.Round(worldZ, 5) },
                Direction = new[] { 0f, -1f, 0f },
                Color = KelvinToLinearRgb(kelvin),
                Kelvin = kelvin,
                Lumens = MathF.Round(lumens, 1),
                Range = category is "chandelier" or "linear" ? 7.5f : 6.0f,
                InnerConeRad = MathF.Round(innerRad, 4),
                OuterConeRad = MathF.Round(outerRad, 4),
                CastShadows = category is not ("table_lamp" or "linear"),
                FloorTag = floorTag,
            };
        }
    }
}
