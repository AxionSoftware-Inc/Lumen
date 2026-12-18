#include "lumen_native_ops.h"
#include <jni.h>
#include <android/log.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <unordered_map>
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

struct DupTriKey {
    int32_t bucket;
    PosKey a, b, c;
    bool operator==(const DupTriKey& o) const {
        return bucket == o.bucket && a == o.a && b == o.b && c == o.c;
    }
};

struct DupTriKeyHash {
    size_t operator()(const DupTriKey& k) const {
        PosKeyHash ph;
        size_t h = static_cast<size_t>(k.bucket) * 2654435761ULL;
        h ^= ph(k.a) + 0x9e3779b9 + (h << 6) + (h >> 2);
        h ^= ph(k.b) + 0x9e3779b9 + (h << 6) + (h >> 2);
        h ^= ph(k.c) + 0x9e3779b9 + (h << 6) + (h >> 2);
        return h;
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
    int32_t v[3];
    int32_t posId[3];
    Vec3 p[3];
    Vec3 n;
    Vec3 centroid;
    double d;
    double area;
    float minX, minY, minZ;
    float maxX, maxY, maxZ;
};

} // namespace

/**
 * Resolves exact coplanar duplicate triangles and partial coplanar Z-fighting overlays
 * across all material buckets of a consolidated scene.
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
                ve[v] = {quantizePos(bk.pos[v * 3 + 0], bk.pos[v * 3 + 1], bk.pos[v * 3 + 2], kWeldInv), v};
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

    // Phase 1: Remove exact duplicate triangles per bucket via contiguous sort (zero hash-node mallocs).
    size_t estTotalTris = 0;
    for (int32_t b = 0; b < numBuckets; ++b) estTotalTris += static_cast<size_t>(buckets[b].I / 3);
    std::vector<TriRec> tris;
    tris.reserve(estTotalTris);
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

        for (size_t i = 0; i < cand.size(); ) {
            size_t j = i + 1;
            while (j < cand.size() &&
                   cand[j].hash == cand[i].hash &&
                   cand[j].qa == cand[i].qa &&
                   cand[j].qb == cand[i].qb &&
                   cand[j].qc == cand[i].qc) {
                j++;
            }
            // Keep non-duplicate orientations within [i, j).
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
                rec.centroid = mul(add(add(c.p0, c.p1), c.p2), 1.0 / 3.0);
                rec.d = dot(c.n, rec.centroid);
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
    }

    // Phase 2: Build spatial plane index (4mm d-slabs x 5x5 normal grid),
    // sorted along dominant tangent axis (Y for +-X faces, X otherwise) for O(N log N) Sweep-and-Prune.
    constexpr double kSlabSize = 0.004;
    constexpr double kMaxPlaneGap = 0.0028; // 2.8 mm Z-fighting window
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

    for (int32_t gi = 0; gi < static_cast<int32_t>(tris.size()); ++gi) {
        const TriRec& r = tris[gi];
        int face, gu, gv;
        bool eu, ev;
        normalToCell(r.n, face, gu, gv, eu, ev);
        int32_t db = static_cast<int32_t>(std::floor(r.d / kSlabSize));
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

    // Per-bucket per-spatial-posId accumulated offset vector (keeps topology welded cleanly).
    std::vector<std::vector<Vec3>> bucketShiftSum(numBuckets);
    std::vector<std::vector<float>> bucketMaxOffset(numBuckets);
    for (int32_t b = 0; b < numBuckets; ++b) {
        size_t pCnt = buckets[b].spatialPositions.size();
        bucketShiftSum[b].assign(pCnt, {0.0, 0.0, 0.0});
        bucketMaxOffset[b].assign(pCnt, 0.0f);
    }

    auto testPair = [&](int32_t gi, int32_t gj, Vec3& e1, Vec3& e2, bool& basisBuilt, Vec2 a2d[3]) {
        const TriRec& A = tris[gi];
        const TriRec& B = tris[gj];
        if (A.maxX + 0.003f < B.minX || B.maxX + 0.003f < A.minX) return;
        if (A.maxY + 0.003f < B.minY || B.maxY + 0.003f < A.minY) return;
        if (A.maxZ + 0.003f < B.minZ || B.maxZ + 0.003f < A.minZ) return;
        if (dot(A.n, B.n) < 0.985) return;
        double planeGap = std::abs(dot(A.n, sub(B.centroid, A.centroid)));
        if (planeGap > kMaxPlaneGap) return;

        if (A.bucket == B.bucket) {
            bool shared = false;
            for (int ka = 0; ka < 3 && !shared; ++ka) {
                for (int kb = 0; kb < 3; ++kb) {
                    if (A.posId[ka] == B.posId[kb]) {
                        shared = true;
                        break;
                    }
                }
            }
            if (shared) return;
        }

        if (!basisBuilt) {
            buildPlaneBasis(A.n, e1, e2);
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
        if (ovArea < 1e-4 || ovArea < minA * 0.03) return;

        bool pushA = false;
        if (A.bucket != B.bucket) {
            int pA = buckets[A.bucket].prio;
            int pB = buckets[B.bucket].prio;
            if (pA != pB) {
                pushA = (pA > pB);
            } else {
                double arA = buckets[A.bucket].totalArea;
                double arB = buckets[B.bucket].totalArea;
                if (std::abs(arA - arB) > 1e-3) pushA = (arA < arB);
                else pushA = (A.bucket > B.bucket);
            }
        } else {
            if (std::abs(A.area - B.area) > 1e-4) pushA = (A.area < B.area);
            else pushA = (gi > gj);
        }

        const TriRec& front = pushA ? A : B;
        const TriRec& back = pushA ? B : A;
        // Never warp/tilt a large structural wall (>1.5x area) toward a smaller backing face;
        // instead tuck the smaller coplanar backing face slightly behind the structural wall.
        const bool tuckBack = (front.area > back.area * 1.5 && A.bucket != B.bucket);
        const TriRec& target = tuckBack ? back : front;
        const float dirSign = tuckBack ? -1.0f : 1.0f;
        float offsetM = (buckets[target.bucket].prio >= 3) ? 0.0055f : 0.0038f;
        for (int k = 0; k < 3; ++k) {
            int32_t pid = target.posId[k];
            Vec3& acc = bucketShiftSum[target.bucket][pid];
            acc.x += target.n.x * dirSign;
            acc.y += target.n.y * dirSign;
            acc.z += target.n.z * dirSign;
            if (offsetM > bucketMaxOffset[target.bucket][pid]) {
                bucketMaxOffset[target.bucket][pid] = offsetM;
            }
        }
    };

    for (const auto& pb : pBuckets) {
        const auto& listA = pb.tris;
        const size_t nA = listA.size();
        if (nA == 0 || nA > 20000) continue;
        const int face = pb.face;

        // 1. Intra-bucket sweep-and-prune
        for (size_t i = 0; i < nA; ++i) {
            int32_t gi = listA[i];
            float limitMax = getCoordMax(gi, face) + 0.003f;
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
                    if (nB == 0 || nB > 20000) continue;

                    size_t startB = 0;
                    for (size_t i = 0; i < nA; ++i) {
                        int32_t gi = listA[i];
                        float aMin = getCoordMin(gi, face) - 0.003f;
                        float aMax = getCoordMax(gi, face) + 0.003f;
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

    // Phase 3: Apply micro-offsets cleanly per spatial posId and compact indices.
    int32_t shiftedVerts = 0;
    for (int32_t b = 0; b < numBuckets; ++b) {
        BucketIn& bk = buckets[b];
        const size_t pCnt = bk.spatialPositions.size();
        std::vector<Vec3> posDelta(pCnt, {0.0, 0.0, 0.0});
        std::vector<uint8_t> posMoved(pCnt, 0);
        for (size_t pid = 0; pid < pCnt; ++pid) {
            float maxOff = bucketMaxOffset[b][pid];
            if (maxOff <= 0.0f) continue;
            Vec3 s = bucketShiftSum[b][pid];
            double sl = std::sqrt(lenSq(s));
            if (sl > 1e-12) {
                double sc = static_cast<double>(maxOff) / sl;
                posDelta[pid] = {s.x * sc, s.y * sc, s.z * sc};
                posMoved[pid] = 1;
            }
        }

        for (int32_t v = 0; v < bk.V; ++v) {
            int32_t pid = bk.vertToPos[v];
            if (pid >= 0 && posMoved[pid]) {
                bk.pos[v * 3 + 0] += static_cast<float>(posDelta[pid].x);
                bk.pos[v * 3 + 1] += static_cast<float>(posDelta[pid].y);
                bk.pos[v * 3 + 2] += static_cast<float>(posDelta[pid].z);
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

    LOGI_ZF("ZFightResolver: removed %d duplicate tris, shifted %d coplanar overlay verts across %d buckets",
            removedDupes, shiftedVerts, numBuckets);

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
