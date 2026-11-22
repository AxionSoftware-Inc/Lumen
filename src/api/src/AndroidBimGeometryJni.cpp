#include <jni.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace {

struct PointKey {
    int64_t x, y, z;
    bool operator==(const PointKey& o) const noexcept {
        return x == o.x && y == o.y && z == o.z;
    }
};

struct PointKeyHash {
    std::size_t operator()(const PointKey& k) const noexcept {
        std::size_t h1 = std::hash<int64_t>{}(k.x);
        std::size_t h2 = std::hash<int64_t>{}(k.y);
        std::size_t h3 = std::hash<int64_t>{}(k.z);
        return h1 ^ (h2 << 1) ^ (h3 << 2);
    }
};

struct EdgeKey {
    int first, second;
    bool operator==(const EdgeKey& o) const noexcept {
        return first == o.first && second == o.second;
    }
};

struct EdgeKeyHash {
    std::size_t operator()(const EdgeKey& e) const noexcept {
        uint64_t combined = (static_cast<uint64_t>(e.first) << 32) | static_cast<uint32_t>(e.second);
        return std::hash<uint64_t>{}(combined);
    }
};

struct EdgeUse {
    std::array<double, 3> normal;
    int first_raw;
    int second_raw;
    int triangle_index;
};

inline std::array<double, 3> triangle_normal(const float* a, const float* b, const float* c) {
    double abX = static_cast<double>(b[0] - a[0]);
    double abY = static_cast<double>(b[1] - a[1]);
    double abZ = static_cast<double>(b[2] - a[2]);
    double acX = static_cast<double>(c[0] - a[0]);
    double acY = static_cast<double>(c[1] - a[1]);
    double acZ = static_cast<double>(c[2] - a[2]);
    double x = abY * acZ - abZ * acY;
    double y = abZ * acX - abX * acZ;
    double z = abX * acY - abY * acX;
    double len = std::sqrt(x * x + y * y + z * z);
    if (len <= 1.0e-9) {
        return {0.0, 0.0, 0.0};
    }
    return {x / len, y / len, z / len};
}

inline double normal_dot(const std::array<double, 3>& n1, const std::array<double, 3>& n2) noexcept {
    return n1[0] * n2[0] + n1[1] * n2[1] + n1[2] * n2[2];
}

struct Point3d {
    double x, y, z;
};

struct Plane3d {
    double nx, ny, nz, d;
    double distance(const Point3d& p) const noexcept {
        return nx * p.x + ny * p.y + nz * p.z + d;
    }
};

} // namespace

extern "C" {

JNIEXPORT jintArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeComputeFeatureEdges(
    JNIEnv* env, jclass,
    jobject positions_buffer, jint vertex_count,
    jobject indices_buffer, jint index_count,
    jdouble crease_dot_threshold, jboolean include_boundary_edges
) {
    if (positions_buffer == nullptr || indices_buffer == nullptr || vertex_count <= 0 || index_count < 3) {
        return env->NewIntArray(0);
    }
    const auto* positions = static_cast<const float*>(env->GetDirectBufferAddress(positions_buffer));
    const auto* indices = static_cast<const int*>(env->GetDirectBufferAddress(indices_buffer));
    if (positions == nullptr || indices == nullptr) {
        return env->NewIntArray(0);
    }

    std::unordered_map<PointKey, int, PointKeyHash> canonical_by_point;
    canonical_by_point.reserve(static_cast<std::size_t>(vertex_count));
    std::vector<int> canonical_indices(static_cast<std::size_t>(vertex_count));

    for (int i = 0; i < vertex_count; ++i) {
        PointKey k{
            static_cast<int64_t>(std::round(positions[i * 3] * 100000.0)),
            static_cast<int64_t>(std::round(positions[i * 3 + 1] * 100000.0)),
            static_cast<int64_t>(std::round(positions[i * 3 + 2] * 100000.0)),
        };
        auto it = canonical_by_point.find(k);
        if (it == canonical_by_point.end()) {
            int new_idx = static_cast<int>(canonical_by_point.size());
            canonical_by_point.emplace(k, new_idx);
            canonical_indices[i] = new_idx;
        } else {
            canonical_indices[i] = it->second;
        }
    }

    std::unordered_map<EdgeKey, std::vector<EdgeUse>, EdgeKeyHash> uses_by_edge;
    uses_by_edge.reserve(static_cast<std::size_t>(index_count));
    const int triangle_count = index_count / 3;

    for (int t = 0; t < triangle_count; ++t) {
        int i0 = indices[t * 3];
        int i1 = indices[t * 3 + 1];
        int i2 = indices[t * 3 + 2];
        if (i0 < 0 || i0 >= vertex_count || i1 < 0 || i1 >= vertex_count || i2 < 0 || i2 >= vertex_count) {
            continue;
        }
        auto normal = triangle_normal(&positions[i0 * 3], &positions[i1 * 3], &positions[i2 * 3]);
        if (std::abs(normal[0]) <= 1.0e-9 && std::abs(normal[1]) <= 1.0e-9 && std::abs(normal[2]) <= 1.0e-9) {
            continue;
        }
        const std::pair<int, int> pairs[3] = {{i0, i1}, {i1, i2}, {i2, i0}};
        for (const auto& pair : pairs) {
            int first = pair.first;
            int second = pair.second;
            int cFirst = canonical_indices[first];
            int cSecond = canonical_indices[second];
            if (cFirst == cSecond) continue;
            EdgeKey edge = (cFirst < cSecond) ? EdgeKey{cFirst, cSecond} : EdgeKey{cSecond, cFirst};
            uses_by_edge[edge].push_back(EdgeUse{normal, first, second, t});
        }
    }

    std::vector<int> result_buffer;
    result_buffer.reserve(uses_by_edge.size() * 5);
    int total_edges = 0;

    for (const auto& entry : uses_by_edge) {
        const auto& uses = entry.second;
        if (uses.empty()) continue;
        if (uses.size() == 1) {
            if (!include_boundary_edges) continue;
            result_buffer.push_back(uses[0].first_raw);
            result_buffer.push_back(uses[0].second_raw);
            result_buffer.push_back(1); // sharp = true
            result_buffer.push_back(1); // triangle count
            result_buffer.push_back(uses[0].triangle_index);
            total_edges++;
            continue;
        }

        bool has_coplanar_continuous_pair = false;
        for (std::size_t i = 0; i < uses.size() && !has_coplanar_continuous_pair; ++i) {
            int first_start = canonical_indices[uses[i].first_raw];
            int first_end = canonical_indices[uses[i].second_raw];
            for (std::size_t j = i + 1; j < uses.size(); ++j) {
                int second_start = canonical_indices[uses[j].first_raw];
                int second_end = canonical_indices[uses[j].second_raw];
                bool opposite_winding = (first_start == second_end && first_end == second_start) ||
                                       (first_start == second_start && first_end == second_end);
                double dot = normal_dot(uses[i].normal, uses[j].normal);
                if (dot >= crease_dot_threshold && opposite_winding) {
                    has_coplanar_continuous_pair = true;
                    break;
                }
            }
        }
        if (has_coplanar_continuous_pair) continue;

        bool is_crease = false;
        for (std::size_t i = 0; i < uses.size() && !is_crease; ++i) {
            for (std::size_t j = i + 1; j < uses.size(); ++j) {
                double dot = normal_dot(uses[i].normal, uses[j].normal);
                if (dot > -0.90 && dot < crease_dot_threshold) {
                    is_crease = true;
                    break;
                }
            }
        }
        if (!is_crease) continue;

        bool sharp = false;
        for (std::size_t i = 0; i < uses.size() && !sharp; ++i) {
            for (std::size_t j = i + 1; j < uses.size(); ++j) {
                double dot = normal_dot(uses[i].normal, uses[j].normal);
                if (dot > -0.90 && dot < 0.85) {
                    sharp = true;
                    break;
                }
            }
        }

        std::vector<int> distinct_tris;
        distinct_tris.reserve(uses.size());
        for (const auto& u : uses) {
            if (std::find(distinct_tris.begin(), distinct_tris.end(), u.triangle_index) == distinct_tris.end()) {
                distinct_tris.push_back(u.triangle_index);
            }
        }

        result_buffer.push_back(uses[0].first_raw);
        result_buffer.push_back(uses[0].second_raw);
        result_buffer.push_back(sharp ? 1 : 0);
        result_buffer.push_back(static_cast<int>(distinct_tris.size()));
        for (int tri : distinct_tris) {
            result_buffer.push_back(tri);
        }
        total_edges++;
    }

    std::vector<int> final_array;
    final_array.reserve(result_buffer.size() + 1);
    final_array.push_back(total_edges);
    final_array.insert(final_array.end(), result_buffer.begin(), result_buffer.end());

    jintArray out = env->NewIntArray(static_cast<jsize>(final_array.size()));
    if (out != nullptr && !final_array.empty()) {
        env->SetIntArrayRegion(out, 0, static_cast<jsize>(final_array.size()), final_array.data());
    }
    return out;
}

JNIEXPORT jboolean JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeClipTriangles(
    JNIEnv* env, jclass,
    jobject in_positions_buffer, jint in_vertex_count,
    jobject in_indices_buffer, jint in_index_count,
    jdoubleArray clip_planes_data, jint plane_count,
    jobject out_positions_buffer, jint max_out_vertices,
    jobject out_indices_buffer, jint max_out_indices,
    jintArray out_counts
) {
    if (in_positions_buffer == nullptr || in_indices_buffer == nullptr ||
        out_positions_buffer == nullptr || out_indices_buffer == nullptr || out_counts == nullptr ||
        in_vertex_count <= 0 || in_index_count < 3 || plane_count <= 0) {
        return JNI_FALSE;
    }

    const auto* in_positions = static_cast<const float*>(env->GetDirectBufferAddress(in_positions_buffer));
    const auto* in_indices = static_cast<const int*>(env->GetDirectBufferAddress(in_indices_buffer));
    auto* out_positions = static_cast<float*>(env->GetDirectBufferAddress(out_positions_buffer));
    auto* out_indices = static_cast<int*>(env->GetDirectBufferAddress(out_indices_buffer));
    if (in_positions == nullptr || in_indices == nullptr || out_positions == nullptr || out_indices == nullptr) {
        return JNI_FALSE;
    }

    jdouble* planes_raw = env->GetDoubleArrayElements(clip_planes_data, nullptr);
    if (planes_raw == nullptr) return JNI_FALSE;

    std::vector<Plane3d> planes;
    planes.reserve(static_cast<std::size_t>(plane_count));
    for (int p = 0; p < plane_count; ++p) {
        planes.push_back(Plane3d{
            planes_raw[p * 4],
            planes_raw[p * 4 + 1],
            planes_raw[p * 4 + 2],
            planes_raw[p * 4 + 3],
        });
    }
    env->ReleaseDoubleArrayElements(clip_planes_data, planes_raw, JNI_ABORT);

    int out_vert_count = 0;
    int out_idx_count = 0;
    const int triangle_count = in_index_count / 3;

    std::vector<Point3d> current_poly;
    std::vector<Point3d> clipped_poly;
    current_poly.reserve(16);
    clipped_poly.reserve(16);

    for (int t = 0; t < triangle_count; ++t) {
        int i0 = in_indices[t * 3];
        int i1 = in_indices[t * 3 + 1];
        int i2 = in_indices[t * 3 + 2];
        if (i0 < 0 || i0 >= in_vertex_count || i1 < 0 || i1 >= in_vertex_count || i2 < 0 || i2 >= in_vertex_count) {
            continue;
        }

        current_poly.clear();
        current_poly.push_back(Point3d{in_positions[i0 * 3], in_positions[i0 * 3 + 1], in_positions[i0 * 3 + 2]});
        current_poly.push_back(Point3d{in_positions[i1 * 3], in_positions[i1 * 3 + 1], in_positions[i1 * 3 + 2]});
        current_poly.push_back(Point3d{in_positions[i2 * 3], in_positions[i2 * 3 + 1], in_positions[i2 * 3 + 2]});

        for (const auto& plane : planes) {
            if (current_poly.empty()) break;
            clipped_poly.clear();
            const std::size_t psize = current_poly.size();
            for (std::size_t i = 0; i < psize; ++i) {
                const auto& first = current_poly[i];
                const auto& second = current_poly[(i + 1) % psize];
                double d1 = plane.distance(first);
                double d2 = plane.distance(second);
                bool first_inside = d1 >= -1.0e-6;
                bool second_inside = d2 >= -1.0e-6;

                if (first_inside != second_inside) {
                    double denom = d1 - d2;
                    double ratio = (std::abs(denom) <= 1.0e-12) ? 0.0 : (d1 / denom);
                    clipped_poly.push_back(Point3d{
                        first.x + (second.x - first.x) * ratio,
                        first.y + (second.y - first.y) * ratio,
                        first.z + (second.z - first.z) * ratio,
                    });
                }
                if (second_inside) {
                    clipped_poly.push_back(second);
                }
            }
            current_poly = clipped_poly;
        }

        if (current_poly.size() >= 3) {
            const int poly_size = static_cast<int>(current_poly.size());
            const int needed_verts = poly_size;
            const int needed_indices = (poly_size - 2) * 3;
            if (out_vert_count + needed_verts > max_out_vertices || out_idx_count + needed_indices > max_out_indices) {
                break; // Buffer capacity reached
            }

            const int base = out_vert_count;
            for (const auto& pt : current_poly) {
                out_positions[out_vert_count * 3] = static_cast<float>(pt.x);
                out_positions[out_vert_count * 3 + 1] = static_cast<float>(pt.y);
                out_positions[out_vert_count * 3 + 2] = static_cast<float>(pt.z);
                out_vert_count++;
            }
            for (int i = 1; i < poly_size - 1; ++i) {
                out_indices[out_idx_count++] = base;
                out_indices[out_idx_count++] = base + i;
                out_indices[out_idx_count++] = base + i + 1;
            }
        }
    }

    jint counts[2] = {out_vert_count, out_idx_count};
    env->SetIntArrayRegion(out_counts, 0, 2, counts);
    return JNI_TRUE;
}

JNIEXPORT jintArray JNICALL
Java_com_example_viewer_1flutter_NativeBimCacheBridge_nativeDecideSpatialStreaming(
    JNIEnv* env, jclass,
    jdouble camera_pos_x, jdouble camera_pos_y, jdouble camera_pos_z,
    jdouble camera_fwd_x, jdouble camera_fwd_y, jdouble camera_fwd_z,
    jdoubleArray chunk_bounds_data,
    jlongArray chunk_bytes_data,
    jintArray chunk_priorities_data,
    jbooleanArray chunk_visibilities_data,
    jint chunk_count,
    jintArray resident_indices_data, jint resident_count,
    jint max_resident_chunks,
    jlong max_resident_bytes,
    jdouble always_resident_dist,
    jdouble stream_dist,
    jdouble hysteresis_mult,
    jdouble rear_dot_threshold
) {
    if (chunk_count <= 0) {
        // [loadCount=0, keepCount=0, evictCount=resident_count, targetBytesHigh=0, targetBytesLow=0, ...evict...]
        std::vector<int> empty_res(5 + resident_count, 0);
        empty_res[2] = resident_count;
        if (resident_count > 0 && resident_indices_data != nullptr) {
            jint* res_raw = env->GetIntArrayElements(resident_indices_data, nullptr);
            if (res_raw != nullptr) {
                for (int i = 0; i < resident_count; ++i) {
                    empty_res[5 + i] = res_raw[i];
                }
                env->ReleaseIntArrayElements(resident_indices_data, res_raw, JNI_ABORT);
            }
        }
        jintArray arr = env->NewIntArray(static_cast<jsize>(empty_res.size()));
        if (arr != nullptr) {
            env->SetIntArrayRegion(arr, 0, static_cast<jsize>(empty_res.size()), empty_res.data());
        }
        return arr;
    }

    jdouble* bounds_raw = env->GetDoubleArrayElements(chunk_bounds_data, nullptr);
    jlong* bytes_raw = env->GetLongArrayElements(chunk_bytes_data, nullptr);
    jint* prio_raw = env->GetIntArrayElements(chunk_priorities_data, nullptr);
    jboolean* vis_raw = env->GetBooleanArrayElements(chunk_visibilities_data, nullptr);
    jint* res_raw = resident_indices_data != nullptr ? env->GetIntArrayElements(resident_indices_data, nullptr) : nullptr;

    std::unordered_set<int> current_resident;
    if (res_raw != nullptr && resident_count > 0) {
        current_resident.reserve(static_cast<std::size_t>(resident_count));
        for (int i = 0; i < resident_count; ++i) {
            current_resident.insert(res_raw[i]);
        }
    }

    double fwd_len = std::sqrt(camera_fwd_x * camera_fwd_x + camera_fwd_y * camera_fwd_y + camera_fwd_z * camera_fwd_z);
    double fx = (fwd_len > 1.0e-9) ? (camera_fwd_x / fwd_len) : 0.0;
    double fy = (fwd_len > 1.0e-9) ? (camera_fwd_y / fwd_len) : 0.0;
    double fz = (fwd_len > 1.0e-9) ? (camera_fwd_z / fwd_len) : 1.0;

    struct NativeRanked {
        int index;
        double distance;
        double view_dot;
        int kind_priority;
        int64_t bytes;
        bool near;
    };

    std::vector<NativeRanked> ranked;
    ranked.reserve(static_cast<std::size_t>(std::min(chunk_count, max_resident_chunks * 4)));
    int nearest_index = -1;
    double nearest_distance = std::numeric_limits<double>::infinity();
    NativeRanked nearest_item{};

    for (int i = 0; i < chunk_count; ++i) {
        if (vis_raw != nullptr && !vis_raw[i]) continue;
        double minX = bounds_raw[i * 6];
        double minY = bounds_raw[i * 6 + 1];
        double minZ = bounds_raw[i * 6 + 2];
        double maxX = bounds_raw[i * 6 + 3];
        double maxY = bounds_raw[i * 6 + 4];
        double maxZ = bounds_raw[i * 6 + 5];

        double cx = (minX + maxX) * 0.5;
        double cy = (minY + maxY) * 0.5;
        double cz = (minZ + maxZ) * 0.5;

        double dx = cx - camera_pos_x;
        double dy = cy - camera_pos_y;
        double dz = cz - camera_pos_z;
        double dist = std::max(std::sqrt(dx * dx + dy * dy + dz * dz), 1.0e-9);
        double view_dot = (dx * fx + dy * fy + dz * fz) / dist;

        int priority = (prio_raw != nullptr) ? prio_raw[i] : 10;
        int64_t bytes = (bytes_raw != nullptr) ? std::max<int64_t>(bytes_raw[i], 0) : 0;
        bool is_near = dist <= always_resident_dist;

        NativeRanked cand{i, dist, view_dot, priority, bytes, is_near};
        if (dist < nearest_distance) {
            nearest_distance = dist;
            nearest_index = i;
            nearest_item = cand;
        }

        bool was_resident = current_resident.find(i) != current_resident.end();
        double dist_limit = stream_dist * (was_resident ? hysteresis_mult : 1.0);
        if (!is_near && (dist > dist_limit || view_dot < rear_dot_threshold)) {
            continue;
        }
        ranked.push_back(cand);
    }

    if (ranked.empty() && nearest_index >= 0) {
        ranked.push_back(nearest_item);
    }

    std::sort(ranked.begin(), ranked.end(), [](const NativeRanked& a, const NativeRanked& b) {
        if (a.kind_priority != b.kind_priority) return a.kind_priority < b.kind_priority;
        if (a.near != b.near) return a.near > b.near;
        if (std::abs(a.view_dot - b.view_dot) > 1.0e-6) return a.view_dot > b.view_dot;
        if (std::abs(a.distance - b.distance) > 1.0e-6) return a.distance < b.distance;
        return a.index < b.index;
    });

    std::unordered_set<int> target_set;
    target_set.reserve(static_cast<std::size_t>(std::min<int>(max_resident_chunks, static_cast<int>(ranked.size()))));
    int64_t target_bytes = 0;

    for (const auto& item : ranked) {
        if (static_cast<int>(target_set.size()) >= max_resident_chunks) break;
        if (!target_set.empty() && target_bytes + item.bytes > max_resident_bytes) continue;
        target_set.insert(item.index);
        target_bytes += item.bytes;
    }

    std::vector<int> load_order;
    for (const auto& item : ranked) {
        if (target_set.find(item.index) != target_set.end() && current_resident.find(item.index) == current_resident.end()) {
            load_order.push_back(item.index);
        }
    }

    std::vector<int> keep;
    std::vector<int> evict;
    if (res_raw != nullptr) {
        for (int i = 0; i < resident_count; ++i) {
            int idx = res_raw[i];
            if (target_set.find(idx) != target_set.end()) {
                keep.push_back(idx);
            } else {
                evict.push_back(idx);
            }
        }
    }

    if (bounds_raw) env->ReleaseDoubleArrayElements(chunk_bounds_data, bounds_raw, JNI_ABORT);
    if (bytes_raw) env->ReleaseLongArrayElements(chunk_bytes_data, bytes_raw, JNI_ABORT);
    if (prio_raw) env->ReleaseIntArrayElements(chunk_priorities_data, prio_raw, JNI_ABORT);
    if (vis_raw) env->ReleaseBooleanArrayElements(chunk_visibilities_data, vis_raw, JNI_ABORT);
    if (res_raw) env->ReleaseIntArrayElements(resident_indices_data, res_raw, JNI_ABORT);

    // Output layout:
    // [0]: load_order.size()
    // [1]: keep.size()
    // [2]: evict.size()
    // [3]: target_bytes >> 32
    // [4]: target_bytes & 0xFFFFFFFF
    // followed by load_order, keep, evict
    std::vector<int> out_data;
    out_data.reserve(5 + load_order.size() + keep.size() + evict.size());
    out_data.push_back(static_cast<int>(load_order.size()));
    out_data.push_back(static_cast<int>(keep.size()));
    out_data.push_back(static_cast<int>(evict.size()));
    out_data.push_back(static_cast<int>((target_bytes >> 32) & 0xFFFFFFFF));
    out_data.push_back(static_cast<int>(target_bytes & 0xFFFFFFFF));
    out_data.insert(out_data.end(), load_order.begin(), load_order.end());
    out_data.insert(out_data.end(), keep.begin(), keep.end());
    out_data.insert(out_data.end(), evict.begin(), evict.end());

    jintArray out = env->NewIntArray(static_cast<jsize>(out_data.size()));
    if (out != nullptr && !out_data.empty()) {
        env->SetIntArrayRegion(out, 0, static_cast<jsize>(out_data.size()), out_data.data());
    }
    return out;
}

} // extern "C"
