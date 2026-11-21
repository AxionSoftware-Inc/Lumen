#pragma once

#include "tbe/core/Document.hpp"
#include "tbe/core/GeometryService.hpp"
#include "tbe/core/PolygonTriangulation.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <numbers>
#include <numeric>
#include <set>
#include <sstream>
#include <stdexcept>
#include <utility>
#include <string>
#include <string_view>
#include <vector>
#include <map>
#include <optional>

#ifdef __ANDROID__
#include <android/log.h>
#define LOG_BENCH(...) __android_log_print(ANDROID_LOG_INFO, "TBE_BENCH", __VA_ARGS__)
#else
#define LOG_BENCH(...)
#endif

namespace tbe::core::detail {

inline constexpr auto epsilon = 1.0e-9;

inline double length(const Line2& line) {
    const auto dx = line.end.x - line.start.x;
    const auto dy = line.end.y - line.start.y;
    return std::sqrt((dx * dx) + (dy * dy));
}

inline double wall_centerline_length(const WallData& wall) {
    if (wall.arc.has_value()) {
        return std::abs(wall.arc->radius_meters * wall.arc->sweep_radians);
    }
    return length(wall.axis);
}

inline std::vector<Point2> wall_path_points(const WallData& wall) {
    if (!wall.arc.has_value()) {
        return {wall.axis.start, wall.axis.end};
    }

    const auto& arc = *wall.arc;
    const auto path_length = std::abs(arc.radius_meters * arc.sweep_radians);
    const auto segment_count = std::clamp(
        static_cast<int>(std::ceil(path_length / 0.18)),
        16,
        96
    );
    std::vector<Point2> points;
    points.reserve(static_cast<std::size_t>(segment_count) + 1);
    for (int index = 0; index <= segment_count; ++index) {
        const auto fraction = static_cast<double>(index) /
            static_cast<double>(segment_count);
        const auto angle = arc.start_angle_radians +
            (arc.sweep_radians * fraction);
        points.push_back(Point2{
            .x = arc.center.x + (std::cos(angle) * arc.radius_meters),
            .y = arc.center.y + (std::sin(angle) * arc.radius_meters),
        });
    }
    if (!points.empty()) {
        points.front() = wall.axis.start;
        points.back() = wall.axis.end;
    }
    return points;
}

inline Point2 add(Point2 left, Point2 right) {
    return Point2{.x = left.x + right.x, .y = left.y + right.y};
}

inline Point2 subtract(Point2 left, Point2 right) {
    return Point2{.x = left.x - right.x, .y = left.y - right.y};
}

inline Point2 scale(Point2 value, double factor) {
    return Point2{.x = value.x * factor, .y = value.y * factor};
}

inline Point2 unit_direction(Line2 line) {
    const auto line_length = length(line);
    return Point2{
        .x = (line.end.x - line.start.x) / line_length,
        .y = (line.end.y - line.start.y) / line_length,
    };
}

inline Point2 perpendicular_left(Point2 direction) {
    return Point2{.x = -direction.y, .y = direction.x};
}

inline bool between(double value, double first, double second) {
    return value >= (std::min(first, second) - epsilon) && value <= (std::max(first, second) + epsilon);
}

inline bool same_point(Point2 first, Point2 second) {
    return std::abs(first.x - second.x) < epsilon && std::abs(first.y - second.y) < epsilon;
}

inline void append_unique(std::vector<ElementId>& values, ElementId value) {
    if (std::find(values.begin(), values.end(), value) == values.end()) {
        values.push_back(value);
    }
}

inline std::optional<Point2> line_intersection(Line2 first, Line2 second) {
    const auto x1 = first.start.x;
    const auto y1 = first.start.y;
    const auto x2 = first.end.x;
    const auto y2 = first.end.y;
    const auto x3 = second.start.x;
    const auto y3 = second.start.y;
    const auto x4 = second.end.x;
    const auto y4 = second.end.y;

    const auto denominator = ((x1 - x2) * (y3 - y4)) - ((y1 - y2) * (x3 - x4));
    if (std::abs(denominator) < epsilon) {
        return std::nullopt;
    }

    const auto px = (((x1 * y2) - (y1 * x2)) * (x3 - x4) - (x1 - x2) * ((x3 * y4) - (y3 * x4))) / denominator;
    const auto py = (((x1 * y2) - (y1 * x2)) * (y3 - y4) - (y1 - y2) * ((x3 * y4) - (y3 * x4))) / denominator;

    return Point2{.x = px, .y = py};
}

inline std::optional<Point2> segment_intersection(Line2 first, Line2 second) {
    const auto intersection = line_intersection(first, second);
    if (!intersection.has_value()) {
        return std::nullopt;
    }
    if (!between(intersection->x, first.start.x, first.end.x) ||
        !between(intersection->y, first.start.y, first.end.y) ||
        !between(intersection->x, second.start.x, second.end.x) ||
        !between(intersection->y, second.start.y, second.end.y)) {
        return std::nullopt;
    }
    return intersection;
}

inline bool is_endpoint(Point2 point, Line2 line) {
    return same_point(point, line.start) || same_point(point, line.end);
}

inline std::string escape_json(std::string_view value) {
    std::string escaped;
    for (const auto ch : value) {
        if (ch == '"' || ch == '\\') {
            escaped.push_back('\\');
        }
        escaped.push_back(ch);
    }
    return escaped;
}

inline std::string escape_xml(std::string_view value) {
    std::string escaped;
    escaped.reserve(value.size());
    for (const auto ch : value) {
        switch (ch) {
        case '&': escaped.append("&amp;"); break;
        case '<': escaped.append("&lt;"); break;
        case '>': escaped.append("&gt;"); break;
        case '"': escaped.append("&quot;"); break;
        case '\'': escaped.append("&apos;"); break;
        default: escaped.push_back(ch); break;
        }
    }
    return escaped;
}

inline std::string svg_element_kind_name(ElementKind kind) {
    switch (kind) {
    case ElementKind::Level: return "level";
    case ElementKind::Wall: return "wall";
    case ElementKind::Door: return "door";
    case ElementKind::Window: return "window";
    case ElementKind::Room: return "room";
    case ElementKind::Roof: return "roof";
    case ElementKind::Column: return "column";
    case ElementKind::Beam: return "beam";
    case ElementKind::Stair: return "stair";
    case ElementKind::Slab: return "slab";
    case ElementKind::Proxy: return "proxy";
    }
    return "unknown";
}

inline std::string svg_hit_kind_name(ElementKind kind) {
    switch (kind) {
    case ElementKind::Wall: return "wall_body";
    case ElementKind::Door:
    case ElementKind::Window: return "opening";
    case ElementKind::Room: return "room_interior";
    case ElementKind::Roof: return "roof";
    case ElementKind::Column: return "column";
    case ElementKind::Beam: return "beam";
    case ElementKind::Stair: return "stair";
    case ElementKind::Slab: return "slab";
    case ElementKind::Proxy: return "proxy";
    case ElementKind::Level: return "level";
    }
    return "unknown";
}

inline std::string material_category_label(MaterialCategory category) {
    switch (category) {
    case MaterialCategory::Structural: return "structural";
    case MaterialCategory::Finish: return "finish";
    case MaterialCategory::Insulation: return "insulation";
    case MaterialCategory::Glass: return "glass";
    case MaterialCategory::Generic: return "generic";
    }
    return "generic";
}

inline void normalize_wall_layer_semantics(
    std::vector<WallAssemblyLayer>& layers,
    int& core_start_layer,
    int& core_end_layer
) {
    for (auto& layer : layers) {
        if (layer.side == WallLayerSide::Unspecified) {
            if (layer.function == WallLayerFunction::ExteriorFinish) {
                layer.side = WallLayerSide::Exterior;
            } else if (layer.function == WallLayerFunction::InteriorFinish) {
                layer.side = WallLayerSide::Interior;
            }
        }
    }

    if (core_start_layer >= 0 || core_end_layer >= 0) {
        if (core_start_layer >= 0 && core_end_layer >= core_start_layer &&
            core_end_layer < static_cast<int>(layers.size())) {
            for (std::size_t index = 0; index < layers.size(); ++index) {
                if (static_cast<int>(index) >= core_start_layer &&
                    static_cast<int>(index) <= core_end_layer) {
                    layers[index].function = WallLayerFunction::Core;
                } else if (layers[index].function == WallLayerFunction::Core) {
                    layers[index].function = WallLayerFunction::Generic;
                }
            }
        }
        return;
    }

    int first_core = -1;
    int last_core = -1;
    for (std::size_t index = 0; index < layers.size(); ++index) {
        if (layers[index].function != WallLayerFunction::Core) {
            continue;
        }
        if (first_core < 0) {
            first_core = static_cast<int>(index);
        }
        last_core = static_cast<int>(index);
    }
    core_start_layer = first_core;
    core_end_layer = last_core;
}

} // namespace tbe::core::detail

