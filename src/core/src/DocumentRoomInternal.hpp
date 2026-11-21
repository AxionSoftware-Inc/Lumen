#pragma once

#include "DocumentInternal.hpp"

#include <algorithm>
#include <cmath>
#include <utility>
#include <vector>

namespace tbe::core {
using namespace detail;

inline bool is_horizontal(const Line2& line) {
    return near(line.start.y, line.end.y) && !near(line.start.x, line.end.x);
}

inline bool is_vertical(const Line2& line) {
    return near(line.start.x, line.end.x) && !near(line.start.y, line.end.y);
}

inline double min_x(const Line2& line) {
    return std::min(line.start.x, line.end.x);
}

inline double max_x(const Line2& line) {
    return std::max(line.start.x, line.end.x);
}

inline double min_y(const Line2& line) {
    return std::min(line.start.y, line.end.y);
}

inline double max_y(const Line2& line) {
    return std::max(line.start.y, line.end.y);
}

struct IntervalWallRef {
    ElementId wall_id{};
    double fixed{};
    double range_min{};
    double range_max{};
};

struct RoomCandidate {
    std::vector<ElementId> boundary_wall_ids{};
    std::vector<ElementId> boundary_edge_wall_ids{};
    std::vector<Point2> boundary_polygon{};
    double area_square_meters{};
    double perimeter_meters{};
    ElementId level_id{};
};

struct GraphWallRef {
    ElementId id{};
    const WallData* wall{};
};

inline std::vector<RoomCandidate> graph_room_candidates(
    const std::vector<GraphWallRef>& walls,
    ElementId level_id
) {
    constexpr auto endpoint_tolerance = 0.35;
    if (walls.size() < 3) {
        return {};
    }

    struct Segment {
        Point2 start{};
        Point2 end{};
        ElementId wall_id{};
        std::size_t wall_index{};
        std::vector<double> split_params{0.0, 1.0};
    };
    std::vector<Segment> segments;
    segments.reserve(walls.size());
    for (std::size_t index = 0; index < walls.size(); ++index) {
        if (walls[index].wall == nullptr || length(walls[index].wall->axis) <= epsilon) {
            continue;
        }
        segments.push_back(Segment{
            .start = walls[index].wall->axis.start,
            .end = walls[index].wall->axis.end,
            .wall_id = walls[index].id,
            .wall_index = index,
        });
    }
    if (segments.size() < 3) {
        return {};
    }

    // T-junction projection and crossing intersection splits
    for (std::size_t i = 0; i < segments.size(); ++i) {
        auto& seg_i = segments[i];
        const auto ab = subtract(seg_i.end, seg_i.start);
        const auto len_sq = (ab.x * ab.x) + (ab.y * ab.y);
        if (len_sq < 1e-6) continue;

        for (std::size_t j = 0; j < segments.size(); ++j) {
            if (i == j) continue;
            auto& seg_j = segments[j];

            const auto check_endpoint = [&](Point2 p, bool is_start) {
                const auto t = (((p.x - seg_i.start.x) * ab.x) + ((p.y - seg_i.start.y) * ab.y)) / len_sq;
                if (t >= 0.01 && t <= 0.99) {
                    const auto proj = Point2{
                        .x = seg_i.start.x + (t * ab.x),
                        .y = seg_i.start.y + (t * ab.y),
                    };
                    const auto dist_sq = ((p.x - proj.x) * (p.x - proj.x)) + ((p.y - proj.y) * (p.y - proj.y));
                    if (dist_sq <= endpoint_tolerance * endpoint_tolerance) {
                        seg_i.split_params.push_back(t);
                        if (is_start) {
                            seg_j.start = proj;
                        } else {
                            seg_j.end = proj;
                        }
                    }
                }
            };
            check_endpoint(seg_j.start, true);
            check_endpoint(seg_j.end, false);

            if (i < j) {
                const auto cd = subtract(seg_j.end, seg_j.start);
                const auto cross = (ab.x * cd.y) - (ab.y * cd.x);
                if (std::abs(cross) > 1e-6) {
                    const auto qpx = seg_j.start.x - seg_i.start.x;
                    const auto qpy = seg_j.start.y - seg_i.start.y;
                    const auto t = ((qpx * cd.y) - (qpy * cd.x)) / cross;
                    const auto u = ((qpx * ab.y) - (qpy * ab.x)) / cross;
                    if (t > 0.01 && t < 0.99 && u > 0.01 && u < 0.99) {
                        seg_i.split_params.push_back(t);
                        seg_j.split_params.push_back(u);
                    }
                }
            }
        }
    }

    struct GraphNode {
        Point2 point{};
    };
    std::vector<GraphNode> nodes;
    const auto get_or_create_node = [&](Point2 p) -> std::size_t {
        for (std::size_t idx = 0; idx < nodes.size(); ++idx) {
            if (std::hypot(nodes[idx].point.x - p.x, nodes[idx].point.y - p.y) <= endpoint_tolerance) {
                return idx;
            }
        }
        nodes.push_back(GraphNode{.point = p});
        return nodes.size() - 1;
    };

    struct HalfEdge {
        std::size_t from{};
        std::size_t to{};
        std::size_t twin{};
        ElementId wall_id{};
        std::vector<Point2> path{};
    };
    std::vector<HalfEdge> half_edges;
    std::vector<std::vector<std::size_t>> outgoing;

    for (auto& seg : segments) {
        std::sort(seg.split_params.begin(), seg.split_params.end());
        std::vector<double> clean;
        for (const auto p : seg.split_params) {
            if (clean.empty() || std::abs(p - clean.back()) > 1e-4) {
                clean.push_back(p);
            }
        }
        const auto ab = subtract(seg.end, seg.start);
        for (std::size_t k = 0; k + 1 < clean.size(); ++k) {
            const auto t1 = clean[k];
            const auto t2 = clean[k + 1];
            const auto p1 = Point2{.x = seg.start.x + (ab.x * t1), .y = seg.start.y + (ab.y * t1)};
            const auto p2 = Point2{.x = seg.start.x + (ab.x * t2), .y = seg.start.y + (ab.y * t2)};
            if (std::hypot(p2.x - p1.x, p2.y - p1.y) < 0.03) continue;

            const auto from = get_or_create_node(p1);
            const auto to = get_or_create_node(p2);
            if (from == to) continue;

            if (outgoing.size() < nodes.size()) {
                outgoing.resize(nodes.size());
            }

            const auto forward = half_edges.size();
            std::vector<Point2> sub_path;
            if (walls[seg.wall_index].wall != nullptr && walls[seg.wall_index].wall->arc.has_value() && clean.size() == 2) {
                sub_path = wall_path_points(*walls[seg.wall_index].wall);
            } else {
                sub_path = {p1, p2};
            }
            half_edges.push_back(HalfEdge{
                .from = from,
                .to = to,
                .twin = forward + 1,
                .wall_id = seg.wall_id,
                .path = sub_path,
            });
            half_edges.push_back(HalfEdge{
                .from = to,
                .to = from,
                .twin = forward,
                .wall_id = seg.wall_id,
                .path = std::vector<Point2>(sub_path.rbegin(), sub_path.rend()),
            });
            outgoing[from].push_back(forward);
            outgoing[to].push_back(forward + 1);
        }
    }

    for (auto& edges : outgoing) {
        std::sort(edges.begin(), edges.end(), [&](std::size_t first, std::size_t second) {
            const auto& first_edge = half_edges[first];
            const auto& second_edge = half_edges[second];
            const auto first_direction = first_edge.path.size() >= 2
                ? subtract(first_edge.path[1], first_edge.path[0])
                : subtract(nodes[first_edge.to].point, nodes[first_edge.from].point);
            const auto second_direction = second_edge.path.size() >= 2
                ? subtract(second_edge.path[1], second_edge.path[0])
                : subtract(nodes[second_edge.to].point, nodes[second_edge.from].point);
            const auto first_angle = std::atan2(
                first_direction.y,
                first_direction.x);
            const auto second_angle = std::atan2(
                second_direction.y,
                second_direction.x);
            return first_angle < second_angle;
        });
    }

    std::vector<bool> visited(half_edges.size(), false);
    std::vector<RoomCandidate> candidates;
    for (std::size_t start_edge = 0; start_edge < half_edges.size(); ++start_edge) {
        if (visited[start_edge]) {
            continue;
        }
        std::vector<Point2> polygon;
        std::vector<ElementId> boundary_wall_ids;
        std::vector<ElementId> boundary_edge_wall_ids;
        auto current_edge = start_edge;
        auto closed = false;
        for (std::size_t guard = 0; guard <= half_edges.size() + 2; ++guard) {
            if (visited[current_edge]) {
                closed = current_edge == start_edge;
                break;
            }
            visited[current_edge] = true;
            const auto& edge = half_edges[current_edge];
            for (std::size_t path_index = 0; path_index < edge.path.size(); ++path_index) {
                const auto point = edge.path[path_index];
                if (polygon.empty() || !same_point(polygon.back(), point)) {
                    polygon.push_back(point);
                }
                if (path_index + 1 < edge.path.size()) {
                    boundary_edge_wall_ids.push_back(edge.wall_id);
                }
            }
            append_unique(boundary_wall_ids, edge.wall_id);

            const auto& next_edges = outgoing[edge.to];
            const auto reverse = edge.twin;
            const auto reverse_it = std::find(next_edges.begin(), next_edges.end(), reverse);
            if (reverse_it == next_edges.end() || next_edges.empty()) {
                break;
            }
            const auto reverse_index = static_cast<std::size_t>(std::distance(next_edges.begin(), reverse_it));
            current_edge = next_edges[(reverse_index + next_edges.size() - 1) % next_edges.size()];
        }
        if (!closed || polygon.size() < 3 || boundary_wall_ids.size() < 3) {
            continue;
        }
        if (polygon.size() > 1 && same_point(polygon.front(), polygon.back())) {
            polygon.pop_back();
        }
        if (boundary_edge_wall_ids.size() != polygon.size()) {
            continue;
        }
        const auto signed_area = polygon_signed_area(polygon);
        // With the clockwise predecessor walk, bounded faces are CCW and the
        // unbounded exterior face is CW. Keeping only positive faces prevents
        // the outer shell from becoming a Room.
        if (signed_area <= 1.0e-6) {
            continue;
        }
        auto perimeter = 0.0;
        for (std::size_t index = 0; index < polygon.size(); ++index) {
            const auto& first = polygon[index];
            const auto& second = polygon[(index + 1) % polygon.size()];
            perimeter += std::hypot(second.x - first.x, second.y - first.y);
        }
        candidates.push_back(RoomCandidate{
            .boundary_wall_ids = std::move(boundary_wall_ids),
            .boundary_edge_wall_ids = std::move(boundary_edge_wall_ids),
            .boundary_polygon = std::move(polygon),
            .area_square_meters = signed_area,
            .perimeter_meters = perimeter,
            .level_id = level_id,
        });
    }
    return candidates;
}

} // namespace tbe::core
