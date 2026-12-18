#include "lumen_native_ops.h"
#include <jni.h>
#include <android/log.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <queue>
#include <unordered_map>
#include <vector>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "LumenMeshOpt", __VA_ARGS__)

namespace {

struct Vec3 {
    double x, y, z;
};

inline Vec3 sub(const Vec3& a, const Vec3& b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3 cross(const Vec3& a, const Vec3& b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
inline double dot(const Vec3& a, const Vec3& b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline double lenSq(const Vec3& a) { return a.x * a.x + a.y * a.y + a.z * a.z; }

// Compact 10-float symmetric 4x4 Garland-Heckbert Quadric matrix:
// [q0 q1 q2 q3]
// [   q4 q5 q6]
// [      q7 q8]
// [         q9]
struct SymQuadric {
    double m[10] = {0};

    void addPlane(double a, double b, double c, double d, double weight) {
        m[0] += weight * a * a; m[1] += weight * a * b; m[2] += weight * a * c; m[3] += weight * a * d;
        m[4] += weight * b * b; m[5] += weight * b * c; m[6] += weight * b * d;
        m[7] += weight * c * c; m[8] += weight * c * d;
        m[9] += weight * d * d;
    }

    void add(const SymQuadric& o) {
        for (int i = 0; i < 10; ++i) m[i] += o.m[i];
    }

    double evaluate(const Vec3& p) const {
        double x = p.x, y = p.y, z = p.z;
        double e =
            m[0] * x * x + 2.0 * m[1] * x * y + 2.0 * m[2] * x * z + 2.0 * m[3] * x +
            m[4] * y * y + 2.0 * m[5] * y * z + 2.0 * m[6] * y +
            m[7] * z * z + 2.0 * m[8] * z +
            m[9];
        return e < 0.0 ? 0.0 : e;
    }
};

struct Tri {
    int32_t v[3]; // split vertex indices
    int32_t p[3]; // spatial position indices
    Vec3 fn;      // unit face normal
    bool active = true;
};

struct CollapseCandidate {
    double cost;
    int32_t pFrom;
    int32_t pTo;
    uint32_t stampFrom;
    uint32_t stampTo;

    bool operator>(const CollapseCandidate& o) const {
        return cost > o.cost;
    }
};

static inline uint64_t packEdgeKey(int32_t a, int32_t b) {
    uint32_t ua = static_cast<uint32_t>(std::min(a, b));
    uint32_t ub = static_cast<uint32_t>(std::max(a, b));
    return (static_cast<uint64_t>(ua) << 32) | ub;
}

static void writeBytes(std::vector<uint8_t>& out, const void* src, size_t n) {
    size_t old = out.size();
    out.resize(old + n);
    std::memcpy(out.data() + old, src, n);
}

} // namespace

std::vector<uint8_t> lumenNativeDecimatePacket(
    const float* posPtr,
    const float* normPtr,
    const float* uvPtr,
    const uint8_t* colPtr,
    const int32_t* idxPtr,
    int32_t vertexCount,
    int32_t indexCount,
    float targetRatio,
    float maxErrorMeters,
    float minIslandMeters) {

    const int32_t V = vertexCount;
    const int32_t I = indexCount;
    const int32_t T = I / 3;
    if (V <= 0 || T < 3 || !posPtr || !normPtr || !idxPtr) return {};

    // 1. Spatial position welding (0.4 mm grid) using 64-bit keys to avoid overflow on UTM coords.
    struct PosKey {
        int64_t x, y, z;
        bool operator==(const PosKey& o) const { return x == o.x && y == o.y && z == o.z; }
    };
    struct PosKeyHash {
        size_t operator()(const PosKey& k) const {
            uint64_t hx = static_cast<uint64_t>(k.x) * 0x9E3779B97F4A7C15ULL;
            uint64_t hy = static_cast<uint64_t>(k.y) * 0xBF58476D1CE4E5B9ULL;
            uint64_t hz = static_cast<uint64_t>(k.z) * 0x94D049BB133111EBULL;
            uint64_t h = hx ^ (hy + 0x9E3779B97F4A7C15ULL + (hx << 6) + (hx >> 2));
            h ^= (hz + 0x9E3779B97F4A7C15ULL + (h << 6) + (h >> 2));
            return static_cast<size_t>(h ^ (h >> 33));
        }
    };

    std::unordered_map<PosKey, int32_t, PosKeyHash> posMap;
    posMap.reserve(static_cast<size_t>(V));
    std::vector<int32_t> vertToPos(V);
    std::vector<Vec3> positions;
    positions.reserve(V);
    std::vector<std::vector<int32_t>> posToVerts;
    posToVerts.reserve(V);

    constexpr double kInvWeld = 2500.0; // 0.4 mm
    for (int32_t v = 0; v < V; ++v) {
        double x = posPtr[v * 3 + 0];
        double y = posPtr[v * 3 + 1];
        double z = posPtr[v * 3 + 2];
        PosKey key{
            static_cast<int64_t>(std::llround(x * kInvWeld)),
            static_cast<int64_t>(std::llround(y * kInvWeld)),
            static_cast<int64_t>(std::llround(z * kInvWeld))
        };
        auto [it, inserted] = posMap.emplace(key, static_cast<int32_t>(positions.size()));
        int32_t pid = it->second;
        if (inserted) {
            positions.push_back({x, y, z});
            posToVerts.emplace_back();
        }
        vertToPos[v] = pid;
        posToVerts[pid].push_back(v);
    }
    const int32_t P = static_cast<int32_t>(positions.size());

    // 2. Build triangle list & optional tiny-island filter.
    std::vector<Tri> tris;
    tris.reserve(T);
    for (int32_t t = 0; t < T; ++t) {
        int32_t v0 = idxPtr[t * 3 + 0];
        int32_t v1 = idxPtr[t * 3 + 1];
        int32_t v2 = idxPtr[t * 3 + 2];
        if (v0 < 0 || v1 < 0 || v2 < 0 || v0 >= V || v1 >= V || v2 >= V) continue;
        int32_t p0 = vertToPos[v0], p1 = vertToPos[v1], p2 = vertToPos[v2];
        if (p0 == p1 || p1 == p2 || p0 == p2) continue;
        Vec3 c = cross(sub(positions[p1], positions[p0]), sub(positions[p2], positions[p0]));
        double ls = lenSq(c);
        if (ls < 1e-18) continue;
        double invL = 1.0 / std::sqrt(ls);
        Tri tri;
        tri.v[0] = v0; tri.v[1] = v1; tri.v[2] = v2;
        tri.p[0] = p0; tri.p[1] = p1; tri.p[2] = p2;
        tri.fn = {c.x * invL, c.y * invL, c.z * invL};
        tri.active = true;
        tris.push_back(tri);
    }

    const int32_t validT = static_cast<int32_t>(tris.size());
    if (validT < 3) {
        return {};
    }

    // Drop invisible micro-detail islands (< minIslandMeters) on dense meshes via Union-Find.
    int32_t activeCount = validT;
    if (minIslandMeters > 0.002f && validT > 25000) {
        std::vector<int32_t> parent(P);
        for (int32_t i = 0; i < P; ++i) parent[i] = i;
        auto findRoot = [&](int32_t x) {
            while (parent[x] != x) {
                parent[x] = parent[parent[x]];
                x = parent[x];
            }
            return x;
        };
        auto unite = [&](int32_t a, int32_t b) {
            a = findRoot(a); b = findRoot(b);
            if (a != b) parent[b] = a;
        };
        for (int32_t t = 0; t < validT; ++t) {
            unite(tris[t].p[0], tris[t].p[1]);
            unite(tris[t].p[1], tris[t].p[2]);
        }

        struct BBox {
            double minx = 1e30, miny = 1e30, minz = 1e30;
            double maxx = -1e30, maxy = -1e30, maxz = -1e30;
            int32_t triCount = 0;
        };
        std::unordered_map<int32_t, BBox> boxes;
        boxes.reserve(P / 8 + 16);
        for (int32_t t = 0; t < validT; ++t) {
            int32_t r = findRoot(tris[t].p[0]);
            BBox& b = boxes[r];
            b.triCount++;
            for (int k = 0; k < 3; ++k) {
                const Vec3& pt = positions[tris[t].p[k]];
                if (pt.x < b.minx) b.minx = pt.x;
                if (pt.y < b.miny) b.miny = pt.y;
                if (pt.z < b.minz) b.minz = pt.z;
                if (pt.x > b.maxx) b.maxx = pt.x;
                if (pt.y > b.maxy) b.maxy = pt.y;
                if (pt.z > b.maxz) b.maxz = pt.z;
            }
        }
        const double minSpan = static_cast<double>(minIslandMeters);
        for (int32_t t = 0; t < validT; ++t) {
            const BBox& b = boxes[findRoot(tris[t].p[0])];
            double span = std::max({b.maxx - b.minx, b.maxy - b.miny, b.maxz - b.minz});
            if (span < minSpan && b.triCount <= 300) {
                tris[t].active = false;
                activeCount--;
            }
        }
    }

    // 3. Build incidence & quadric error matrices per spatial posId.
    std::vector<std::vector<int32_t>> posTris(P);
    std::vector<SymQuadric> quadrics(P);
    std::vector<double> posArea(P, 0.0);
    for (int32_t t = 0; t < validT; ++t) {
        if (!tris[t].active) continue;
        const Tri& tri = tris[t];
        const Vec3& p0 = positions[tri.p[0]];
        const Vec3& p1 = positions[tri.p[1]];
        const Vec3& p2 = positions[tri.p[2]];
        double area = 0.5 * std::sqrt(lenSq(cross(sub(p1, p0), sub(p2, p0))));
        double d = -dot(tri.fn, p0);
        for (int k = 0; k < 3; ++k) {
            posTris[tri.p[k]].push_back(t);
            quadrics[tri.p[k]].addPlane(tri.fn.x, tri.fn.y, tri.fn.z, d, area);
            posArea[tri.p[k]] += area;
        }
    }

    // 4. Identify boundary edges, overlapping double-sheet edges, sharp crease edges, and corners.
    struct EdgeRec {
        int32_t t0 = -1;
        int32_t t1 = -1;
        int32_t fwdCount = 0;
        int32_t bwdCount = 0;
    };
    std::unordered_map<uint64_t, EdgeRec> edgeMap;
    edgeMap.reserve(static_cast<size_t>(validT) * 2);
    for (int32_t t = 0; t < validT; ++t) {
        if (!tris[t].active) continue;
        for (int k = 0; k < 3; ++k) {
            int32_t pa = tris[t].p[k];
            int32_t pb = tris[t].p[(k + 1) % 3];
            uint64_t key = packEdgeKey(pa, pb);
            EdgeRec& er = edgeMap[key];
            if (er.fwdCount + er.bwdCount == 0) er.t0 = t;
            else if (er.fwdCount + er.bwdCount == 1) er.t1 = t;
            if (pa < pb) er.fwdCount++;
            else er.bwdCount++;
        }
    }

    std::vector<uint8_t> posLocked(P, 0);

    // Pin posIds that hold multiple distinct vertex colors (COLOR_0 border) or UV seams.
    for (int32_t p = 0; p < P; ++p) {
        const auto& vs = posToVerts[p];
        if (vs.size() <= 1) continue;
        if (colPtr != nullptr) {
            int32_t r0 = static_cast<uint8_t>(colPtr[vs[0] * 4 + 0]);
            int32_t g0 = static_cast<uint8_t>(colPtr[vs[0] * 4 + 1]);
            int32_t b0 = static_cast<uint8_t>(colPtr[vs[0] * 4 + 2]);
            int32_t a0 = static_cast<uint8_t>(colPtr[vs[0] * 4 + 3]);
            for (size_t i = 1; i < vs.size(); ++i) {
                int32_t vi = vs[i];
                if (std::abs(static_cast<int32_t>(static_cast<uint8_t>(colPtr[vi * 4 + 0])) - r0) > 3 ||
                    std::abs(static_cast<int32_t>(static_cast<uint8_t>(colPtr[vi * 4 + 1])) - g0) > 3 ||
                    std::abs(static_cast<int32_t>(static_cast<uint8_t>(colPtr[vi * 4 + 2])) - b0) > 3 ||
                    std::abs(static_cast<int32_t>(static_cast<uint8_t>(colPtr[vi * 4 + 3])) - a0) > 3) {
                    posLocked[p] = 1;
                    break;
                }
            }
        }
        if (!posLocked[p] && uvPtr != nullptr) {
            float u0 = uvPtr[vs[0] * 2 + 0], v0 = uvPtr[vs[0] * 2 + 1];
            for (size_t i = 1; i < vs.size(); ++i) {
                float du = uvPtr[vs[i] * 2 + 0] - u0;
                float dv = uvPtr[vs[i] * 2 + 1] - v0;
                if (du * du + dv * dv > 0.0025f) {
                    posLocked[p] = 1;
                    break;
                }
            }
        }
    }

    for (const auto& [ekey, er] : edgeMap) {
        int32_t pA = static_cast<int32_t>(ekey >> 32);
        int32_t pB = static_cast<int32_t>(ekey & 0xFFFFFFFFULL);
        // Must have strictly 1 forward and 1 backward half-edge; catches open boundaries,
        // overlapping double sheets (2 fwd / 0 bwd), and non-manifold window edges!
        bool isBoundary = (er.fwdCount != 1 || er.bwdCount != 1);
        if (isBoundary) {
            posLocked[pA] = 1;
            posLocked[pB] = 1;
            continue;
        }
        bool isSharp = false;
        if (er.t0 >= 0 && er.t1 >= 0) {
            double nd = dot(tris[er.t0].fn, tris[er.t1].fn);
            if (nd < -0.35) {
                // Folded / paper-thin back-to-back edge (>110 deg): lock both ends cleanly.
                posLocked[pA] = 1;
                posLocked[pB] = 1;
                continue;
            }
            if (nd < 0.90) isSharp = true; // > ~25.8 degrees sharp feature edge
        }
        if (isSharp) {
            // Strictly lock all sharp architectural crease endpoints (>25 deg) so window cutouts,
            // mullions, roof ridges, and wall edges remain 100% untouched.
            posLocked[pA] = 1;
            posLocked[pB] = 1;
        }
    }

    // 5. Populate min-heap of valid half-edge collapses (pFrom -> pTo).
    std::vector<uint32_t> posStamp(P, 0);
    std::vector<bool> posAlive(P, true);
    std::priority_queue<CollapseCandidate, std::vector<CollapseCandidate>, std::greater<CollapseCandidate>> pq;

    auto evalCost = [&](int32_t pFrom, int32_t pTo) -> double {
        // Allow FREE -> FREE and FREE -> LOCKED collapses (pTo remains stationary, preserving
        // boundaries, sharp creases, and UV seams while simplifying subdivided interior vertices).
        if (posLocked[pFrom]) return std::numeric_limits<double>::infinity();
        SymQuadric q = quadrics[pFrom];
        q.add(quadrics[pTo]);
        return q.evaluate(positions[pTo]) / std::max(posArea[pFrom] + posArea[pTo], 1e-6);
    };

    for (const auto& [ekey, er] : edgeMap) {
        int32_t pA = static_cast<int32_t>(ekey >> 32);
        int32_t pB = static_cast<int32_t>(ekey & 0xFFFFFFFFULL);
        if (!posLocked[pA]) {
            double cAB = evalCost(pA, pB);
            if (cAB >= 0.0 && cAB < 1e18) pq.push({cAB, pA, pB, 0, 0});
        }
        if (!posLocked[pB]) {
            double cBA = evalCost(pB, pA);
            if (cBA >= 0.0 && cBA < 1e18) pq.push({cBA, pB, pA, 0, 0});
        }
    }

    // Helper: finds a compatible split-vertex at pTo for split-vertex vFrom at pFrom.
    auto findCompatibleDestVert = [&](int32_t vFrom, int32_t pTo) -> int32_t {
        const auto& cands = posToVerts[pTo];
        if (cands.empty()) return -1;
        double nfx = normPtr[vFrom * 3 + 0];
        double nfy = normPtr[vFrom * 3 + 1];
        double nfz = normPtr[vFrom * 3 + 2];
        int32_t best = -1;
        double bestScore = -2.0;

        for (int32_t vc : cands) {
            double dotN = nfx * normPtr[vc * 3 + 0] + nfy * normPtr[vc * 3 + 1] + nfz * normPtr[vc * 3 + 2];
            if (dotN < 0.88) continue;
            if (colPtr != nullptr) {
                int dr = std::abs(static_cast<int>(static_cast<uint8_t>(colPtr[vFrom * 4 + 0])) - static_cast<int>(static_cast<uint8_t>(colPtr[vc * 4 + 0])));
                int dg = std::abs(static_cast<int>(static_cast<uint8_t>(colPtr[vFrom * 4 + 1])) - static_cast<int>(static_cast<uint8_t>(colPtr[vc * 4 + 1])));
                int db = std::abs(static_cast<int>(static_cast<uint8_t>(colPtr[vFrom * 4 + 2])) - static_cast<int>(static_cast<uint8_t>(colPtr[vc * 4 + 2])));
                int da = std::abs(static_cast<int>(static_cast<uint8_t>(colPtr[vFrom * 4 + 3])) - static_cast<int>(static_cast<uint8_t>(colPtr[vc * 4 + 3])));
                if (dr > 3 || dg > 3 || db > 3 || da > 3) continue;
            }
            if (uvPtr != nullptr) {
                // Guard UV distortion even when cands.size() == 1 to avoid tearing/atlas jumps.
                double du = uvPtr[vFrom * 2 + 0] - uvPtr[vc * 2 + 0];
                double dv = uvPtr[vFrom * 2 + 1] - uvPtr[vc * 2 + 1];
                double uvDist = du * du + dv * dv;
                if (uvDist > 0.25) continue;
                double score = dotN - 0.1 * uvDist;
                if (score > bestScore) { bestScore = score; best = vc; }
            } else {
                if (dotN > bestScore) { bestScore = dotN; best = vc; }
            }
        }
        return best;
    };

    const int32_t targetTris = std::max(4, static_cast<int32_t>(std::llround(static_cast<double>(activeCount) * targetRatio)));
    const double maxQuadricThresh = static_cast<double>(maxErrorMeters) * static_cast<double>(maxErrorMeters);

    std::vector<int32_t> remapSplitVerts(V, -1);

    // 6. Iterative QEM half-edge collapse loop.
    while (!pq.empty() && activeCount > targetTris) {
        CollapseCandidate top = pq.top();
        pq.pop();
        int32_t pFrom = top.pFrom;
        int32_t pTo = top.pTo;
        if (!posAlive[pFrom] || !posAlive[pTo] || posLocked[pFrom]) continue;
        if (top.stampFrom != posStamp[pFrom] || top.stampTo != posStamp[pTo]) continue;
        if (!(top.cost <= maxQuadricThresh)) break;

        // Check Link Condition + area conservation + normal-flip + split-vertex remap.
        const auto& incident = posTris[pFrom];
        if (incident.empty()) { posAlive[pFrom] = false; continue; }

        // Topological Link Condition: common neighbors of pFrom and pTo across active triangles
        // MUST equal the number of vertices opposite edge (pFrom, pTo), preventing pinching/hole-bridging.
        int32_t edgeTriCount = 0;
        std::vector<int32_t> oppVerts;
        std::vector<int32_t> fromNeighbors;
        fromNeighbors.reserve(incident.size() * 2);
        for (int32_t t : incident) {
            const Tri& tri = tris[t];
            if (!tri.active) continue;
            bool hasTo = (tri.p[0] == pTo || tri.p[1] == pTo || tri.p[2] == pTo);
            for (int k = 0; k < 3; ++k) {
                int32_t pk = tri.p[k];
                if (pk != pFrom && pk != pTo) {
                    fromNeighbors.push_back(pk);
                    if (hasTo) oppVerts.push_back(pk);
                }
            }
            if (hasTo) edgeTriCount++;
        }
        if (edgeTriCount == 0) continue;

        bool linkOk = true;
        for (int32_t tTo : posTris[pTo]) {
            const Tri& triTo = tris[tTo];
            if (!triTo.active) continue;
            if (triTo.p[0] == pFrom || triTo.p[1] == pFrom || triTo.p[2] == pFrom) continue;
            for (int k = 0; k < 3; ++k) {
                int32_t pk = triTo.p[k];
                if (pk == pTo) continue;
                bool inFrom = std::find(fromNeighbors.begin(), fromNeighbors.end(), pk) != fromNeighbors.end();
                bool inOpp = std::find(oppVerts.begin(), oppVerts.end(), pk) != oppVerts.end();
                if (inFrom && !inOpp) { linkOk = false; break; }
            }
            if (!linkOk) break;
        }
        if (!linkOk) continue;

        bool valid = true;
        double oldAreaSum = 0.0;
        double newAreaSum = 0.0;
        bool allCoplanar = true;
        bool hasRefN = false;
        Vec3 refN{0, 0, 1};

        // Pre-compute maxIncidentEdgeSq across all active incident triangles before checking edge stretch.
        double maxIncidentEdgeSq = 0.0;
        for (int32_t t : incident) {
            const Tri& tri = tris[t];
            if (!tri.active) continue;
            for (int k = 0; k < 3; ++k) {
                double eSq = lenSq(sub(positions[tri.p[(k + 1) % 3]], positions[tri.p[k]]));
                if (eSq > maxIncidentEdgeSq) maxIncidentEdgeSq = eSq;
            }
        }
        double maxAllowedEdge = std::sqrt(maxIncidentEdgeSq) * 1.65 + 0.08;
        double maxAllowedSq = maxAllowedEdge * maxAllowedEdge;

        for (int32_t t : incident) {
            const Tri& tri = tris[t];
            if (!tri.active) continue;
            if (!hasRefN) {
                refN = tri.fn;
                hasRefN = true;
            }
            double oldA = 0.5 * std::sqrt(lenSq(cross(
                sub(positions[tri.p[1]], positions[tri.p[0]]),
                sub(positions[tri.p[2]], positions[tri.p[0]]))));
            oldAreaSum += oldA;
            if (dot(tri.fn, refN) < 0.98) allCoplanar = false;

            bool containsTo = (tri.p[0] == pTo || tri.p[1] == pTo || tri.p[2] == pTo);
            if (containsTo) continue;

            // Compute new triangle positions if pFrom moves to pTo.
            Vec3 np[3];
            for (int k = 0; k < 3; ++k) {
                np[k] = (tri.p[k] == pFrom) ? positions[pTo] : positions[tri.p[k]];
            }
            if (lenSq(sub(np[1], np[0])) > maxAllowedSq ||
                lenSq(sub(np[2], np[1])) > maxAllowedSq ||
                lenSq(sub(np[0], np[2])) > maxAllowedSq) {
                valid = false;
                break;
            }
            Vec3 nc = cross(sub(np[1], np[0]), sub(np[2], np[0]));
            double nls = lenSq(nc);
            if (nls < 1e-16) { valid = false; break; }
            double newA = 0.5 * std::sqrt(nls);
            double invL = 0.5 / newA;
            Vec3 nfn = {nc.x * invL, nc.y * invL, nc.z * invL};
            if (dot(nfn, tri.fn) < 0.96) { valid = false; break; }
            newAreaSum += newA;

            // Ensure split vertices remap cleanly without attribute tearing.
            for (int k = 0; k < 3; ++k) {
                if (tri.p[k] == pFrom) {
                    int32_t vf = tri.v[k];
                    int32_t dest = findCompatibleDestVert(vf, pTo);
                    if (dest < 0) { valid = false; break; }
                    remapSplitVerts[vf] = dest;
                }
            }
            if (!valid) break;
        }
        if (valid) {
            if (allCoplanar) {
                if (std::abs(newAreaSum - oldAreaSum) > oldAreaSum * 0.015 + 1e-6) valid = false;
            } else {
                if (newAreaSum > oldAreaSum * 1.02 + 1e-6 || newAreaSum < oldAreaSum * 0.80) valid = false;
            }
        }
        if (!valid) continue;

        // Commit collapse: pFrom -> pTo.
        posAlive[pFrom] = false;
        quadrics[pTo].add(quadrics[pFrom]);
        posArea[pTo] += posArea[pFrom];
        posStamp[pTo]++;

        // Collect 1-ring neighbor positions around pTo to refresh heap costs.
        std::vector<int32_t> movedTris = std::move(posTris[pFrom]);
        for (int32_t t : movedTris) {
            Tri& tri = tris[t];
            if (!tri.active) continue;
            bool containsTo = (tri.p[0] == pTo || tri.p[1] == pTo || tri.p[2] == pTo);
            if (containsTo) {
                tri.active = false;
                activeCount--;
                continue;
            }
            for (int k = 0; k < 3; ++k) {
                if (tri.p[k] == pFrom) {
                    tri.p[k] = pTo;
                    tri.v[k] = remapSplitVerts[tri.v[k]];
                }
            }
            Vec3 nc = cross(sub(positions[tri.p[1]], positions[tri.p[0]]), sub(positions[tri.p[2]], positions[tri.p[0]]));
            double nls = lenSq(nc);
            if (nls > 1e-18) {
                double invL = 1.0 / std::sqrt(nls);
                tri.fn = {nc.x * invL, nc.y * invL, nc.z * invL};
                posTris[pTo].push_back(t);
            } else {
                tri.active = false;
                activeCount--;
            }
        }

        // Prune inactive triangles from posTris[pTo] and deduplicate 1-ring neighbors before re-enqueueing.
        auto& toList = posTris[pTo];
        toList.erase(
            std::remove_if(toList.begin(), toList.end(), [&](int32_t t) { return !tris[t].active; }),
            toList.end());

        std::vector<int32_t> ringNeighbors;
        ringNeighbors.reserve(toList.size() * 2);
        for (int32_t t : toList) {
            const Tri& tri = tris[t];
            for (int k = 0; k < 3; ++k) {
                int32_t nb = tri.p[k];
                if (nb != pTo && posAlive[nb]) ringNeighbors.push_back(nb);
            }
        }
        std::sort(ringNeighbors.begin(), ringNeighbors.end());
        ringNeighbors.erase(std::unique(ringNeighbors.begin(), ringNeighbors.end()), ringNeighbors.end());

        for (int32_t nb : ringNeighbors) {
            if (!posLocked[pTo]) {
                double c1 = evalCost(pTo, nb);
                if (c1 >= 0.0 && c1 <= maxQuadricThresh) pq.push({c1, pTo, nb, posStamp[pTo], posStamp[nb]});
            }
            if (!posLocked[nb]) {
                double c2 = evalCost(nb, pTo);
                if (c2 >= 0.0 && c2 <= maxQuadricThresh) pq.push({c2, nb, pTo, posStamp[nb], posStamp[pTo]});
            }
        }
    }

    // Only emit decimated mesh if meaningful reduction achieved (e.g. >= 15% reduction).
    if (activeCount >= static_cast<int32_t>(validT * 0.88)) {
        return {};
    }

    // 7. Compact surviving vertices & indices into serialized packet:
    // [int32 outV, int32 outI, float pos[outV*3], float norm[outV*3], (float uv[outV*2]), (uint8 rgba[outV*4]), int32 idx[outI]]
    std::vector<int32_t> vertRemap(V, -1);
    std::vector<int32_t> usedVerts;
    usedVerts.reserve(V / 2);
    std::vector<int32_t> outIndices;
    outIndices.reserve(static_cast<size_t>(activeCount) * 3);

    for (int32_t t = 0; t < validT; ++t) {
        const Tri& tri = tris[t];
        if (!tri.active) continue;
        for (int k = 0; k < 3; ++k) {
            int32_t origV = tri.v[k];
            int32_t mapped = vertRemap[origV];
            if (mapped < 0) {
                mapped = static_cast<int32_t>(usedVerts.size());
                vertRemap[origV] = mapped;
                usedVerts.push_back(origV);
            }
            outIndices.push_back(mapped);
        }
    }

    const int32_t outV = static_cast<int32_t>(usedVerts.size());
    const int32_t outI = static_cast<int32_t>(outIndices.size());
    if (outV <= 0 || outI < 3) {
        return {};
    }

    const bool hasUv = (uvPtr != nullptr);
    const bool hasCol = (colPtr != nullptr);
    const int32_t flags = (hasUv ? 1 : 0) | (hasCol ? 2 : 0);

    std::vector<uint8_t> packet;
    packet.reserve(12 + outV * (12 + 12 + (hasUv ? 8 : 0) + (hasCol ? 4 : 0)) + outI * 4);
    writeBytes(packet, &outV, 4);
    writeBytes(packet, &outI, 4);
    writeBytes(packet, &flags, 4);

    for (int32_t ov : usedVerts) writeBytes(packet, &posPtr[ov * 3], 12);
    for (int32_t ov : usedVerts) writeBytes(packet, &normPtr[ov * 3], 12);
    if (hasUv) {
        for (int32_t ov : usedVerts) writeBytes(packet, &uvPtr[ov * 2], 8);
    }
    if (hasCol) {
        for (int32_t ov : usedVerts) writeBytes(packet, &colPtr[ov * 4], 4);
    }
    writeBytes(packet, outIndices.data(), static_cast<size_t>(outI) * 4);
    return packet;
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_example_viewer_1flutter_renderer_optimizer_LumenMeshOptimizer_nativeDecimatePrimitive(
    JNIEnv* env,
    jclass /*clazz*/,
    jfloatArray posArr,
    jfloatArray normArr,
    jfloatArray uvArr,
    jbyteArray colorArr,
    jintArray idxArr,
    jint vertexCount,
    jint indexCount,
    jfloat targetRatio,
    jfloat maxErrorMeters,
    jfloat minIslandMeters) {

    const int32_t V = vertexCount;
    const int32_t I = indexCount;
    if (V <= 0 || (I / 3) < 3) return nullptr;

    jfloat* posPtr = env->GetFloatArrayElements(posArr, nullptr);
    jfloat* normPtr = env->GetFloatArrayElements(normArr, nullptr);
    jfloat* uvPtr = uvArr != nullptr ? env->GetFloatArrayElements(uvArr, nullptr) : nullptr;
    jbyte* colPtr = colorArr != nullptr ? env->GetByteArrayElements(colorArr, nullptr) : nullptr;
    jint* idxPtr = env->GetIntArrayElements(idxArr, nullptr);

    std::vector<uint8_t> packet;
    if (posPtr && normPtr && idxPtr) {
        packet = lumenNativeDecimatePacket(
            posPtr, normPtr, uvPtr, reinterpret_cast<const uint8_t*>(colPtr), idxPtr,
            vertexCount, indexCount, targetRatio, maxErrorMeters, minIslandMeters);
    }

    if (posPtr) env->ReleaseFloatArrayElements(posArr, posPtr, JNI_ABORT);
    if (normPtr) env->ReleaseFloatArrayElements(normArr, normPtr, JNI_ABORT);
    if (uvPtr) env->ReleaseFloatArrayElements(uvArr, uvPtr, JNI_ABORT);
    if (colPtr) env->ReleaseByteArrayElements(colorArr, colPtr, JNI_ABORT);
    if (idxPtr) env->ReleaseIntArrayElements(idxArr, idxPtr, JNI_ABORT);

    if (packet.empty()) return nullptr;
    jbyteArray jOut = env->NewByteArray(static_cast<jsize>(packet.size()));
    if (jOut != nullptr) {
        env->SetByteArrayRegion(jOut, 0, static_cast<jsize>(packet.size()), reinterpret_cast<const jbyte*>(packet.data()));
    }
    return jOut;
}

void lumenNativeOptimizeVertexCache(
    int32_t* indices,
    int32_t vertexCount,
    int32_t indexCount) {
    if (!indices || vertexCount <= 0 || indexCount < 36) return;
    const int32_t T = indexCount / 3;
    constexpr int kCacheSize = 32;
    constexpr int kMaxValenceCache = 64;

    float cacheScore[kCacheSize + 1];
    for (int i = 0; i < kCacheSize; ++i) {
        if (i < 3) {
            cacheScore[i] = 0.75f;
        } else {
            const float scaler = 1.0f / static_cast<float>(kCacheSize - 3);
            const float score = 1.0f - static_cast<float>(i - 3) * scaler;
            cacheScore[i] = std::pow(score, 1.5f);
        }
    }
    cacheScore[kCacheSize] = 0.0f;

    float valenceScore[kMaxValenceCache];
    valenceScore[0] = -1.0f;
    for (int i = 1; i < kMaxValenceCache; ++i) {
        valenceScore[i] = 2.0f * std::pow(static_cast<float>(i), -0.5f);
    }
    auto getValenceScore = [&](int32_t val) -> float {
        if (val <= 0) return -1.0f;
        return val < kMaxValenceCache ? valenceScore[val] : (2.0f * std::pow(static_cast<float>(val), -0.5f));
    };

    std::vector<int32_t> liveTris(vertexCount, 0);
    for (int32_t t = 0; t < T; ++t) {
        const int32_t v0 = indices[t * 3 + 0];
        const int32_t v1 = indices[t * 3 + 1];
        const int32_t v2 = indices[t * 3 + 2];
        if (v0 < 0 || v0 >= vertexCount || v1 < 0 || v1 >= vertexCount || v2 < 0 || v2 >= vertexCount) {
            return;
        }
        liveTris[v0]++;
        liveTris[v1]++;
        liveTris[v2]++;
    }

    std::vector<int32_t> offsets(vertexCount + 1, 0);
    for (int32_t v = 0; v < vertexCount; ++v) {
        offsets[v + 1] = offsets[v] + liveTris[v];
    }
    std::vector<int32_t> vertTris(offsets[vertexCount]);
    std::vector<int32_t> cursor = offsets;
    for (int32_t t = 0; t < T; ++t) {
        vertTris[cursor[indices[t * 3 + 0]]++] = t;
        vertTris[cursor[indices[t * 3 + 1]]++] = t;
        vertTris[cursor[indices[t * 3 + 2]]++] = t;
    }

    std::vector<float> vertScore(vertexCount, -1.0f);
    std::vector<int8_t> cachePos(vertexCount, -1);
    for (int32_t v = 0; v < vertexCount; ++v) {
        vertScore[v] = getValenceScore(liveTris[v]);
    }

    std::vector<float> triScore(T, 0.0f);
    std::vector<uint8_t> triEmitted(T, 0);
    int32_t bestTri = -1;
    float bestScore = -1.0f;
    for (int32_t t = 0; t < T; ++t) {
        float s = vertScore[indices[t * 3 + 0]] + vertScore[indices[t * 3 + 1]] + vertScore[indices[t * 3 + 2]];
        triScore[t] = s;
        if (s > bestScore) {
            bestScore = s;
            bestTri = t;
        }
    }

    std::vector<int32_t> outIndices(static_cast<size_t>(T) * 3);
    int32_t outCursor = 0;
    int32_t scanCursor = 0;
    int32_t cache[kCacheSize + 3];
    int32_t cacheLen = 0;

    for (int32_t emitted = 0; emitted < T; ++emitted) {
        if (bestTri < 0) {
            while (scanCursor < T && triEmitted[scanCursor]) {
                scanCursor++;
            }
            if (scanCursor >= T) break;
            bestTri = scanCursor;
        }

        triEmitted[bestTri] = 1;
        const int32_t tv[3] = {
            indices[bestTri * 3 + 0],
            indices[bestTri * 3 + 1],
            indices[bestTri * 3 + 2]
        };
        outIndices[outCursor++] = tv[0];
        outIndices[outCursor++] = tv[1];
        outIndices[outCursor++] = tv[2];

        // Collect all affected vertices (3 emitted + old cache) and rebuild LRU cache.
        int32_t dirty[kCacheSize + 3];
        int32_t dirtyCount = 0;
        for (int i = 0; i < cacheLen; ++i) {
            const int32_t cv = cache[i];
            cachePos[cv] = -1;
            dirty[dirtyCount++] = cv;
        }

        int32_t nextCache[kCacheSize + 3];
        int32_t nextLen = 0;
        for (int k = 0; k < 3; ++k) {
            const int32_t v = tv[k];
            liveTris[v]--;
            bool already = false;
            for (int j = 0; j < nextLen; ++j) {
                if (nextCache[j] == v) { already = true; break; }
            }
            if (!already) {
                nextCache[nextLen++] = v;
            }
        }
        for (int i = 0; i < cacheLen && nextLen < kCacheSize; ++i) {
            const int32_t cv = cache[i];
            if (cv != tv[0] && cv != tv[1] && cv != tv[2]) {
                nextCache[nextLen++] = cv;
            }
        }

        for (int k = 0; k < 3; ++k) {
            const int32_t v = tv[k];
            bool inDirty = false;
            for (int d = 0; d < dirtyCount; ++d) {
                if (dirty[d] == v) { inDirty = true; break; }
            }
            if (!inDirty) dirty[dirtyCount++] = v;
        }

        cacheLen = nextLen;
        for (int i = 0; i < nextLen; ++i) {
            cache[i] = nextCache[i];
            cachePos[nextCache[i]] = static_cast<int8_t>(i);
        }

        int32_t nextBest = -1;
        float nextBestScore = -1.0f;

        for (int d = 0; d < dirtyCount; ++d) {
            const int32_t v = dirty[d];
            const float cScore = cachePos[v] >= 0 ? cacheScore[cachePos[v]] : 0.0f;
            const float newVScore = liveTris[v] > 0 ? (cScore + getValenceScore(liveTris[v])) : -1.0f;
            const float delta = newVScore - vertScore[v];
            vertScore[v] = newVScore;

            const int32_t start = offsets[v];
            const int32_t end = offsets[v + 1];
            for (int32_t idx = start; idx < end; ++idx) {
                const int32_t t = vertTris[idx];
                if (triEmitted[t]) continue;
                triScore[t] += delta;
                if (triScore[t] > nextBestScore) {
                    nextBestScore = triScore[t];
                    nextBest = t;
                }
            }
        }

        if (nextBest < 0) {
            for (int i = 0; i < cacheLen; ++i) {
                const int32_t v = cache[i];
                const int32_t start = offsets[v];
                const int32_t end = offsets[v + 1];
                for (int32_t idx = start; idx < end; ++idx) {
                    const int32_t t = vertTris[idx];
                    if (triEmitted[t]) continue;
                    if (triScore[t] > nextBestScore) {
                        nextBestScore = triScore[t];
                        nextBest = t;
                    }
                }
            }
        }

        bestTri = nextBest;
    }

    if (outCursor == T * 3) {
        std::memcpy(indices, outIndices.data(), static_cast<size_t>(outCursor) * sizeof(int32_t));
    }
}

extern "C" JNIEXPORT jintArray JNICALL
Java_com_example_viewer_1flutter_renderer_optimizer_LumenMeshOptimizer_nativeOptimizeVertexCache(
    JNIEnv* env,
    jclass /*clazz*/,
    jintArray idxArr,
    jint vertexCount,
    jint indexCount) {

    if (!idxArr || vertexCount <= 0 || indexCount < 36) return nullptr;
    const jsize arrLen = env->GetArrayLength(idxArr);
    const int32_t usableIndices = std::min<int32_t>(indexCount, static_cast<int32_t>(arrLen));
    const int32_t triIndices = (usableIndices / 3) * 3;
    if (triIndices < 36) return nullptr;

    jint* rawPtr = env->GetIntArrayElements(idxArr, nullptr);
    if (!rawPtr) return nullptr;

    std::vector<int32_t> work(rawPtr, rawPtr + triIndices);
    env->ReleaseIntArrayElements(idxArr, rawPtr, JNI_ABORT);

    lumenNativeOptimizeVertexCache(work.data(), vertexCount, triIndices);

    jintArray outArr = env->NewIntArray(triIndices);
    if (outArr != nullptr) {
        env->SetIntArrayRegion(outArr, 0, triIndices, reinterpret_cast<const jint*>(work.data()));
    }
    return outArr;
}
