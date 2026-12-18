#include "lumen_native_ops.h"
#include <jni.h>
#include <android/log.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#define LOGI_ZF(...) __android_log_print(ANDROID_LOG_INFO, "LumenZFight", __VA_ARGS__)

namespace {

struct Vec3 {
    double x, y, z;
};

struct Vec2 {
    double x, y;
};

inline Vec3 sub(const Vec3& a, const Vec3& b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3 add(const Vec3& a, const Vec3& b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec3 mul(const Vec3& a, double s) { return {a.x * s, a.y * s, a.z * s}; }
inline double dot(const Vec3& a, const Vec3& b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline Vec3 cross(const Vec3& a, const Vec3& b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
inline double lenSq(const Vec3& a) { return a.x * a.x + a.y * a.y + a.z * a.z; }

inline Vec3 canonicalizeNormal(const Vec3& n) {
    if (n.y < -1e-4 ||
        (std::abs(n.y) <= 1e-4 && n.x < -1e-4) ||
        (std::abs(n.y) <= 1e-4 && std::abs(n.x) <= 1e-4 && n.z < 0.0)) {
        return {-n.x, -n.y, -n.z};
    }
    return n;
}

struct PosKey {
    int32_t x, y, z;
    bool operator==(const PosKey& o) const { return x == o.x && y == o.y && z == o.z; }
};

struct PosKeyHash {
    size_t operator()(const PosKey& k) const {
        uint64_t h = static_cast<uint32_t>(k.x) * 73856093ULL ^
                     static_cast<uint32_t>(k.y) * 19349663ULL ^
                     static_cast<uint32_t>(k.z) * 83492791ULL;
        return static_cast<size_t>(h);
    }
};

static inline bool posKeyLess(const PosKey& l, const PosKey& r) {
    if (l.x != r.x) return l.x < r.x;
    if (l.y != r.y) return l.y < r.y;
    return l.z < r.z;
}

static inline PosKey quantizePos(double x, double y, double z, double invGrid) {
    return {
        static_cast<int32_t>(std::llround(x * invGrid)),
        static_cast<int32_t>(std::llround(y * invGrid)),
        static_cast<int32_t>(std::llround(z * invGrid))
    };
}

// Cube-face octahedral normal cell (face 0..5, gu 0..4, gv 0..4).
// Odd 5x5 grid centers axis-aligned (+-X, +-Y, +-Z) normals strictly inside cell (2,2),
// with +/-0.20 half-width > sin(acos(0.985))=0.1726 so axis-aligned faces need zero cross-cell probes!
static void normalToCell(const Vec3& n, int& face, int& gu, int& gv, bool& nearEdgeU, bool& nearEdgeV) {
    double ax = std::abs(n.x), ay = std::abs(n.y), az = std::abs(n.z);
    double u = 0.0, v = 0.0;
    if (ax >= ay && ax >= az) {
        face = n.x >= 0.0 ? 0 : 1;
        double inv = 1.0 / std::max(ax, 1e-12);
        u = n.y * inv;
        v = n.z * inv;
    } else if (ay >= ax && ay >= az) {
        face = n.y >= 0.0 ? 2 : 3;
        double inv = 1.0 / std::max(ay, 1e-12);
        u = n.x * inv;
        v = n.z * inv;
    } else {
        face = n.z >= 0.0 ? 4 : 5;
        double inv = 1.0 / std::max(az, 1e-12);
        u = n.x * inv;
        v = n.y * inv;
    }
    double su = (u * 0.5 + 0.5) * 5.0;
    double sv = (v * 0.5 + 0.5) * 5.0;
    gu = std::clamp(static_cast<int>(std::floor(su)), 0, 4);
    gv = std::clamp(static_cast<int>(std::floor(sv)), 0, 4);
    double fu = su - gu;
    double fv = sv - gv;
    // Margin: dot>=0.985 => delta <= ~0.174 in [-1,1] => ~0.435 in [0,5] cell units.
    nearEdgeU = (fu < 0.44 || fu > 0.56);
    nearEdgeV = (fv < 0.44 || fv > 0.56);
}

static inline uint64_t packPlaneKey(int face, int gu, int gv, int32_t dBin) {
    uint64_t nCode = static_cast<uint64_t>((face * 25) + (gu * 5) + gv);
    uint64_t db = static_cast<uint32_t>(dBin);
    return (nCode << 32) | db;
}

static void buildPlaneBasis(const Vec3& n, Vec3& e1, Vec3& e2) {
    Vec3 up = (std::abs(n.y) < 0.9) ? Vec3{0.0, 1.0, 0.0} : Vec3{1.0, 0.0, 0.0};
    e1 = cross(up, n);
    double l1 = std::sqrt(lenSq(e1));
    if (l1 > 1e-12) e1 = mul(e1, 1.0 / l1);
    e2 = cross(n, e1);
}

// Clips convex polygon `poly` against half-plane (p - a) x (b - a) <= 0 (CCW inside).
static double clippedTriangleOverlapArea(const Vec2 a[3], const Vec2 b[3]) {
    auto polyArea2 = [](const Vec2* p, int n) -> double {
        double s = 0.0;
        for (int i = 0; i < n; ++i) {
            int j = (i + 1) % n;
            s += p[i].x * p[j].y - p[j].x * p[i].y;
        }
        return std::abs(s) * 0.5;
    };

    // Ensure CCW winding for clipper triangle a[3].
    double areaA2 = (a[1].x - a[0].x) * (a[2].y - a[0].y) - (a[1].y - a[0].y) * (a[2].x - a[0].x);
    Vec2 clipTri[3] = {a[0], a[1], a[2]};
    if (areaA2 < 0.0) std::swap(clipTri[1], clipTri[2]);

    Vec2 poly[12] = {b[0], b[1], b[2]};
    int polyN = 3;
    Vec2 nextPoly[12];

    for (int e = 0; e < 3; ++e) {
        if (polyN < 3) return 0.0;
        const Vec2& p0 = clipTri[e];
        const Vec2& p1 = clipTri[(e + 1) % 3];
        double ex = p1.x - p0.x, ey = p1.y - p0.y;
        auto inside = [&](const Vec2& q) {
            return ex * (q.y - p0.y) - ey * (q.x - p0.x) >= -1e-9;
        };
        auto intersect = [&](const Vec2& s, const Vec2& d) -> Vec2 {
            double ds = ex * (s.y - p0.y) - ey * (s.x - p0.x);
            double dd = ex * (d.y - p0.y) - ey * (d.x - p0.x);
            double denom = ds - dd;
            if (std::abs(denom) < 1e-12) return s;
            double t = ds / denom;
            return {s.x + t * (d.x - s.x), s.y + t * (d.y - s.y)};
        };

        int outN = 0;
        Vec2 prev = poly[polyN - 1];
        bool prevIn = inside(prev);
        for (int i = 0; i < polyN; ++i) {
            Vec2 cur = poly[i];
            bool curIn = inside(cur);
            if (curIn) {
                if (!prevIn && outN < 12) nextPoly[outN++] = intersect(prev, cur);
                if (outN < 12) nextPoly[outN++] = cur;
            } else if (prevIn && outN < 12) {
                nextPoly[outN++] = intersect(prev, cur);
            }
            prev = cur;
            prevIn = curIn;
        }
        polyN = outN;
        for (int i = 0; i < polyN; ++i) poly[i] = nextPoly[i];
    }

    if (polyN < 3) return 0.0;
    return polyArea2(poly, polyN);
}

struct TriRec {
    int32_t bucket;
    int32_t localTriIdx;
    int32_t patchId = -1;
    int32_t v[3];
    int32_t posId[3];
    Vec3 p[3];
    Vec3 n;
    Vec3 canonN;
    Vec3 centroid;
    double d;
    double canonD;
    double area;
    float minX, minY, minZ;
    float maxX, maxY, maxZ;
};

struct PatchRec {
    int32_t bucket = 0;
    int32_t triCount = 0;
    int32_t firstTri = -1;
    double totalArea = 0.0;
    Vec3 canonN{0.0, 1.0, 0.0};
    Vec3 avgN{0.0, 1.0, 0.0};
    Vec3 centroid{0.0, 0.0, 0.0};
    double origD = 0.0;
};

} // namespace

/**
 * Resolves exact coplanar duplicate triangles and partial coplanar Z-fighting overlays
 * across all material buckets of a consolidated scene using connected coplanar patch
 * grouping and DAG topological layering.
 *
 * Packet layout IN (little-endian):
 *   int32 numBuckets
 *   For each bucket b = 0..numBuckets-1:
 *     int32 vertexCount
 *     int32 indexCount
 *     int32 priority (0=matte, 1=metal/satin, 2=textured/decal, 3=glass/blend)
 *     int32 doubleSided (0 or 1)
 *     float pos[vertexCount * 3]
 *     int32 idx[indexCount]
 *
 * Packet layout OUT:
 *   int32 removedDuplicateCount
 *   int32 shiftedVertexCount
 *   For each bucket b = 0..numBuckets-1:
 *     int32 outVertexCount (same as input vertexCount)
 *     int32 outIndexCount (<= input indexCount, after exact duplicate drop)
 *     float outPos[outVertexCount * 3]
 *     int32 outIdx[outIndexCount]
 */
std::vector<uint8_t> lumenNativeResolveZFightingPacket(
    const uint8_t* ptr,
    size_t len) {

    if (!ptr || len < 4) return {};
    const uint8_t* endPtr = ptr + len;

    auto readI32 = [&](int32_t& out) -> bool {
        if (ptr + 4 > endPtr) return false;
        std::memcpy(&out, ptr, 4);
        ptr += 4;
        return true;
    };

    int32_t numBuckets = 0;
    if (!readI32(numBuckets) || numBuckets <= 0 || numBuckets > 256) {
        return {};
    }

    struct BucketIn {
        int32_t V = 0;
        int32_t I = 0;
        int32_t prio = 0;
        int32_t doubleSided = 0;
        std::vector<float> pos;
        std::vector<int32_t> idx;
        std::vector<int32_t> vertToPos;
        std::vector<Vec3> spatialPositions;
        double totalArea = 0.0;
        std::vector<uint8_t> triKeep;
    };

    std::vector<BucketIn> buckets(numBuckets);
    constexpr double kWeldInv = 2500.0; // 0.4 mm

    double gMinX = 1e30, gMinY = 1e30, gMinZ = 1e30;
    double gMaxX = -1e30, gMaxY = -1e30, gMaxZ = -1e30;

    for (int32_t b = 0; b < numBuckets; ++b) {
        BucketIn& bk = buckets[b];
        if (!readI32(bk.V) || !readI32(bk.I) || !readI32(bk.prio) || !readI32(bk.doubleSided)) {
            return {};
        }
        if (bk.V < 0 || bk.I < 0) {
            return {};
        }
        size_t posBytes = static_cast<size_t>(bk.V) * 12;
        size_t idxBytes = static_cast<size_t>(bk.I) * 4;
        if (ptr + posBytes + idxBytes > endPtr) {
            return {};
        }
        bk.pos.resize(static_cast<size_t>(bk.V) * 3);
        if (posBytes > 0) std::memcpy(bk.pos.data(), ptr, posBytes);
        ptr += posBytes;
        bk.idx.resize(bk.I);
        if (idxBytes > 0) std::memcpy(bk.idx.data(), ptr, idxBytes);
        ptr += idxBytes;

        bk.vertToPos.resize(bk.V, -1);
        if (bk.V > 0) {
            struct VEntry { PosKey pk; int32_t v; };
            std::vector<VEntry> ve(bk.V);
            for (int32_t v = 0; v < bk.V; ++v) {
                double x = bk.pos[v * 3 + 0];
                double y = bk.pos[v * 3 + 1];
                double z = bk.pos[v * 3 + 2];
                if (std::isfinite(x) && std::isfinite(y) && std::isfinite(z)) {
                    gMinX = std::min(gMinX, x); gMaxX = std::max(gMaxX, x);
                    gMinY = std::min(gMinY, y); gMaxY = std::max(gMaxY, y);
                    gMinZ = std::min(gMinZ, z); gMaxZ = std::max(gMaxZ, z);
                }
                ve[v] = {quantizePos(x, y, z, kWeldInv), v};
            }
            std::sort(ve.begin(), ve.end(), [](const VEntry& a, const VEntry& b) {
                return posKeyLess(a.pk, b.pk);
            });
            for (int32_t i = 0; i < bk.V; ++i) {
                if (i == 0 || !(ve[i].pk == ve[i - 1].pk)) {
                    int32_t v = ve[i].v;
                    bk.spatialPositions.push_back({bk.pos[v * 3 + 0], bk.pos[v * 3 + 1], bk.pos[v * 3 + 2]});
                }
                bk.vertToPos[ve[i].v] = static_cast<int32_t>(bk.spatialPositions.size()) - 1;
            }
        }
        bk.triKeep.assign(static_cast<size_t>(bk.I / 3), 1);
    }

    double sceneSpan = 1.0;
    if (gMaxX > gMinX || gMaxY > gMinY || gMaxZ > gMinZ) {
        sceneSpan = std::max({gMaxX - gMinX, gMaxY - gMinY, gMaxZ - gMinZ, 1.0});
    }
    const double maxPlaneGap = std::clamp(sceneSpan * 0.000012, 0.004, 0.018);
    const double slabSize = std::max(0.006, maxPlaneGap * 1.25);
    const float aabbPad = static_cast<float>(std::max(0.004, maxPlaneGap * 1.2));

    auto requiredStep = [&](double minPatchArea, int32_t frontPrio) -> double {
        double base = (sceneSpan > 200.0 && minPatchArea < 12.0)
            ? std::clamp(sceneSpan * 0.0000095, 0.005, 0.014)
            : std::clamp(sceneSpan * 0.0000105, 0.0042, 0.016);
        if (frontPrio >= 3 && base < 0.0055) {
            base = 0.0055;
        }
        return base;
    };

    // Phase 1: Remove exact duplicate triangles per bucket via contiguous sort (zero hash-node mallocs).
    size_t estTotalTris = 0;
    for (int32_t b = 0; b < numBuckets; ++b) estTotalTris += static_cast<size_t>(buckets[b].I / 3);
    std::vector<TriRec> tris;
    tris.reserve(estTotalTris);
    std::vector<std::pair<int32_t, int32_t>> bucketTriRanges(numBuckets, {0, 0});
    int32_t removedDupes = 0;

    struct TriKeyRec {
        uint64_t hash;
        PosKey qa, qb, qc;
        int32_t t;
        Vec3 n;
        double area;
        Vec3 p0, p1, p2;
    };
    PosKeyHash pkHash;

    for (int32_t b = 0; b < numBuckets; ++b) {
        BucketIn& bk = buckets[b];
        const int32_t T = bk.I / 3;
        std::vector<TriKeyRec> cand;
        cand.reserve(T);

        for (int32_t t = 0; t < T; ++t) {
            int32_t i0 = bk.idx[t * 3 + 0];
            int32_t i1 = bk.idx[t * 3 + 1];
            int32_t i2 = bk.idx[t * 3 + 2];
            if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= bk.V || i1 >= bk.V || i2 >= bk.V) {
                bk.triKeep[t] = 0;
                continue;
            }
            Vec3 p0{bk.pos[i0 * 3], bk.pos[i0 * 3 + 1], bk.pos[i0 * 3 + 2]};
            Vec3 p1{bk.pos[i1 * 3], bk.pos[i1 * 3 + 1], bk.pos[i1 * 3 + 2]};
            Vec3 p2{bk.pos[i2 * 3], bk.pos[i2 * 3 + 1], bk.pos[i2 * 3 + 2]};
            Vec3 cr = cross(sub(p1, p0), sub(p2, p0));
            double ls = lenSq(cr);
            if (ls < 1e-14) {
                bk.triKeep[t] = 0;
                continue;
            }
            double area = 0.5 * std::sqrt(ls);
            Vec3 n = mul(cr, 0.5 / area);

            PosKey qa = quantizePos(p0.x, p0.y, p0.z, 2000.0);
            PosKey qb = quantizePos(p1.x, p1.y, p1.z, 2000.0);
            PosKey qc = quantizePos(p2.x, p2.y, p2.z, 2000.0);
            if (posKeyLess(qb, qa)) std::swap(qa, qb);
            if (posKeyLess(qc, qb)) std::swap(qb, qc);
            if (posKeyLess(qb, qa)) std::swap(qa, qb);

            uint64_t h = pkHash(qa);
            h ^= pkHash(qb) + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
            h ^= pkHash(qc) + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
            cand.push_back({h, qa, qb, qc, t, n, area, p0, p1, p2});
        }

        std::sort(cand.begin(), cand.end(), [](const TriKeyRec& l, const TriKeyRec& r) {
            if (l.hash != r.hash) return l.hash < r.hash;
            if (!(l.qa == r.qa)) return posKeyLess(l.qa, r.qa);
            if (!(l.qb == r.qb)) return posKeyLess(l.qb, r.qb);
            if (!(l.qc == r.qc)) return posKeyLess(l.qc, r.qc);
            return l.t < r.t;
        });

        int32_t rangeStart = static_cast<int32_t>(tris.size());
        for (size_t i = 0; i < cand.size(); ) {
            size_t j = i + 1;
            while (j < cand.size() &&
                   cand[j].hash == cand[i].hash &&
                   cand[j].qa == cand[i].qa &&
                   cand[j].qb == cand[i].qb &&
                   cand[j].qc == cand[i].qc) {
                j++;
            }
            for (size_t k = i; k < j; ++k) {
                bool isDup = false;
                for (size_t m = i; m < k; ++m) {
                    if (!bk.triKeep[cand[m].t]) continue;
                    double nd = dot(cand[k].n, cand[m].n);
                    if (nd > 0.96 || (bk.doubleSided != 0 && nd < -0.96)) {
                        isDup = true;
                        break;
                    }
                }
                const auto& c = cand[k];
                if (isDup) {
                    bk.triKeep[c.t] = 0;
                    removedDupes++;
                    continue;
                }
                bk.totalArea += c.area;

                int32_t t = c.t;
                int32_t i0 = bk.idx[t * 3 + 0];
                int32_t i1 = bk.idx[t * 3 + 1];
                int32_t i2 = bk.idx[t * 3 + 2];
                TriRec rec;
                rec.bucket = b;
                rec.localTriIdx = t;
                rec.v[0] = i0; rec.v[1] = i1; rec.v[2] = i2;
                rec.posId[0] = bk.vertToPos[i0];
                rec.posId[1] = bk.vertToPos[i1];
                rec.posId[2] = bk.vertToPos[i2];
                rec.p[0] = c.p0; rec.p[1] = c.p1; rec.p[2] = c.p2;
                rec.n = c.n;
                rec.canonN = canonicalizeNormal(c.n);
                rec.centroid = mul(add(add(c.p0, c.p1), c.p2), 1.0 / 3.0);
                rec.d = dot(c.n, rec.centroid);
                rec.canonD = dot(rec.canonN, rec.centroid);
                rec.area = c.area;
                rec.minX = static_cast<float>(std::min({c.p0.x, c.p1.x, c.p2.x}));
                rec.minY = static_cast<float>(std::min({c.p0.y, c.p1.y, c.p2.y}));
                rec.minZ = static_cast<float>(std::min({c.p0.z, c.p1.z, c.p2.z}));
                rec.maxX = static_cast<float>(std::max({c.p0.x, c.p1.x, c.p2.x}));
                rec.maxY = static_cast<float>(std::max({c.p0.y, c.p1.y, c.p2.y}));
                rec.maxZ = static_cast<float>(std::max({c.p0.z, c.p1.z, c.p2.z}));
                tris.push_back(rec);
            }
            i = j;
        }
        bucketTriRanges[b] = {rangeStart, static_cast<int32_t>(tris.size())};
    }

    const int32_t numTris = static_cast<int32_t>(tris.size());

    // Phase 1.5: Connected Coplanar Patch Grouping (DSU) per bucket so rigid polygons/slabs move cleanly as whole units.
    std::vector<int32_t> parent(numTris);
    for (int32_t i = 0; i < numTris; ++i) parent[i] = i;

    auto dsuFind = [&](int32_t x) -> int32_t {
        while (parent[x] != x) {
            parent[x] = parent[parent[x]];
            x = parent[x];
        }
        return x;
    };
    auto dsuUnion = [&](int32_t a, int32_t b) {
        int32_t ra = dsuFind(a), rb = dsuFind(b);
        if (ra != rb) {
            if (ra < rb) parent[rb] = ra;
            else parent[ra] = rb;
        }
    };

    for (int32_t b = 0; b < numBuckets; ++b) {
        const auto [rStart, rEnd] = bucketTriRanges[b];
        if (rEnd - rStart <= 1) continue;
        const size_t pCnt = buckets[b].spatialPositions.size();
        if (pCnt == 0) continue;

        // CSR adjacency: posId -> incident triangle indices in this bucket
        std::vector<int32_t> posDeg(pCnt + 1, 0);
        for (int32_t gi = rStart; gi < rEnd; ++gi) {
            for (int k = 0; k < 3; ++k) {
                int32_t pid = tris[gi].posId[k];
                if (pid >= 0) posDeg[pid + 1]++;
            }
        }
        for (size_t i = 0; i < pCnt; ++i) posDeg[i + 1] += posDeg[i];
        std::vector<int32_t> posTris(posDeg[pCnt]);
        std::vector<int32_t> cursor = posDeg;
        for (int32_t gi = rStart; gi < rEnd; ++gi) {
            for (int k = 0; k < 3; ++k) {
                int32_t pid = tris[gi].posId[k];
                if (pid >= 0) posTris[cursor[pid]++] = gi;
            }
        }

        int32_t reps[8];
        for (size_t pid = 0; pid < pCnt; ++pid) {
            int32_t begin = posDeg[pid], end = posDeg[pid + 1];
            if (end - begin <= 1) continue;
            int repCount = 0;
            for (int32_t idx = begin; idx < end; ++idx) {
                int32_t gi = posTris[idx];
                const TriRec& T = tris[gi];
                bool matched = false;
                for (int r = 0; r < repCount; ++r) {
                    const TriRec& R = tris[reps[r]];
                    if (dot(T.n, R.n) >= 0.995 &&
                        std::abs(dot(T.n, sub(T.centroid, R.centroid))) <= 0.002) {
                        dsuUnion(reps[r], gi);
                        matched = true;
                        break;
                    }
                }
                if (!matched && repCount < 8) {
                    reps[repCount++] = gi;
                }
            }
        }
    }

    std::vector<int32_t> rootToPatch(numTris, -1);
    std::vector<PatchRec> patches;
    patches.reserve(numTris / 2 + 16);
    std::vector<Vec3> patchNormSum;
    std::vector<Vec3> patchTrueNormSum;
    std::vector<Vec3> patchCentroidSum;
    std::vector<int32_t> nextTriInPatch(numTris, -1);

    for (int32_t gi = 0; gi < numTris; ++gi) {
        int32_t root = dsuFind(gi);
        int32_t pid = rootToPatch[root];
        if (pid < 0) {
            pid = static_cast<int32_t>(patches.size());
            rootToPatch[root] = pid;
            PatchRec pr;
            pr.bucket = tris[gi].bucket;
            pr.canonN = tris[gi].canonN;
            pr.avgN = tris[gi].n;
            patches.push_back(pr);
            patchNormSum.push_back({0.0, 0.0, 0.0});
            patchTrueNormSum.push_back({0.0, 0.0, 0.0});
            patchCentroidSum.push_back({0.0, 0.0, 0.0});
        }
        tris[gi].patchId = pid;
        PatchRec& pr = patches[pid];
        double w = std::max(tris[gi].area, 1e-8);
        pr.totalArea += tris[gi].area;
        pr.triCount++;
        nextTriInPatch[gi] = pr.firstTri;
        pr.firstTri = gi;
        Vec3 alignedCanon = (dot(tris[gi].canonN, pr.canonN) >= 0.0) ? tris[gi].canonN : mul(tris[gi].canonN, -1.0);
        patchNormSum[pid] = add(patchNormSum[pid], mul(alignedCanon, w));
        patchTrueNormSum[pid] = add(patchTrueNormSum[pid], mul(tris[gi].n, w));
        patchCentroidSum[pid] = add(patchCentroidSum[pid], mul(tris[gi].centroid, w));
    }

    const int32_t numPatches = static_cast<int32_t>(patches.size());
    for (int32_t p = 0; p < numPatches; ++p) {
        PatchRec& pr = patches[p];
        double nl = std::sqrt(lenSq(patchNormSum[p]));
        if (nl > 1e-12) {
            pr.canonN = canonicalizeNormal(mul(patchNormSum[p], 1.0 / nl));
        }
        double tnl = std::sqrt(lenSq(patchTrueNormSum[p]));
        pr.avgN = (tnl > 1e-12) ? mul(patchTrueNormSum[p], 1.0 / tnl) : pr.canonN;
        double invW = 1.0 / std::max(pr.totalArea, 1e-8);
        pr.centroid = mul(patchCentroidSum[p], invW);
        pr.origD = dot(pr.canonN, pr.centroid);
    }

    // Phase 2: Build spatial plane index on canonical (canonN, canonD) and Sweep-and-Prune for patch conflicts.
    struct PlaneBucket {
        int face, gu, gv;
        int32_t db;
        bool hasEdgeU = false;
        bool hasEdgeV = false;
        std::vector<int32_t> tris;
    };
    std::unordered_map<uint64_t, size_t> keyToBucketIdx;
    keyToBucketIdx.reserve(tris.size() / 4 + 16);
    std::vector<PlaneBucket> pBuckets;
    pBuckets.reserve(tris.size() / 4 + 16);

    auto getCoordMin = [&](int32_t idx, int face) -> float {
        return (face <= 1) ? tris[idx].minY : tris[idx].minX;
    };
    auto getCoordMax = [&](int32_t idx, int face) -> float {
        return (face <= 1) ? tris[idx].maxY : tris[idx].maxX;
    };

    for (int32_t gi = 0; gi < numTris; ++gi) {
        const TriRec& r = tris[gi];
        int face, gu, gv;
        bool eu, ev;
        normalToCell(r.canonN, face, gu, gv, eu, ev);
        int32_t db = static_cast<int32_t>(std::floor(r.canonD / slabSize));
        uint64_t key = packPlaneKey(face, gu, gv, db);
        auto [it, ins] = keyToBucketIdx.emplace(key, pBuckets.size());
        if (ins) {
            pBuckets.push_back({face, gu, gv, db, eu, ev, {}});
        }
        PlaneBucket& pb = pBuckets[it->second];
        if (eu) pb.hasEdgeU = true;
        if (ev) pb.hasEdgeV = true;
        pb.tris.push_back(gi);
    }

    for (auto& pb : pBuckets) {
        if (pb.tris.size() > 1) {
            int f = pb.face;
            std::sort(pb.tris.begin(), pb.tris.end(), [&](int32_t a, int32_t b) {
                return getCoordMin(a, f) < getCoordMin(b, f);
            });
        }
    }

    std::unordered_set<uint64_t> seenConflicts;
    seenConflicts.reserve(std::max<size_t>(64, numPatches / 2));
    std::vector<std::pair<int32_t, int32_t>> conflictEdges;

    auto testPair = [&](int32_t gi, int32_t gj, Vec3& e1, Vec3& e2, bool& basisBuilt, Vec2 a2d[3]) {
        const TriRec& A = tris[gi];
        const TriRec& B = tris[gj];
        if (A.patchId == B.patchId) return;
        if (A.maxX + aabbPad < B.minX || B.maxX + aabbPad < A.minX) return;
        if (A.maxY + aabbPad < B.minY || B.maxY + aabbPad < A.minY) return;
        if (A.maxZ + aabbPad < B.minZ || B.maxZ + aabbPad < A.minZ) return;

        double nd = dot(A.n, B.n);
        bool sameNormal = (nd >= 0.985);
        bool oppDoubleSided = (nd <= -0.985) &&
            (buckets[A.bucket].doubleSided != 0 || buckets[B.bucket].doubleSided != 0);
        if (!sameNormal && !oppDoubleSided) return;

        double planeGap = std::abs(dot(A.canonN, sub(B.centroid, A.centroid)));
        if (planeGap > maxPlaneGap) return;

        if (A.bucket == B.bucket) {
            for (int ka = 0; ka < 3; ++ka) {
                for (int kb = 0; kb < 3; ++kb) {
                    if (A.posId[ka] == B.posId[kb]) return;
                }
            }
        }

        if (!basisBuilt) {
            buildPlaneBasis(A.canonN, e1, e2);
            for (int k = 0; k < 3; ++k) {
                Vec3 d = sub(A.p[k], A.centroid);
                a2d[k] = {dot(d, e1), dot(d, e2)};
            }
            basisBuilt = true;
        }
        Vec2 b2d[3];
        for (int k = 0; k < 3; ++k) {
            Vec3 d = sub(B.p[k], A.centroid);
            b2d[k] = {dot(d, e1), dot(d, e2)};
        }
        double ovArea = clippedTriangleOverlapArea(a2d, b2d);
        double minA = std::min(A.area, B.area);
        if (ovArea < 1e-4 || (ovArea < 0.05 && ovArea < minA * 0.03)) return;

        uint32_t u = static_cast<uint32_t>(std::min(A.patchId, B.patchId));
        uint32_t v = static_cast<uint32_t>(std::max(A.patchId, B.patchId));
        uint64_t edgeKey = (static_cast<uint64_t>(u) << 32) | static_cast<uint64_t>(v);
        if (seenConflicts.insert(edgeKey).second) {
            conflictEdges.emplace_back(static_cast<int32_t>(u), static_cast<int32_t>(v));
        }
    };

    for (const auto& pb : pBuckets) {
        const auto& listA = pb.tris;
        const size_t nA = listA.size();
        if (nA == 0 || nA > 100000) continue;
        const int face = pb.face;

        // 1. Intra-bucket sweep-and-prune
        for (size_t i = 0; i < nA; ++i) {
            int32_t gi = listA[i];
            float limitMax = getCoordMax(gi, face) + aabbPad;
            Vec3 e1{}, e2{};
            bool basisBuilt = false;
            Vec2 a2d[3]{};
            for (size_t j = i + 1; j < nA; ++j) {
                int32_t gj = listA[j];
                if (getCoordMin(gj, face) > limitMax) break;
                testPair(gi, gj, e1, e2, basisBuilt, a2d);
            }
        }

        // 2. Neighbor-bin sweep-and-prune via two-pointer window across sorted coordinate.
        int uMax = pb.hasEdgeU ? 1 : 0;
        int vMax = pb.hasEdgeV ? 1 : 0;
        for (int dd = 0; dd <= 1; ++dd) {
            int duStart = (dd == 0) ? 0 : (pb.hasEdgeU ? -1 : 0);
            for (int du = duStart; du <= uMax; ++du) {
                int nu = pb.gu + du;
                if (nu < 0 || nu > 4) continue;
                int dvStart = (dd == 0 && du == 0) ? 0 : (pb.hasEdgeV ? -1 : 0);
                for (int dv = dvStart; dv <= vMax; ++dv) {
                    if (dd == 0 && du == 0 && dv == 0) continue;
                    int nv = pb.gv + dv;
                    if (nv < 0 || nv > 4) continue;
                    auto it = keyToBucketIdx.find(packPlaneKey(face, nu, nv, pb.db + dd));
                    if (it == keyToBucketIdx.end()) continue;
                    const auto& listB = pBuckets[it->second].tris;
                    const size_t nB = listB.size();
                    if (nB == 0 || nB > 100000) continue;

                    size_t startB = 0;
                    for (size_t i = 0; i < nA; ++i) {
                        int32_t gi = listA[i];
                        float aMin = getCoordMin(gi, face) - aabbPad;
                        float aMax = getCoordMax(gi, face) + aabbPad;
                        while (startB < nB && getCoordMax(listB[startB], face) < aMin) {
                            startB++;
                        }
                        Vec3 e1{}, e2{};
                        bool basisBuilt = false;
                        Vec2 a2d[3]{};
                        for (size_t j = startB; j < nB; ++j) {
                            int32_t gj = listB[j];
                            if (getCoordMin(gj, face) > aMax) break;
                            testPair(gi, gj, e1, e2, basisBuilt, a2d);
                        }
                    }
                }
            }
        }
    }

    // Phase 3: Connected-Component DAG Topological Layering & Rigid Patch Shift.
    std::vector<std::vector<Vec3>> bucketPosDelta(numBuckets);
    std::vector<std::vector<uint8_t>> bucketPosMoved(numBuckets);
    std::vector<std::vector<int32_t>> posSeenStamp(numBuckets);
    for (int32_t b = 0; b < numBuckets; ++b) {
        size_t pCnt = buckets[b].spatialPositions.size();
        bucketPosDelta[b].assign(pCnt, {0.0, 0.0, 0.0});
        bucketPosMoved[b].assign(pCnt, 0);
        posSeenStamp[b].assign(pCnt, 0);
    }

    if (!conflictEdges.empty()) {
        std::vector<std::vector<int32_t>> adj(numPatches);
        for (const auto& [u, v] : conflictEdges) {
            adj[u].push_back(v);
            adj[v].push_back(u);
        }

        std::vector<uint8_t> visited(numPatches, 0);
        std::vector<int32_t> posInComp(numPatches, -1);
        std::vector<int32_t> comp;
        std::vector<int32_t> queue;
        int32_t patchStamp = 0;

        for (int32_t startP = 0; startP < numPatches; ++startP) {
            if (adj[startP].empty() || visited[startP]) continue;
            comp.clear();
            queue.clear();
            visited[startP] = 1;
            queue.push_back(startP);
            for (size_t qi = 0; qi < queue.size(); ++qi) {
                int32_t u = queue[qi];
                comp.push_back(u);
                for (int32_t v : adj[u]) {
                    if (!visited[v]) {
                        visited[v] = 1;
                        queue.push_back(v);
                    }
                }
            }
            if (comp.size() < 2) continue;

            // Use canonical normal for horizontal slabs (so top & bottom faces of thin 6cm slabs
            // shift synchronously in +Y rather than crossing each other); use outward avgN on vertical walls.
            int32_t largestPatch = comp[0];
            for (int32_t p : comp) {
                if (patches[p].totalArea > patches[largestPatch].totalArea) largestPatch = p;
            }
            Vec3 compN = (std::abs(patches[largestPatch].canonN.y) > 0.9)
                ? patches[largestPatch].canonN
                : patches[largestPatch].avgN;

            std::vector<double> compOrigD(comp.size());
            double minD = 1e30, maxD = -1e30;
            for (size_t i = 0; i < comp.size(); ++i) {
                double d = dot(compN, patches[comp[i]].centroid);
                compOrigD[i] = d;
                minD = std::min(minD, d);
                maxD = std::max(maxD, d);
            }
            double spread = maxD - minD;
            bool preserveExistingOrder = (spread > 0.0025);

            // Build sort indices over `comp` using strict total order keys (back -> front).
            struct OrderEntry {
                int32_t patchId;
                double origD;
                int64_t dBin;
                int32_t prio;
                int64_t negBucketAreaMm;
                int32_t bucket;
                int64_t negPatchAreaCm;
                int64_t cxCm, cyCm, czCm;
            };
            std::vector<OrderEntry> entries;
            entries.reserve(comp.size());
            for (size_t i = 0; i < comp.size(); ++i) {
                int32_t p = comp[i];
                const PatchRec& pr = patches[p];
                const BucketIn& bk = buckets[pr.bucket];
                entries.push_back({
                    p,
                    compOrigD[i],
                    static_cast<int64_t>(std::llround(compOrigD[i] / 0.002)),
                    bk.prio,
                    -static_cast<int64_t>(std::llround(bk.totalArea * 1000.0)),
                    pr.bucket,
                    -static_cast<int64_t>(std::llround(pr.totalArea * 10000.0)),
                    static_cast<int64_t>(std::llround(pr.centroid.x * 100.0)),
                    static_cast<int64_t>(std::llround(pr.centroid.y * 100.0)),
                    static_cast<int64_t>(std::llround(pr.centroid.z * 100.0))
                });
            }

            std::sort(entries.begin(), entries.end(), [&](const OrderEntry& a, const OrderEntry& b) {
                if (preserveExistingOrder && a.dBin != b.dBin) return a.dBin < b.dBin;
                if (a.prio != b.prio) return a.prio < b.prio;
                if (a.negBucketAreaMm != b.negBucketAreaMm) return a.negBucketAreaMm < b.negBucketAreaMm;
                if (a.bucket != b.bucket) return a.bucket < b.bucket;
                if (a.negPatchAreaCm != b.negPatchAreaCm) return a.negPatchAreaCm < b.negPatchAreaCm;
                if (a.cxCm != b.cxCm) return a.cxCm < b.cxCm;
                if (a.cyCm != b.cyCm) return a.cyCm < b.cyCm;
                if (a.czCm != b.czCm) return a.czCm < b.czCm;
                return a.patchId < b.patchId;
            });

            const int32_t M = static_cast<int32_t>(entries.size());
            std::vector<int32_t> patchLayer(M, 0);
            double compStep = 0.0042;
            for (int32_t idx = 0; idx < M; ++idx) {
                posInComp[entries[idx].patchId] = idx;
            }

            // Conflict-graph layer assignment in topological order (prevents non-overlapping chains
            // from drifting tens of centimeters; mutually overlapping cliques stack cleanly by layer).
            std::vector<int32_t> forbiddenLayers;
            for (int32_t uIdx = 0; uIdx < M; ++uIdx) {
                int32_t u = entries[uIdx].patchId;
                int32_t minLayer = 0;
                forbiddenLayers.clear();
                for (int32_t v : adj[u]) {
                    int32_t vIdx = posInComp[v];
                    if (vIdx < 0 || vIdx >= uIdx) continue;
                    double minA = std::min(patches[u].totalArea, patches[v].totalArea);
                    int32_t frontPrio = std::max(buckets[patches[u].bucket].prio, buckets[patches[v].bucket].prio);
                    compStep = std::max(compStep, requiredStep(minA, frontPrio));

                    bool mustBeAbove =
                        (preserveExistingOrder && entries[vIdx].origD + 0.0025 < entries[uIdx].origD) ||
                        (buckets[patches[v].bucket].prio < buckets[patches[u].bucket].prio);
                    if (mustBeAbove) {
                        minLayer = std::max(minLayer, patchLayer[vIdx] + 1);
                    } else {
                        forbiddenLayers.push_back(patchLayer[vIdx]);
                    }
                }
                int32_t chosen = minLayer;
                while (std::find(forbiddenLayers.begin(), forbiddenLayers.end(), chosen) != forbiddenLayers.end()) {
                    chosen++;
                }
                patchLayer[uIdx] = chosen;
            }

            // Anchor the largest-area patch in layer 0 (or largest overall if layer 0 is empty)
            // so top (+Y) overlays only push outward (+Y) and bottom (-Y) faces only push outward (-Y).
            int32_t anchorIdx = 0;
            for (int32_t idx = 1; idx < M; ++idx) {
                bool candL0 = (patchLayer[idx] == 0);
                bool bestL0 = (patchLayer[anchorIdx] == 0);
                if (candL0 != bestL0) {
                    if (candL0) anchorIdx = idx;
                } else if (patches[entries[idx].patchId].totalArea > patches[entries[anchorIdx].patchId].totalArea) {
                    anchorIdx = idx;
                }
            }
            double baseD = entries[anchorIdx].origD - static_cast<double>(patchLayer[anchorIdx]) * compStep;

            // Apply rigid orthogonal-preserving shifts per patch.
            for (int32_t idx = 0; idx < M; ++idx) {
                double targetD = baseD + static_cast<double>(patchLayer[idx]) * compStep;
                double shift = std::clamp(targetD - entries[idx].origD, -0.09, 0.09);
                int32_t p = entries[idx].patchId;
                posInComp[p] = -1; // clean up for next component
                if (std::abs(shift) <= 1e-6) continue;

                int32_t b = patches[p].bucket;
                patchStamp++;
                for (int32_t ti = patches[p].firstTri; ti >= 0; ti = nextTriInPatch[ti]) {
                    for (int k = 0; k < 3; ++k) {
                        int32_t pid = tris[ti].posId[k];
                        if (pid < 0 || posSeenStamp[b][pid] == patchStamp) continue;
                        posSeenStamp[b][pid] = patchStamp;
                        double curProj = dot(bucketPosDelta[b][pid], compN);
                        if (std::abs(shift) > std::abs(curProj)) {
                            bucketPosDelta[b][pid] = add(bucketPosDelta[b][pid], mul(compN, shift - curProj));
                            bucketPosMoved[b][pid] = 1;
                        }
                    }
                }
            }
        }
    }

    int32_t shiftedVerts = 0;
    for (int32_t b = 0; b < numBuckets; ++b) {
        BucketIn& bk = buckets[b];
        for (int32_t v = 0; v < bk.V; ++v) {
            int32_t pid = bk.vertToPos[v];
            if (pid >= 0 && bucketPosMoved[b][pid]) {
                bk.pos[v * 3 + 0] += static_cast<float>(bucketPosDelta[b][pid].x);
                bk.pos[v * 3 + 1] += static_cast<float>(bucketPosDelta[b][pid].y);
                bk.pos[v * 3 + 2] += static_cast<float>(bucketPosDelta[b][pid].z);
                shiftedVerts++;
            }
        }

        std::vector<int32_t> compacted;
        compacted.reserve(bk.I);
        const int32_t T = bk.I / 3;
        for (int32_t t = 0; t < T; ++t) {
            if (!bk.triKeep[t]) continue;
            compacted.push_back(bk.idx[t * 3 + 0]);
            compacted.push_back(bk.idx[t * 3 + 1]);
            compacted.push_back(bk.idx[t * 3 + 2]);
        }
        bk.idx.swap(compacted);
        bk.I = static_cast<int32_t>(bk.idx.size());
    }

    if (removedDupes == 0 && shiftedVerts == 0) {
        return {};
    }

    LOGI_ZF("ZFightResolver: removed %d duplicate tris, shifted %d coplanar overlay verts across %d buckets (span=%.1fm)",
            removedDupes, shiftedVerts, numBuckets, sceneSpan);

    size_t outBytes = 8;
    for (int32_t b = 0; b < numBuckets; ++b) {
        outBytes += 8 + static_cast<size_t>(buckets[b].V) * 12 + static_cast<size_t>(buckets[b].I) * 4;
    }
    std::vector<uint8_t> outPacket(outBytes);
    uint8_t* w = outPacket.data();
    auto writeI32 = [&](int32_t v) {
        std::memcpy(w, &v, 4);
        w += 4;
    };
    writeI32(removedDupes);
    writeI32(shiftedVerts);
    for (int32_t b = 0; b < numBuckets; ++b) {
        writeI32(buckets[b].V);
        writeI32(buckets[b].I);
        size_t pb = static_cast<size_t>(buckets[b].V) * 12;
        if (pb > 0) {
            std::memcpy(w, buckets[b].pos.data(), pb);
            w += pb;
        }
        size_t ib = static_cast<size_t>(buckets[b].I) * 4;
        if (ib > 0) {
            std::memcpy(w, buckets[b].idx.data(), ib);
            w += ib;
        }
    }
    return outPacket;
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_example_viewer_1flutter_renderer_optimizer_GlbZFightingResolver_nativeResolve(
    JNIEnv* env,
    jclass /*clazz*/,
    jbyteArray packetArr) {

    if (!packetArr) return nullptr;
    jsize len = env->GetArrayLength(packetArr);
    if (len < 4) return nullptr;
    jbyte* rawPtr = env->GetByteArrayElements(packetArr, nullptr);
    if (!rawPtr) return nullptr;

    std::vector<uint8_t> outPacket = lumenNativeResolveZFightingPacket(
        reinterpret_cast<const uint8_t*>(rawPtr),
        static_cast<size_t>(len));
    env->ReleaseByteArrayElements(packetArr, rawPtr, JNI_ABORT);

    if (outPacket.empty()) return nullptr;
    jbyteArray jOut = env->NewByteArray(static_cast<jsize>(outPacket.size()));
    if (jOut != nullptr) {
        env->SetByteArrayRegion(jOut, 0, static_cast<jsize>(outPacket.size()), reinterpret_cast<const jbyte*>(outPacket.data()));
    }
    return jOut;
}
