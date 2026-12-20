using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Autodesk.Revit.DB;
using Autodesk.Revit.DB.Visual;

namespace LumenRevitExporter
{
    /// <summary>
    /// Extracts Revit MaterialNode + AppearanceAssetElement PBR attributes and textures,
    /// resizes images with WPF to mobile-friendly dimensions, and deduplicates them in GlbWriter.
    /// </summary>
    internal sealed class RevitAppearanceMaterialExtractor
    {
        private readonly GlbWriter _glb;
        private readonly int _maxTextureDimension;
        private readonly bool _preferJpegTextures;
        private readonly List<string> _textureSearchRoots;

        private readonly Dictionary<string, int> _materialCache = new(StringComparer.Ordinal);
        private readonly Dictionary<string, int> _texturePathCache = new(StringComparer.OrdinalIgnoreCase);

        public int ExtractedMaterialsCount => _materialCache.Count;
        public int ExtractedTexturesCount => _texturePathCache.Count;

        public RevitAppearanceMaterialExtractor(
            GlbWriter glb,
            Document rootDocument,
            int maxTextureDimension = 1024,
            bool preferJpegTextures = true)
        {
            _glb = glb;
            _maxTextureDimension = Math.Clamp(maxTextureDimension, 256, 4096);
            _preferJpegTextures = preferJpegTextures;
            _textureSearchRoots = BuildTextureSearchRoots(rootDocument);
        }

        public int GetOrCreateMaterial(Document doc, MaterialNode node)
        {
            long matId = node.MaterialId.GetId();
            string cacheKey = $"{doc.PathName ?? doc.Title}|{matId}|" +
                              $"{node.Color.Red}:{node.Color.Green}:{node.Color.Blue}|" +
                              $"{node.Transparency:F2}|{node.Smoothness}|{node.Glossiness}";

            if (_materialCache.TryGetValue(cacheKey, out int cached))
            {
                return cached;
            }

            Material? revitMaterial = matId > 0 ? doc.GetElement(node.MaterialId) as Material : null;
            string matName = revitMaterial?.Name ?? (matId > 0 ? $"RevitMat_{matId}" : "DefaultMaterial");

            float r = node.Color.IsValid ? node.Color.Red / 255f : 0.82f;
            float g = node.Color.IsValid ? node.Color.Green / 255f : 0.82f;
            float b = node.Color.IsValid ? node.Color.Blue / 255f : 0.82f;

            // Convert sRGB color byte to linear factor for glTF 2.0 baseColorFactor.
            float lr = SrgbToLinear(r);
            float lg = SrgbToLinear(g);
            float lb = SrgbToLinear(b);
            float alpha = Math.Clamp(1.0f - (float)node.Transparency, 0.02f, 1.0f);

            // Base PBR heuristics from MaterialNode (Revit default Smoothness is often inflated on walls/masonry).
            float roughness = node.Smoothness > 0
                ? Math.Clamp(1.0f - (node.Smoothness / 100.0f) * 0.58f, 0.24f, 0.96f)
                : 0.84f;
            float metallic = 0.0f;
            bool? explicitIsMetal = null;
            float[]? emissive = null;
            int? baseColorTexIdx = null;
            int? normalTexIdx = null;
            bool doubleSided = alpha < 0.99f;

            // Inspect AppearanceAssetElement for rich BIM textures & PBR properties.
            Asset? appearanceAsset = TryGetAppearanceAsset(doc, node, revitMaterial);
            if (appearanceAsset != null)
            {
                var hints = ParseAppearanceAsset(appearanceAsset);
                if (hints.DiffuseColor is { } dc)
                {
                    lr = SrgbToLinear(dc[0]);
                    lg = SrgbToLinear(dc[1]);
                    lb = SrgbToLinear(dc[2]);
                }
                if (hints.ExplicitIsMetal.HasValue)
                {
                    explicitIsMetal = hints.ExplicitIsMetal.Value;
                    metallic = hints.ExplicitIsMetal.Value ? 0.90f : 0.0f;
                }
                else if (hints.Metallic.HasValue)
                {
                    metallic = hints.Metallic.Value;
                }
                if (hints.Roughness.HasValue)
                {
                    roughness = hints.Roughness.Value;
                }
                if (hints.Transparency.HasValue)
                {
                    alpha = Math.Clamp(1.0f - hints.Transparency.Value, 0.02f, 1.0f);
                }
                if (hints.EmissiveFactor != null)
                {
                    emissive = hints.EmissiveFactor;
                }

                if (!string.IsNullOrWhiteSpace(hints.DiffuseTexturePath))
                {
                    baseColorTexIdx = TryLoadAndAddTexture(hints.DiffuseTexturePath!, forcePng: alpha < 0.99f);
                    if (baseColorTexIdx.HasValue)
                    {
                        // When a diffuse texture is bound, keep baseColorFactor near white so texture albedo dominates.
                        lr = 1.0f;
                        lg = 1.0f;
                        lb = 1.0f;
                    }
                }

                if (!string.IsNullOrWhiteSpace(hints.BumpTexturePath))
                {
                    normalTexIdx = TryLoadNormalFromBump(hints.BumpTexturePath!);
                }
            }

            // Token-based semantic classification (avoids substring bugs like "Fiberglass",
            // "Wall - Metal Stud", "Concrete - Steel Troweled", "Glazed Brick", "Painted Aluminum").
            var tokens = TokenizeName(matName);
            bool hasDielectricSubstrate = HasAnyToken(tokens, DielectricSubstrateWords);
            bool hasPaintOrCoat = HasAnyToken(tokens, PaintedOrCoatedWords);
            bool hasColoredPanelOrClad = HasAnyToken(tokens, ArchitecturalCladPanelWords) ||
                (HasAnyToken(tokens, BareMetalWords) && HasAnyToken(tokens, ColorModifierWords));
            bool isRusted = tokens.Contains("rust") || tokens.Contains("rusted") || tokens.Contains("weathered") || tokens.Contains("corten");
            bool isAnodizedRough = tokens.Contains("anodized") && (tokens.Contains("rough") || tokens.Contains("matte") || tokens.Contains("satin"));
            bool hasGlassToken = HasAnyToken(tokens, GlassWords) && !HasAnyToken(tokens, GlassExclusionWords);
            bool hasMetalToken = HasAnyToken(tokens, BareMetalWords);

            if (alpha < 0.98f || (hasGlassToken && !hasDielectricSubstrate))
            {
                // Keep architectural glazing clearly visible in PBR viewers (avoid 0.02..0.05 invisible glass).
                alpha = Math.Clamp(alpha, 0.28f, 0.48f);
                roughness = Math.Min(roughness, 0.14f);
                metallic = 0.0f;
                doubleSided = true;
            }
            else if (isRusted)
            {
                // Oxidized / rusted steel is matte iron oxide, not shiny chrome.
                metallic = 0.15f;
                roughness = Math.Max(roughness, 0.86f);
            }
            else if (isAnodizedRough)
            {
                metallic = 0.28f;
                roughness = Math.Max(roughness, 0.58f);
            }
            else if (hasDielectricSubstrate || hasPaintOrCoat || hasColoredPanelOrClad || explicitIsMetal == false)
            {
                // Plain walls, plaster, concrete, brick, stone, wood, painted/cladded facade panels
                // (e.g. "Metal Panels - White", "Aluminum Clad (Orange)", "Metal Parapet - White")
                // are coated architectural dielectrics (metallic = 0.0), not mirror chrome.
                metallic = 0.0f;
                if (hasDielectricSubstrate)
                {
                    bool isWood = HasAnyToken(tokens, WoodWords);
                    bool isCeramic = HasAnyToken(tokens, GlossyMineralWords);
                    if (isCeramic)
                    {
                        roughness = Math.Clamp(roughness, 0.22f, 0.65f);
                    }
                    else if (isWood)
                    {
                        roughness = Math.Clamp(roughness, 0.44f, 0.86f);
                    }
                    else
                    {
                        // Matte architectural masonry/plaster/wall/concrete/fabric/roof: never shiny plastic.
                        roughness = Math.Max(roughness, 0.78f);
                    }
                }
                else
                {
                    roughness = Math.Max(roughness, 0.58f);
                }
            }
            else if (explicitIsMetal != false && metallic < 0.15f && hasMetalToken)
            {
                metallic = 0.86f;
                roughness = Math.Clamp(roughness, 0.24f, 0.48f);
            }
            else if (metallic >= 0.45f)
            {
                roughness = Math.Clamp(roughness, 0.22f, 0.52f);
            }

            string alphaMode = alpha < 0.99f ? "BLEND" : "OPAQUE";
            int matIndex = _glb.AddMaterial(new GlbWriter.MaterialSpec
            {
                Name = matName,
                BaseColorFactor = new[] { lr, lg, lb, alpha },
                MetallicFactor = metallic,
                RoughnessFactor = roughness,
                BaseColorTextureIndex = baseColorTexIdx,
                NormalTextureIndex = normalTexIdx,
                EmissiveFactor = emissive,
                AlphaMode = alphaMode,
                DoubleSided = doubleSided,
            });

            _materialCache[cacheKey] = matIndex;
            return matIndex;
        }

        private static Asset? TryGetAppearanceAsset(Document doc, MaterialNode node, Material? mat)
        {
            try
            {
                if (node.HasOverriddenAppearance)
                {
                    return node.GetAppearanceOverride();
                }
                Asset direct = node.GetAppearance();
                if (direct != null)
                {
                    return direct;
                }
                if (mat != null && mat.AppearanceAssetId != ElementId.InvalidElementId)
                {
                    var elem = doc.GetElement(mat.AppearanceAssetId) as AppearanceAssetElement;
                    return elem?.GetRenderingAsset();
                }
            }
            catch
            {
                // Non-fatal: fall back to basic MaterialNode color/smoothness.
            }
            return null;
        }

        private static readonly Regex TokenRegex = new(@"[\p{L}]+", RegexOptions.Compiled);

        private static readonly HashSet<string> GlassWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "glass", "glazing", "windowglass", "verre", "shisha", "oyna", "стекло",
        };

        private static readonly HashSet<string> GlassExclusionWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "fiber", "fibre", "fiberglass", "wool", "brick", "tile", "block", "concrete",
            "gfrc", "frame", "mullion", "sill", "trim", "handle", "paint", "glazed", "ceramic",
        };

        private static readonly HashSet<string> BareMetalWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "steel", "stainless", "aluminum", "aluminium", "chrome", "chromium",
            "brass", "bronze", "copper", "iron", "titanium", "zinc", "nickel", "galvanized",
            "metal", "metallic", "metall", "polat", "temir", "xrom", "сталь", "металл", "хром", "алюминий",
        };

        private static readonly HashSet<string> DielectricSubstrateWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "wall", "devor", "стена", "plaster", "stucco", "gypsum", "drywall", "suvoq", "штукатурка",
            "concrete", "cement", "beton", "бетон", "цемент", "screed", "render", "mortar",
            "brick", "masonry", "block", "cmu", "gisht", "кирпич", "stone", "granite", "marble",
            "travertine", "limestone", "slate", "terrazzo", "tosh", "marmar", "камень", "мрамор", "гранит",
            "asphalt", "asfalt", "tarmac", "paving", "paver", "sidewalk", "gravel", "sand", "soil", "earth",
            "grass", "lawn", "turf", "roof", "membrane", "insulation", "wool", "carpet", "rug", "fabric",
            "cloth", "linen", "velvet", "cotton", "leather", "wood", "oak", "walnut", "pine", "timber",
            "plywood", "laminate", "veneer", "parquet", "yogoch", "дерево", "ceramic", "porcelain", "tile",
            "kafel", "keramika", "плитка", "stud", "lath", "board", "backing", "sheathing", "ceiling",
            "shift", "потолок", "plastic", "pvc", "vinyl", "rubber", "gasket", "silicone", "sealant",
        };

        private static readonly HashSet<string> WoodWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "wood", "oak", "walnut", "pine", "ash", "teak", "timber", "plywood", "laminate",
            "veneer", "parquet", "hardwood", "yogoch", "дерево", "дуб", "орех", "паркет", "ламинат",
        };

        private static readonly HashSet<string> GlossyMineralWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "ceramic", "porcelain", "glazed", "marble", "polished", "terrazzo", "kafel", "keramika",
        };

        private static readonly HashSet<string> PaintedOrCoatedWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "paint", "painted", "coat", "coated", "coating", "powder", "enamel", "primer",
            "finish", "matte", "flat", "eggshell", "satin", "boyoq", "краска",
        };

        private static readonly HashSet<string> ArchitecturalCladPanelWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "clad", "cladding", "panel", "panels", "parapet", "facade", "fasad", "siding",
            "fascia", "soffit", "canopy", "spandrel", "door", "eshik", "brindle", "acm",
        };

        private static readonly HashSet<string> ColorModifierWords = new(StringComparer.OrdinalIgnoreCase)
        {
            "white", "black", "grey", "gray", "brown", "orange", "red", "blue", "green",
            "yellow", "beige", "tan", "cream", "ivory", "charcoal", "dark", "light",
        };

        private static HashSet<string> TokenizeName(string name)
        {
            var set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (string.IsNullOrWhiteSpace(name)) return set;
            foreach (Match m in TokenRegex.Matches(name))
            {
                if (m.Success) set.Add(m.Value);
            }
            return set;
        }

        private static bool HasAnyToken(HashSet<string> tokens, HashSet<string> lookup)
        {
            foreach (string t in tokens)
            {
                if (lookup.Contains(t)) return true;
            }
            return false;
        }

        private sealed class AppearanceHints
        {
            public float[]? DiffuseColor;
            public float? Metallic;
            public bool? ExplicitIsMetal;
            public float? Roughness;
            public float? Transparency;
            public float[]? EmissiveFactor;
            public string? DiffuseTexturePath;
            public string? BumpTexturePath;
        }

        private static AppearanceHints ParseAppearanceAsset(Asset asset)
        {
            var hints = new AppearanceHints();
            bool isSelfIllum = false;
            double selfIllumLum = 0.0;
            bool isGenericMetalSchema = false;

            // Revit appearance asset names often encode the schema type (e.g. "Metal-002", "WallPaint", "Concrete").
            string schema = asset.Name?.Trim().ToLowerInvariant() ?? string.Empty;
            if (schema.StartsWith("metal", StringComparison.Ordinal) &&
                !schema.Contains("paint", StringComparison.Ordinal) &&
                !schema.Contains("stud", StringComparison.Ordinal) &&
                !schema.Contains("lath", StringComparison.Ordinal))
            {
                isGenericMetalSchema = true;
            }

            for (int i = 0; i < asset.Size; i++)
            {
                AssetProperty prop = asset.Get(i);
                string propName = prop.Name ?? string.Empty;
                string lower = propName.ToLowerInvariant();

                if (lower is "generic_diffuse" or "opaque_albedo" or "metal_color" or "wood_color" or "hardwood_color" or
                    "wallpaint_color" or "concrete_color" or "masonrycmu_color" or "brick_color" or "stone_color" or
                    "ceramic_color" or "plasticvinyl_color" or "glazing_color" or "solidglass_color")
                {
                    if (TryExtractColor(prop, out float[] col))
                    {
                        hints.DiffuseColor = col;
                    }
                    string? connectedTex = ExtractConnectedBitmapPath(prop);
                    if (!string.IsNullOrWhiteSpace(connectedTex))
                    {
                        hints.DiffuseTexturePath ??= connectedTex;
                    }
                }
                else if (lower is "generic_bump_map" or "opaque_bump_map" or "wood_bump_map" or "hardwood_bump_map" or
                         "concrete_bump_map" or "masonrycmu_bump_map" or "stone_bump_map" or "ceramic_bump_map" or
                         "wallpaint_bump_map")
                {
                    string? bumpTex = ExtractConnectedBitmapPath(prop);
                    if (!string.IsNullOrWhiteSpace(bumpTex))
                    {
                        hints.BumpTexturePath ??= bumpTex;
                    }
                }
                else if (lower is "generic_glossiness" or "metal_glossiness" or "hardwood_glossiness" or
                         "ceramic_glossiness" or "stone_glossiness" or "plasticvinyl_glossiness")
                {
                    if (prop is AssetPropertyDouble d)
                    {
                        float gloss = Math.Clamp((float)d.Value, 0.0f, 1.0f);
                        hints.Roughness = Math.Clamp(1.0f - gloss * 0.78f, 0.14f, 0.96f);
                    }
                }
                else if (lower is "generic_roughness" or "opaque_roughness")
                {
                    if (prop is AssetPropertyDouble d)
                    {
                        hints.Roughness = Math.Clamp((float)d.Value, 0.10f, 0.98f);
                    }
                }
                else if (lower is "wallpaint_finish" or "masonrycmu_finish" or "concrete_finish")
                {
                    if (prop is AssetPropertyInteger intProp && !hints.Roughness.HasValue)
                    {
                        // Revit WallPaint/Masonry finish enum: 0=Flat/Matte, 1=Eggshell, 2=Platinum/Satin, 3=Semi-gloss, 4=Gloss
                        hints.Roughness = intProp.Value switch
                        {
                            0 => 0.92f,
                            1 => 0.84f,
                            2 => 0.72f,
                            3 => 0.56f,
                            4 => 0.38f,
                            _ => 0.86f,
                        };
                    }
                }
                else if (lower is "generic_is_metal")
                {
                    if (prop is AssetPropertyBoolean b)
                    {
                        hints.ExplicitIsMetal = b.Value;
                        hints.Metallic = b.Value ? 0.90f : 0.0f;
                    }
                }
                else if (lower is "generic_transparency" or "glazing_transmittance")
                {
                    if (prop is AssetPropertyDouble d)
                    {
                        hints.Transparency = Math.Clamp((float)d.Value, 0.0f, 0.96f);
                    }
                }
                else if (lower is "generic_is_self_illum")
                {
                    if (prop is AssetPropertyBoolean b)
                    {
                        isSelfIllum = b.Value;
                    }
                }
                else if (lower is "generic_self_illum_luminance")
                {
                    if (prop is AssetPropertyDouble d)
                    {
                        selfIllumLum = d.Value;
                    }
                }
                else if (prop.NumberOfConnectedProperties > 0 && hints.DiffuseTexturePath == null &&
                         (lower.Contains("diffuse") || lower.Contains("albedo") || lower.Contains("color")))
                {
                    string? tex = ExtractConnectedBitmapPath(prop);
                    if (!string.IsNullOrWhiteSpace(tex))
                    {
                        hints.DiffuseTexturePath = tex;
                    }
                }
            }

            if (isGenericMetalSchema && !hints.ExplicitIsMetal.HasValue)
            {
                hints.Metallic = 0.88f;
            }
            if (isSelfIllum && selfIllumLum > 10.0)
            {
                hints.EmissiveFactor ??= new[] { 1.0f, 0.95f, 0.85f };
            }

            return hints;
        }

        private static bool TryExtractColor(AssetProperty prop, out float[] rgb)
        {
            rgb = Array.Empty<float>();
            if (prop is AssetPropertyDoubleArray4d c4)
            {
                var list = c4.GetValueAsDoubles();
                if (list.Count >= 3)
                {
                    rgb = new[]
                    {
                        Math.Clamp((float)list[0], 0f, 1f),
                        Math.Clamp((float)list[1], 0f, 1f),
                        Math.Clamp((float)list[2], 0f, 1f),
                    };
                    return true;
                }
            }
            return false;
        }

        private static string? ExtractConnectedBitmapPath(AssetProperty prop)
        {
            try
            {
                for (int i = 0; i < prop.NumberOfConnectedProperties; i++)
                {
                    AssetProperty? connected = prop.GetConnectedProperty(i);
                    if (connected is Asset subAsset)
                    {
                        for (int j = 0; j < subAsset.Size; j++)
                        {
                            AssetProperty subProp = subAsset.Get(j);
                            if (subProp.Name.Equals("unifiedbitmap_Bitmap", StringComparison.OrdinalIgnoreCase) &&
                                subProp is AssetPropertyString bitmapStr &&
                                !string.IsNullOrWhiteSpace(bitmapStr.Value))
                            {
                                // UnifiedBitmap can contain pipe-delimited relative paths.
                                return bitmapStr.Value.Split('|')[0].Trim();
                            }
                        }
                    }
                }
            }
            catch
            {
                // Ignore schema access glitches.
            }
            return null;
        }

        private int? TryLoadAndAddTexture(string rawPath, bool forcePng)
        {
            string? resolved = ResolveTextureFile(rawPath);
            if (resolved == null)
            {
                return null;
            }

            string key = $"{resolved}|png={forcePng}|dim={_maxTextureDimension}";
            if (_texturePathCache.TryGetValue(key, out int existing))
            {
                return existing;
            }

            try
            {
                BitmapSource bitmap = LoadBitmap(resolved);
                bitmap = ResizeBitmapIfNeeded(bitmap, _maxTextureDimension);

                bool encodePng = forcePng || !_preferJpegTextures || HasNonOpaqueAlpha(bitmap);
                byte[] encoded = EncodeBitmap(bitmap, encodePng);
                string mime = encodePng ? "image/png" : "image/jpeg";
                int idx = _glb.AddTexture(encoded, mime, Path.GetFileNameWithoutExtension(resolved));
                _texturePathCache[key] = idx;
                return idx;
            }
            catch
            {
                return null;
            }
        }

        private int? TryLoadNormalFromBump(string rawPath)
        {
            string? resolved = ResolveTextureFile(rawPath);
            if (resolved == null)
            {
                return null;
            }

            string key = $"NORMAL|{resolved}|dim={Math.Min(_maxTextureDimension, 512)}";
            if (_texturePathCache.TryGetValue(key, out int existing))
            {
                return existing;
            }

            try
            {
                BitmapSource src = LoadBitmap(resolved);
                src = ResizeBitmapIfNeeded(src, Math.Min(_maxTextureDimension, 512));
                var bgra = new FormatConvertedBitmap(src, PixelFormats.Bgra32, null, 0);
                int w = bgra.PixelWidth;
                int h = bgra.PixelHeight;
                if (w < 4 || h < 4)
                {
                    return null;
                }

                byte[] pixels = new byte[w * h * 4];
                bgra.CopyPixels(pixels, w * 4, 0);

                // Tileable Sobel height-to-normal tangent-space conversion (glTF OpenGL Y-up convention).
                byte[] normalBytes = new byte[w * h * 4];
                const float strength = 1.35f;
                for (int y = 0; y < h; y++)
                {
                    int ym = (y - 1 + h) % h;
                    int yp = (y + 1) % h;
                    for (int x = 0; x < w; x++)
                    {
                        int xm = (x - 1 + w) % w;
                        int xp = (x + 1) % w;

                        float hL = Luminance(pixels, (y * w + xm) * 4);
                        float hR = Luminance(pixels, (y * w + xp) * 4);
                        float hU = Luminance(pixels, (ym * w + x) * 4);
                        float hD = Luminance(pixels, (yp * w + x) * 4);

                        float dx = (hL - hR) * strength;
                        float dy = (hD - hU) * strength; // OpenGL Y-up: bottom sample minus top sample.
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
                byte[] encoded = EncodeBitmap(normalBmp, encodePng: true);
                int idx = _glb.AddTexture(encoded, "image/png", Path.GetFileNameWithoutExtension(resolved) + "_nrm");
                _texturePathCache[key] = idx;
                return idx;
            }
            catch
            {
                return null;
            }
        }

        private string? ResolveTextureFile(string rawPath)
        {
            string cleaned = rawPath.Replace('/', Path.DirectorySeparatorChar).Trim('"');
            if (File.Exists(cleaned))
            {
                return cleaned;
            }

            string fileName = Path.GetFileName(cleaned);
            foreach (string root in _textureSearchRoots)
            {
                if (!Directory.Exists(root))
                {
                    continue;
                }
                string candidate = Path.Combine(root, cleaned);
                if (File.Exists(candidate))
                {
                    return candidate;
                }
                string byName = Path.Combine(root, fileName);
                if (File.Exists(byName))
                {
                    return byName;
                }
            }
            return null;
        }

        private static List<string> BuildTextureSearchRoots(Document doc)
        {
            var roots = new List<string>();
            if (!string.IsNullOrWhiteSpace(doc.PathName))
            {
                string? dir = Path.GetDirectoryName(doc.PathName);
                if (!string.IsNullOrEmpty(dir))
                {
                    roots.Add(dir);
                }
            }

            string commonFiles = Environment.GetFolderPath(Environment.SpecialFolder.CommonProgramFiles);
            roots.Add(Path.Combine(commonFiles, "Autodesk Shared", "Materials", "Textures", "3", "Mats"));
            roots.Add(Path.Combine(commonFiles, "Autodesk Shared", "Materials", "Textures", "2", "Mats"));
            roots.Add(Path.Combine(commonFiles, "Autodesk Shared", "Materials", "Textures", "1", "Mats"));
            roots.Add(@"C:\Program Files (x86)\Common Files\Autodesk Shared\Materials\Textures\3\Mats");
            roots.Add(@"C:\Program Files (x86)\Common Files\Autodesk Shared\Materials\Textures\2\Mats");
            roots.Add(@"C:\Program Files (x86)\Common Files\Autodesk Shared\Materials\Textures\1\Mats");

            return roots.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        }

        private static BitmapSource LoadBitmap(string path)
        {
            using var fs = File.OpenRead(path);
            var decoder = BitmapDecoder.Create(fs, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
            BitmapSource frame = decoder.Frames[0];
            frame.Freeze();
            return frame;
        }

        private static BitmapSource ResizeBitmapIfNeeded(BitmapSource src, int maxDim)
        {
            int maxSide = Math.Max(src.PixelWidth, src.PixelHeight);
            if (maxSide <= maxDim)
            {
                return src;
            }
            double scale = (double)maxDim / maxSide;
            var transformed = new TransformedBitmap(src, new ScaleTransform(scale, scale));
            transformed.Freeze();
            return transformed;
        }

        private static byte[] EncodeBitmap(BitmapSource bitmap, bool encodePng)
        {
            BitmapEncoder encoder = encodePng
                ? new PngBitmapEncoder()
                : new JpegBitmapEncoder { QualityLevel = 84 };
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            using var ms = new MemoryStream();
            encoder.Save(ms);
            return ms.ToArray();
        }

        private static bool HasNonOpaqueAlpha(BitmapSource bmp)
        {
            if (bmp.Format != PixelFormats.Bgra32 &&
                bmp.Format != PixelFormats.Pbgra32 &&
                bmp.Format != PixelFormats.Rgba128Float)
            {
                return false;
            }
            try
            {
                var bgra = bmp.Format == PixelFormats.Bgra32
                    ? bmp
                    : new FormatConvertedBitmap(bmp, PixelFormats.Bgra32, null, 0);
                int w = bgra.PixelWidth;
                int h = bgra.PixelHeight;
                int stride = w * 4;
                byte[] pixels = new byte[h * stride];
                bgra.CopyPixels(pixels, stride, 0);
                int stepY = Math.Max(1, h / 64);
                int stepX = Math.Max(1, w / 64);
                for (int y = 0; y < h; y += stepY)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x += stepX)
                    {
                        if (pixels[row + x * 4 + 3] < 252) return true;
                    }
                }
                return false;
            }
            catch
            {
                return false;
            }
        }

        private static float Luminance(byte[] bgra, int offset)
        {
            return (0.114f * bgra[offset] + 0.587f * bgra[offset + 1] + 0.299f * bgra[offset + 2]) / 255.0f;
        }

        private static float SrgbToLinear(float c)
        {
            return c <= 0.04045f ? c / 12.92f : MathF.Pow((c + 0.055f) / 1.055f, 2.4f);
        }
    }
}
