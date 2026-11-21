#include "tbe/api/EngineApi.hpp"

#include "RuntimeSceneCache.hpp"
#include "BuiltinFamilyMeshes.hpp"

#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"
#include "tbe/core/IfcExchange.hpp"
#include "tbe/core/JobSystem.hpp"
#include "tbe/core/GeometryService.hpp"
#include "tbe/core/PolygonTriangulation.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iomanip>
#include <map>
#include <numeric>
#include <set>
#include <sstream>
#include <stdexcept>
#include <thread>
#include <limits>
#include <utility>
#ifdef __ANDROID__
#include <android/log.h>
#define LOG_BENCH(...) __android_log_print(ANDROID_LOG_INFO, "TBE_BENCH", __VA_ARGS__)
#else
#define LOG_BENCH(...)
#endif

namespace tbe::api {

namespace {

inline constexpr std::string_view kEngineVersion = "TabletBimEngine 0.1.0";
inline constexpr std::string_view kCoreVersion = "tbe_core 0.1.0";
inline constexpr std::string_view kApiVersion = "tbe_api 0.1.0";

using tbe::core::Document;
using tbe::core::Element;
using tbe::core::ElementId;
using tbe::core::Line2;
using tbe::core::MeshBuffer;
using tbe::core::Point2;
using tbe::core::Point3;
using tbe::core::Project;
using tbe::core::UnitSettings;

ApiMaterialCategory to_api_material_category(tbe::core::MaterialCategory category);
ApiWallLayerFunction to_api_layer_function(tbe::core::WallLayerFunction function);
ApiWallLayerSide to_api_layer_side(tbe::core::WallLayerSide side);
ApiWallTypeCategory to_api_wall_type_category(tbe::core::WallTypeCategory category);

struct SessionTransaction {
    std::string name{};
    std::string before_json{};
    std::string after_json{};
};

struct JsonPatchResult {
    std::string json{};
    int changes{};
    std::vector<std::string> messages{};
};

struct SpatialEntry {
    ElementId element_id{};
    ElementId level_id{};
    ApiElementKind kind{ApiElementKind::Unknown};
    HitKind preferred_hit_kind{HitKind::None};
    AABB2D bounds{};
    std::vector<Point2> polygon{};
    Line2 axis{};
    double thickness_meters{};
    bool curved_wall{false};
};

struct LevelSpatialIndex {
    std::vector<SpatialEntry> entries{};
    std::map<std::pair<int, int>, std::vector<std::size_t>> buckets{};
    double cell_size_meters{2.0};
};

bool is_non_clean(FreshnessState state) {
    return state == FreshnessState::Dirty || state == FreshnessState::Stale || state == FreshnessState::Failed;
}

bool has_cached_state(FreshnessState state) {
    return state == FreshnessState::Clean || state == FreshnessState::Stale;
}

std::size_t recommended_final_compute_workers() {
    // Keep one logical core available for Flutter/Filament and the OS. The
    // remaining read-only final jobs may run in parallel; cap the pool so a
    // large ARM CPU does not turn an explicit report/export into a thermal
    // spike. This is a compute budget, not a "two-core engine" limit.
    const auto logical_cores = std::max(1u, std::thread::hardware_concurrency());
    if (logical_cores <= 2u) {
        return 1;
    }
    return std::min<std::size_t>(4u, static_cast<std::size_t>(logical_cores - 1u));
}

[[maybe_unused]] MeshBuffer make_family_box_mesh(Point2 center, double width_meters, double depth_meters, double height_meters) {
    const auto x0 = center.x - (width_meters * 0.5);
    const auto x1 = center.x + (width_meters * 0.5);
    const auto y0 = center.y - (depth_meters * 0.5);
    const auto y1 = center.y + (depth_meters * 0.5);
    MeshBuffer mesh;
    mesh.vertices = {
        {.x = x0, .y = y0, .z = 0.0},
        {.x = x1, .y = y0, .z = 0.0},
        {.x = x1, .y = y1, .z = 0.0},
        {.x = x0, .y = y1, .z = 0.0},
        {.x = x0, .y = y0, .z = height_meters},
        {.x = x1, .y = y0, .z = height_meters},
        {.x = x1, .y = y1, .z = height_meters},
        {.x = x0, .y = y1, .z = height_meters},
    };
    mesh.indices = {
        0, 3, 2, 0, 2, 1,
        4, 5, 6, 4, 6, 7,
        0, 1, 5, 0, 5, 4,
        1, 2, 6, 1, 6, 5,
        2, 3, 7, 2, 7, 6,
        3, 0, 4, 3, 4, 7,
    };
    return mesh;
}

std::string family_plan_symbol(
    double width_meters,
    double depth_meters,
    std::string_view category,
    std::string_view asset_id = {},
    std::string_view name = {}
) {
    const auto hw = width_meters * 0.5;
    const auto hd = depth_meters * 0.5;
    std::ostringstream svg;
    svg << std::fixed << std::setprecision(4);
    svg << "<svg viewBox=\"" << -hw << ' ' << -hd << ' ' << width_meters << ' ' << depth_meters
        << "\" data-family-category=\"" << category << "\">";

    auto rect = [&](double x0, double y0, double x1, double y1) {
        svg << "<path d=\"M " << x0 << ' ' << y0
            << " L " << x1 << ' ' << y0
            << " L " << x1 << ' ' << y1
            << " L " << x0 << ' ' << y1
            << " Z\"/>";
    };

    auto line = [&](double x0, double y0, double x1, double y1) {
        svg << "<path d=\"M " << x0 << ' ' << y0
            << " L " << x1 << ' ' << y1 << "\"/>";
    };

    auto circle = [&](double cx, double cy, double r, int segments = 16) {
        svg << "<path d=\"";
        for (int i = 0; i < segments; ++i) {
            const auto angle = i * 2.0 * M_PI / segments;
            const auto x = cx + r * std::cos(angle);
            const auto y = cy + r * std::sin(angle);
            if (i == 0) svg << "M " << x << ' ' << y;
            else svg << " L " << x << ' ' << y;
        }
        svg << " Z\"/>";
    };

    auto oval = [&](double cx, double cy, double rx, double ry, int segments = 18) {
        svg << "<path d=\"";
        for (int i = 0; i < segments; ++i) {
            const auto angle = i * 2.0 * M_PI / segments;
            const auto x = cx + rx * std::cos(angle);
            const auto y = cy + ry * std::sin(angle);
            if (i == 0) svg << "M " << x << ' ' << y;
            else svg << " L " << x << ' ' << y;
        }
        svg << " Z\"/>";
    };

    auto rounded_rect = [&](double x0, double y0, double x1, double y1, double r) {
        r = std::min(r, std::min((x1 - x0) * 0.5, (y1 - y0) * 0.5));
        if (r <= 0.005) {
            rect(x0, y0, x1, y1);
            return;
        }
        svg << "<path d=\"M " << x0 + r << ' ' << y0
            << " L " << x1 - r << ' ' << y0
            << " L " << x1 << ' ' << y0 + r
            << " L " << x1 << ' ' << y1 - r
            << " L " << x1 - r << ' ' << y1
            << " L " << x0 + r << ' ' << y1
            << " L " << x0 << ' ' << y1 - r
            << " L " << x0 << ' ' << y0 + r
            << " Z\"/>";
    };

    auto arc = [&](double cx, double cy, double r, double start_angle, double sweep_angle, int segments = 14) {
        svg << "<path d=\"";
        for (int i = 0; i <= segments; ++i) {
            const auto angle = start_angle + sweep_angle * (static_cast<double>(i) / segments);
            const auto x = cx + r * std::cos(angle);
            const auto y = cy + r * std::sin(angle);
            if (i == 0) svg << "M " << x << ' ' << y;
            else svg << " L " << x << ' ' << y;
        }
        svg << "\"/>";
    };

    std::string key;
    for (char c : asset_id) key += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    key += ' ';
    for (char c : name) key += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    key += ' ';
    for (char c : category) key += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));

    if (key.find("sectional") != std::string::npos || (key.find("sofa") != std::string::npos && key.find("-l-") != std::string::npos)) {
        // Architectural Sectional L-Sofa
        const auto cw = width_meters * 0.38;
        const auto main_d = depth_meters * 0.50;
        const auto back_d = std::min(0.22, depth_meters * 0.14);
        const auto arm_w = std::min(0.18, width_meters * 0.08);

        // L-shaped outer perimeter
        svg << "<path d=\"M " << -hw << ' ' << -hd
            << " L " << hw << ' ' << -hd
            << " L " << hw << ' ' << -hd + main_d
            << " L " << -hw + cw << ' ' << -hd + main_d
            << " L " << -hw + cw << ' ' << hd
            << " L " << -hw << ' ' << hd << " Z\"/>";

        rect(-hw, -hd, hw, -hd + back_d);
        rect(-hw, -hd, -hw + arm_w, hd);
        rect(hw - arm_w, -hd, hw, -hd + main_d);
        line(-hw + cw, -hd + back_d, -hw + cw, -hd + main_d);
        const auto mid_x = (-hw + cw + hw - arm_w) * 0.5;
        line(mid_x, -hd + back_d, mid_x, -hd + main_d);
        line(-hw + arm_w, -hd + back_d, -hw + cw, -hd + main_d);
    } else if (key.find("sofa") != std::string::npos || key.find("couch") != std::string::npos || key.find("divan") != std::string::npos) {
        // Straight 3-Seat or 2-Seat Sofa
        const auto back_d = std::min(0.24, depth_meters * 0.26);
        const auto arm_w = std::min(0.18, width_meters * 0.12);
        rounded_rect(-hw, -hd, hw, hd, 0.06);
        rounded_rect(-hw, -hd, hw, -hd + back_d, 0.04);
        rounded_rect(-hw, -hd, -hw + arm_w, hd, 0.04);
        rounded_rect(hw - arm_w, -hd, hw, hd, 0.04);
        const auto seat_x0 = -hw + arm_w;
        const auto seat_x1 = hw - arm_w;
        const auto seat_w = seat_x1 - seat_x0;
        if (width_meters >= 1.7) {
            rounded_rect(seat_x0 + 0.01, -hd + back_d + 0.02, seat_x0 + seat_w / 3.0 - 0.01, hd - 0.02, 0.03);
            rounded_rect(seat_x0 + seat_w / 3.0 + 0.01, -hd + back_d + 0.02, seat_x0 + seat_w * 2.0 / 3.0 - 0.01, hd - 0.02, 0.03);
            rounded_rect(seat_x0 + seat_w * 2.0 / 3.0 + 0.01, -hd + back_d + 0.02, seat_x1 - 0.01, hd - 0.02, 0.03);
        } else {
            rounded_rect(seat_x0 + 0.01, -hd + back_d + 0.02, seat_x0 + seat_w * 0.5 - 0.01, hd - 0.02, 0.03);
            rounded_rect(seat_x0 + seat_w * 0.5 + 0.01, -hd + back_d + 0.02, seat_x1 - 0.01, hd - 0.02, 0.03);
        }
    } else if (key.find("office") != std::string::npos && key.find("chair") != std::string::npos) {
        // Ergonomic Office Task Chair with 5-star castor base
        const auto br = std::min(hw, hd) * 0.95;
        for (int i = 0; i < 5; ++i) {
            const auto a = -M_PI * 0.5 + i * (2.0 * M_PI / 5.0);
            line(0.0, 0.0, br * std::cos(a), br * std::sin(a));
            circle(br * std::cos(a), br * std::sin(a), 0.03, 8);
        }
        circle(0.0, 0.0, 0.06, 12);
        rounded_rect(-hw * 0.65, -hd * 0.35, hw * 0.65, hd * 0.65, 0.08);
        rounded_rect(-hw * 0.58, -hd * 0.85, hw * 0.58, -hd * 0.32, 0.06);
    } else if (key.find("armchair") != std::string::npos || (key.find("chair") != std::string::npos && width_meters >= 0.70 && depth_meters >= 0.70)) {
        // Lounge Armchair
        rounded_rect(-hw, -hd, hw, hd, 0.08);
        const auto arm_w = width_meters * 0.16;
        rounded_rect(-hw, -hd, -hw + arm_w, hd * 0.85, 0.04);
        rounded_rect(hw - arm_w, -hd, hw, hd * 0.85, 0.04);
        rounded_rect(-hw, -hd, hw, -hd + depth_meters * 0.25, 0.04);
        rounded_rect(-hw + arm_w + 0.02, -hd + depth_meters * 0.25 + 0.02, hw - arm_w - 0.02, hd - 0.02, 0.05);
    } else if (key.find("chair") != std::string::npos || key.find("stul") != std::string::npos) {
        // Dining Chair
        const auto front_hw = hw * 0.88;
        const auto back_hw = hw * 0.72;
        svg << "<path d=\"M " << -back_hw << ' ' << -hd + 0.06
            << " L " << back_hw << ' ' << -hd + 0.06
            << " L " << front_hw << ' ' << hd - 0.02
            << " L " << -front_hw << ' ' << hd - 0.02 << " Z\"/>";
        rounded_rect(-hw * 0.82, -hd, hw * 0.82, -hd + depth_meters * 0.15, 0.03);
    } else if (key.find("coffee") != std::string::npos || key.find("jurnal") != std::string::npos) {
        // Capsule Coffee Table
        rounded_rect(-hw, -hd, hw, hd, std::min(hw, hd) * 0.35);
        line(-hw * 0.6, 0.0, hw * 0.6, 0.0);
    } else if (key.find("island") != std::string::npos || (key.find("kitchen") != std::string::npos && key.find("table") != std::string::npos)) {
        // Kitchen Island with Bar Stools
        rounded_rect(-hw, -hd, hw, hd, 0.05);
        const auto bar_y = hd - depth_meters * 0.35;
        line(-hw, bar_y, hw, bar_y);
        const auto stool_r = std::min(0.18, width_meters * 0.10);
        const auto stool_y = hd - stool_r - 0.04;
        const auto stool_spacing = width_meters / 4.0;
        for (int i = 1; i <= 3; ++i) {
            const auto sx = -hw + i * stool_spacing;
            circle(sx, stool_y, stool_r, 16);
            circle(sx, stool_y, stool_r * 0.35, 10);
        }
    } else if (key.find("dining") != std::string::npos && key.find("table") != std::string::npos) {
        // Dining Table with Surrounding Chairs
        const auto in_x = width_meters * 0.08;
        const auto in_y = depth_meters * 0.08;
        rounded_rect(-hw + in_x, -hd + in_y, hw - in_x, hd - in_y, 0.06);
        const auto cw = 0.42;
        const auto cd = 0.36;
        const auto count = width_meters >= 1.8 ? 3 : 2;
        const auto spacing = (width_meters - in_x * 2.0) / (count + 1);
        for (int i = 1; i <= count; ++i) {
            const auto cx = -hw + in_x + i * spacing;
            rounded_rect(cx - cw * 0.5, -hd, cx + cw * 0.5, -hd + cd, 0.04);
            rounded_rect(cx - cw * 0.5, hd - cd, cx + cw * 0.5, hd, 0.04);
        }
        if (depth_meters >= 0.85) {
            rounded_rect(-hw, -cw * 0.5, -hw + cd, cw * 0.5, 0.04);
            rounded_rect(hw - cd, -cw * 0.5, hw, cw * 0.5, 0.04);
        }
    } else if (key.find("nightstand") != std::string::npos || key.find("bedside") != std::string::npos || key.find("tumba") != std::string::npos) {
        // Bedside Nightstand with Lamp
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        line(-hw + 0.03, hd - 0.06, hw - 0.03, hd - 0.06);
        circle(0.0, 0.0, std::min(hw, hd) * 0.42, 16);
        circle(0.0, 0.0, std::min(hw, hd) * 0.15, 10);
    } else if (key.find("bookshelf") != std::string::npos || key.find("kitob") != std::string::npos) {
        // Bookshelf with Shelves & Book Spines
        rect(-hw, -hd, hw, hd);
        line(-hw * 0.33, -hd, -hw * 0.33, hd);
        line(hw * 0.33, -hd, hw * 0.33, hd);
        for (double x = -hw + 0.08; x < hw - 0.08; x += 0.12) {
            line(x, -hd + 0.04, x, hd - 0.04);
        }
        line(-hw * 0.33 + 0.04, -hd + 0.04, -hw * 0.33 + 0.16, hd - 0.04);
    } else if (key.find("wardrobe") != std::string::npos || key.find("closet") != std::string::npos || key.find("garderob") != std::string::npos) {
        // Wardrobe with Hanger Rod & Hangers
        rect(-hw, -hd, hw, hd);
        line(0.0, -hd, 0.0, hd);
        line(-hw + 0.05, 0.0, hw - 0.05, 0.0);
        const auto step = width_meters / 5.0;
        for (int i = 1; i <= 4; ++i) {
            const auto x = -hw + i * step;
            svg << "<path d=\"M " << x - 0.08 << ' ' << 0.08
                << " L " << x << ' ' << -0.04
                << " L " << x + 0.08 << ' ' << 0.08 << " Z\"/>";
        }
    } else if (key.find("storage") != std::string::npos || key.find("cabinet") != std::string::npos || key.find("shkaf") != std::string::npos) {
        // Storage Cabinet with Multi-door Splits
        rect(-hw, -hd, hw, hd);
        const auto door_w = width_meters >= 2.0 ? width_meters / 4.0 : (width_meters >= 1.0 ? width_meters / 2.0 : width_meters);
        for (double x = -hw + door_w; x < hw - 0.05; x += door_w) {
            line(x, -hd, x, hd);
            rect(x - 0.02, hd - 0.06, x + 0.02, hd - 0.02);
        }
    } else if (key.find("bed") != std::string::npos || key.find("karavot") != std::string::npos) {
        // Architectural Bed with Headboard, Pillows & Duvet
        const auto hb_d = std::min(0.14, depth_meters * 0.09);
        rounded_rect(-hw, -hd, hw, hd, 0.06);
        rounded_rect(-hw, -hd, hw, -hd + hb_d, 0.03);
        const auto p_d = std::min(0.42, depth_meters * 0.22);
        const auto p_y0 = -hd + hb_d + 0.05;
        const auto p_y1 = p_y0 + p_d;
        if (width_meters >= 1.35) {
            const auto gap = std::max(0.06, width_meters * 0.05);
            const auto p_w = (width_meters - gap * 3.0) * 0.5;
            rounded_rect(-hw + gap, p_y0, -hw + gap + p_w, p_y1, 0.06);
            line(-hw + gap + p_w * 0.3, p_y0 + p_d * 0.5, -hw + gap + p_w * 0.7, p_y0 + p_d * 0.5);
            rounded_rect(hw - gap - p_w, p_y0, hw - gap, p_y1, 0.06);
            line(hw - gap - p_w * 0.7, p_y0 + p_d * 0.5, hw - gap - p_w * 0.3, p_y0 + p_d * 0.5);
        } else {
            const auto p_w = width_meters * 0.65;
            rounded_rect(-p_w * 0.5, p_y0, p_w * 0.5, p_y1, 0.06);
            line(-p_w * 0.2, p_y0 + p_d * 0.5, p_w * 0.2, p_y0 + p_d * 0.5);
        }
        const auto duvet_y = -hd + depth_meters * 0.58;
        line(-hw, duvet_y, hw, duvet_y);
        line(-hw, duvet_y + 0.05, hw, duvet_y + 0.05);
    } else if (key.find("desk") != std::string::npos) {
        // Office Work Desk with Tucked Chair
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        rounded_rect(hw - 0.40, -hd + 0.05, hw - 0.05, hd - 0.05, 0.03);
        rect(-0.25, -0.15, 0.15, 0.15);
        circle(hw - 0.12, -hd + 0.12, 0.035, 10);
        rounded_rect(-0.24, 0.05, 0.24, hd + 0.18, 0.06);
    } else if (key.find("table") != std::string::npos || key.find("stol") != std::string::npos) {
        // Table
        rounded_rect(-hw, -hd, hw, hd, 0.05);
        rounded_rect(-hw + 0.05, -hd + 0.05, hw - 0.05, hd - 0.05, 0.03);
        line(-hw * 0.6, 0.0, hw * 0.6, 0.0);
    } else if (key.find("toilet") != std::string::npos || key.find("unitaz") != std::string::npos) {
        // Toilet Fixture: Cistern + Oval Bowl + Inner Rim
        const auto tank_d = depth_meters * 0.30;
        const auto tank_y1 = -hd + tank_d;
        rounded_rect(-hw, -hd, hw, tank_y1, 0.04);
        oval(0.0, -hd + tank_d * 0.5, 0.045, 0.025, 12);
        const auto bowl_cy = tank_y1 + (depth_meters - tank_d) * 0.5;
        const auto bowl_rx = hw * 0.88;
        const auto bowl_ry = (depth_meters - tank_d) * 0.5;
        oval(0.0, bowl_cy, bowl_rx, bowl_ry, 20);
        oval(0.0, bowl_cy + 0.02, bowl_rx * 0.60, bowl_ry * 0.70, 16);
        circle(0.0, bowl_cy + bowl_ry * 0.35, 0.035, 10);
    } else if (key.find("bathtub") != std::string::npos || key.find("vanna") != std::string::npos) {
        // Bathtub: Rim + Basin + Drain + Mixer
        rounded_rect(-hw, -hd, hw, hd, 0.05);
        rounded_rect(-hw + 0.08, -hd + 0.08, hw - 0.08, hd - 0.08, 0.16);
        circle(-hw + 0.22, 0.0, 0.04, 12);
        rect(-hw + 0.06, -0.06, -hw + 0.15, 0.06);
    } else if (key.find("vanity") != std::string::npos || key.find("sink") != std::string::npos || key.find("umyvalnik") != std::string::npos) {
        // Vanity Basin & Faucet
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        const auto basin_w = width_meters * 0.60;
        const auto basin_d = depth_meters * 0.58;
        oval(0.0, 0.02, basin_w * 0.5, basin_d * 0.5, 20);
        circle(0.0, 0.02, 0.025, 10);
        rect(-0.02, -hd + 0.03, 0.02, -hd + 0.10);
        line(-0.06, -hd + 0.06, 0.06, -hd + 0.06);
    } else if (key.find("kitchen") != std::string::npos && (key.find("base") != std::string::npos || key.find("cabinet") != std::string::npos)) {
        // Kitchen Base Cabinet with Sink & Cooktop
        rect(-hw, -hd, hw, hd);
        line(-hw, hd - 0.05, hw, hd - 0.05);
        if (width_meters >= 1.6) {
            rounded_rect(-0.55, -0.18, -0.15, 0.18, 0.03);
            rounded_rect(-0.10, -0.18, 0.30, 0.18, 0.03);
            circle(-0.35, 0.0, 0.03, 10);
            circle(0.10, 0.0, 0.03, 10);
            line(-0.125, -0.22, -0.125, -0.10);
        }
        if (width_meters >= 2.0) {
            rounded_rect(0.40, -0.22, 0.95, 0.22, 0.02);
            circle(0.52, -0.11, 0.07, 12);
            circle(0.83, -0.11, 0.08, 12);
            circle(0.52, 0.11, 0.06, 12);
            circle(0.83, 0.11, 0.07, 12);
        }
    } else if (key.find("vehicle") != std::string::npos || key.find("car") != std::string::npos || key.find("sedan") != std::string::npos) {
        // Sedan Car Contour & Cabin
        rounded_rect(-hw * 0.88, -hd, hw * 0.88, hd, 0.25);
        line(-hw * 0.82, -hd + depth_meters * 0.22, hw * 0.82, -hd + depth_meters * 0.22);
        rounded_rect(-hw * 0.75, -hd + depth_meters * 0.24, hw * 0.75, -hd + depth_meters * 0.38, 0.08);
        rect(-hw * 0.70, -hd + depth_meters * 0.38, hw * 0.70, hd - depth_meters * 0.26);
        rounded_rect(-hw * 0.75, hd - depth_meters * 0.26, hw * 0.75, hd - depth_meters * 0.16, 0.08);
        line(-hw * 0.82, hd - depth_meters * 0.12, hw * 0.82, hd - depth_meters * 0.12);
        rounded_rect(-hw, -hd + depth_meters * 0.32, -hw * 0.88, -hd + depth_meters * 0.40, 0.02);
        rounded_rect(hw * 0.88, -hd + depth_meters * 0.32, hw, -hd + depth_meters * 0.40, 0.02);
    } else if (key.find("shower") != std::string::npos || key.find("dush") != std::string::npos) {
        // Shower Tray with Falls & Drain
        const auto tray_in = std::min(width_meters, depth_meters) * 0.08;
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        rounded_rect(-hw + tray_in, -hd + tray_in, hw - tray_in, hd - tray_in, 0.03);
        const auto dr = std::min(width_meters, depth_meters) * 0.08;
        circle(0.0, 0.0, dr, 12);
        line(-hw + tray_in, -hd + tray_in, -dr * 0.7, -dr * 0.7);
        line(hw - tray_in, -hd + tray_in, dr * 0.7, -dr * 0.7);
        line(hw - tray_in, hd - tray_in, dr * 0.7, dr * 0.7);
        line(-hw + tray_in, hd - tray_in, -dr * 0.7, dr * 0.7);
    } else if (key.find("urinal") != std::string::npos || key.find("pissuar") != std::string::npos) {
        rect(-hw * 0.75, -hd, hw * 0.75, -hd + depth_meters * 0.20);
        svg << "<path d=\"M " << -hw * 0.65 << ' ' << -hd + depth_meters * 0.20
            << " L " << hw * 0.65 << ' ' << -hd + depth_meters * 0.20
            << " L " << hw * 0.45 << ' ' << hd
            << " L " << -hw * 0.45 << ' ' << hd << " Z\"/>";
    } else if (key.find("gate") != std::string::npos || key.find("wicket") != std::string::npos || key.find("darvoza") != std::string::npos) {
        // Courtyard Gate / Pedestrian Wicket
        const auto post_w = std::min(0.25, width_meters * 0.15);
        rect(-hw, -hd, -hw + post_w, hd);
        rect(hw - post_w, -hd, hw, hd);
        if (width_meters >= 1.8) {
            const auto leaf_w = (width_meters - post_w * 2.0) * 0.5;
            rect(-hw + post_w, -hd, -hw + post_w + 0.06, -hd + leaf_w);
            arc(-hw + post_w, -hd, leaf_w, 0.0, M_PI * 0.5, 14);
            rect(hw - post_w - 0.06, -hd, hw - post_w, -hd + leaf_w);
            arc(hw - post_w, -hd, leaf_w, M_PI, -M_PI * 0.5, 14);
        } else {
            const auto leaf_w = width_meters - post_w * 2.0;
            rect(-hw + post_w, -hd, -hw + post_w + 0.06, -hd + leaf_w);
            arc(-hw + post_w, -hd, leaf_w, 0.0, M_PI * 0.5, 14);
        }
    } else if (key.find("cooktop") != std::string::npos || key.find("stove") != std::string::npos || key.find("plita") != std::string::npos || key.find("range") != std::string::npos) {
        rounded_rect(-hw * 0.90, -hd * 0.90, hw * 0.90, hd * 0.90, 0.03);
        const auto bx = hw * 0.45;
        const auto by = hd * 0.45;
        circle(-bx, -by, std::min(width_meters, depth_meters) * 0.14, 14);
        circle(bx, -by, std::min(width_meters, depth_meters) * 0.16, 14);
        circle(-bx, by, std::min(width_meters, depth_meters) * 0.12, 14);
        circle(bx, by, std::min(width_meters, depth_meters) * 0.14, 14);
    } else if (key.find("refrigerator") != std::string::npos || key.find("fridge") != std::string::npos || key.find("muzlatgich") != std::string::npos) {
        rect(-hw, -hd, hw, hd);
        line(-hw, hd - 0.09, hw, hd - 0.09);
        line(0.0, hd - 0.09, 0.0, hd);
        rect(-0.06, hd - 0.06, -0.02, hd - 0.01);
        rect(0.02, hd - 0.06, 0.06, hd - 0.01);
        line(-hw * 0.7, -hd + 0.06, hw * 0.7, -hd + 0.06);
        line(-hw * 0.7, -hd + 0.10, hw * 0.7, -hd + 0.10);
    } else if (key.find("washing") != std::string::npos || key.find("washer") != std::string::npos || key.find("laundry") != std::string::npos || key.find("kir yuvish") != std::string::npos) {
        rect(-hw, -hd, hw, hd);
        line(-hw, -hd + depth_meters * 0.18, hw, -hd + depth_meters * 0.18);
        const auto dr = std::min(hw, hd) * 0.65;
        circle(0.0, depth_meters * 0.06, dr, 18);
        circle(0.0, depth_meters * 0.06, dr * 0.65, 14);
    } else if (key.find("hvac") != std::string::npos || key.find("diffuser") != std::string::npos || key.find("vent") != std::string::npos) {
        rect(-hw * 0.5, -hd * 0.5, hw * 0.5, hd * 0.5);
        line(-hw, -hd, hw, hd);
        line(hw, -hd, -hw, hd);
    } else if (key.find("lighting") != std::string::npos || key.find("bollard") != std::string::npos || key.find("chiroq") != std::string::npos || key.find("lamp") != std::string::npos) {
        circle(0.0, 0.0, std::min(hw, hd) * 0.6, 16);
        line(-hw * 0.8, 0.0, hw * 0.8, 0.0);
        line(0.0, -hd * 0.8, 0.0, hd * 0.8);
        line(-hw * 0.5, -hd * 0.5, hw * 0.5, hd * 0.5);
        line(hw * 0.5, -hd * 0.5, -hw * 0.5, hd * 0.5);
    } else if (key.find("column") != std::string::npos) {
        if (key.find("round") != std::string::npos || key.find("circular") != std::string::npos) {
            circle(0.0, 0.0, std::min(hw, hd), 24);
        } else {
            rect(-hw, -hd, hw, hd);
            line(-hw, -hd, hw, hd);
            line(hw, -hd, -hw, hd);
        }
    } else {
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        rounded_rect(-hw * 0.75, -hd * 0.75, hw * 0.75, hd * 0.75, 0.02);
    }

    svg << "</svg>";
    return svg.str();
}

inline std::vector<Point2> make_rectangle_polygon(double min_x, double min_y, double max_x, double max_y) {
    return {
        {.x = min_x, .y = min_y},
        {.x = max_x, .y = min_y},
        {.x = max_x, .y = max_y},
        {.x = min_x, .y = max_y},
    };
}

inline ElementId add_template_builtin_family(
    tbe::core::Document& document,
    std::string_view name,
    std::string_view asset_id,
    std::string_view type_id,
    std::string_view type_name,
    std::string_view category,
    ElementId level_id,
    Point2 position,
    double width_meters,
    double depth_meters,
    double height_meters
) {
    const auto instance_id = document.create_proxy(
        std::string(name), level_id, position, width_meters, depth_meters, height_meters,
        make_family_detailed_mesh(asset_id, position, width_meters, depth_meters, height_meters)
    );
    document.set_element_family_reference(
        instance_id, std::string(asset_id), std::string(name), std::string(type_id),
        std::string(type_name), std::string(category), {}, {}, {},
        family_plan_symbol(width_meters, depth_meters, category, asset_id, name)
    );
    return instance_id;
}

Project make_residential_template(int building_count, int story_count) {
    if (building_count < 1 || building_count > 12 || story_count < 1 || story_count > 30) {
        throw std::invalid_argument("residential template supports 1-12 buildings and 1-30 stories");
    }

    const auto project_name = building_count == 1
        ? (story_count == 3 ? "Modern Residence · 3 Storey Villa" : "9 Storey Residential Tower")
        : "Residential Campus";
    Project project{project_name};
    auto& document = project.active_document();
    // Calling auto_join for every one of hundreds of walls turns a template
    // import into an O(n^3) operation. The fixture has exact endpoints and
    // explicit roof source walls, so joins and room discovery can safely be
    // deferred until the user asks for final analysis.
    document.set_automatic_wall_join_enabled(false);

    const auto catalog = tbe::core::ensure_default_project_catalog(document);
    const auto concrete = catalog.concrete_material;
    const auto exterior_wall_type = catalog.exterior_wall_type;
    const auto interior_wall_type = catalog.interior_wall_type;
    const auto floor_assembly = catalog.residential_floor_assembly;
    const auto foundation_assembly = catalog.foundation_assembly;
    const auto ceiling_assembly = catalog.ceiling_assembly;
    const auto roof_assembly = catalog.roof_assembly;
    const auto stair_assembly = catalog.stair_assembly;

    std::vector<ElementId> levels;
    // Storeys are semantic building levels; the roof has its own level above
    // the last storey so it is visible and editable as Level N+1.
    levels.reserve(static_cast<std::size_t>(story_count + 1));
    for (int story = 0; story < story_count; ++story) {
        levels.push_back(document.create_level("Level " + std::to_string(story + 1), story * 3.2, 3.2));
    }
    const auto roof_level_id = document.create_level(
        "Level " + std::to_string(story_count + 1) + " (Roof)",
        story_count * 3.2,
        3.2
    );

    constexpr double width = 12.0;
    constexpr double depth = 8.0;
    constexpr double building_pitch_x = 18.0;
    constexpr double building_pitch_y = 15.0;
    for (int building = 0; building < building_count; ++building) {
        if ((building + 1) % 10 == 0 || building == 0) {
            LOG_BENCH("Creating building %d / %d (%d storeys)...", building + 1, building_count, story_count);
        }
        const auto origin_x = static_cast<double>(building % 3) * building_pitch_x;
        const auto origin_y = static_cast<double>(building / 3) * building_pitch_y;
        // Deliberately use an orthogonal L-shaped residential footprint in
        // the bundled engine template. This exercises wall-loop ordering,
        // rooms, layered floors/ceilings and the automatic footprint roof on
        // the first screen instead of hiding those paths behind a rectangle.
        const double split_x = origin_x + 7.0;
        const double split_y = origin_y + 4.0;
        const std::vector<Point2> footprint{
            {.x = origin_x, .y = origin_y},
            {.x = origin_x + width, .y = origin_y},
            {.x = origin_x + width, .y = split_y},
            {.x = split_x, .y = split_y},
            {.x = split_x, .y = origin_y + depth},
            {.x = origin_x, .y = origin_y + depth},
        };
        // One foundation belongs to the building, not to every storey. Its
        // top is aligned with Level 1; ordinary storeys get their own floor
        // slab below.
        document.create_slab(
            levels.front(),
            footprint,
            0.33,
            concrete,
            foundation_assembly,
            -0.33
        );

        if (building_count == 1) {
            // Courtyard compound ("Hovli") site zoning:
            // 1. Full perimeter estate garden lawn (Maysazor)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(-6.0, -8.0, 18.0, 14.0),
                0.12, catalog.grass_material, catalog.grass_assembly, -0.52
            );

            // 2. Driveway & Carport (Darvozaxona / Avtoturargoh)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(12.0, -8.0, 16.5, 1.2),
                0.08, catalog.asphalt_material, catalog.asphalt_floor_assembly, -0.34
            );

            // 3. Pedestrian entrance walkway from street to front portal (Piyodalar yo'lagi)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(2.40, -8.0, 5.20, 0.0),
                0.06, catalog.paving_material, catalog.paving_assembly, -0.24
            );

            // 4. House perimeter paved apron (Otmostka yo'lak)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(-1.20, -1.20, 12.0, 0.0),
                0.06, catalog.paving_material, catalog.paving_assembly, -0.24
            );
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(-1.20, 0.0, 0.0, 9.20),
                0.06, catalog.paving_material, catalog.paving_assembly, -0.24
            );
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(0.0, 8.0, 7.0, 9.20),
                0.06, catalog.paving_material, catalog.paving_assembly, -0.24
            );

            // 5. Yozgi Ayvon (Covered garden terrace in the inner L-corner)
            document.create_slab(
                levels.front(),
                make_rectangle_polygon(7.0, 4.0, 12.0, 8.5),
                0.08, catalog.paving_material, catalog.paving_assembly, -0.15
            );

            // Shaded Ayvon columns
            document.create_column(levels.front(), {.x = 7.30, .y = 8.20}, 0.28, 0.28, 3.2, concrete);
            document.create_column(levels.front(), {.x = 11.70, .y = 8.20}, 0.28, 0.28, 3.2, concrete);
            document.create_column(levels.front(), {.x = 11.70, .y = 4.30}, 0.28, 0.28, 3.2, concrete);

            // Ayvon outdoor dining
            add_template_builtin_family(
                document, "Ayvon Outdoor Dining Table", "builtin-table-dining-v1",
                "builtin-table-dining-v1-type", "Dining 1800 × 900 × 750", "furniture",
                levels.front(), {.x = 9.50, .y = 6.25}, 1.80, 0.90, 0.75
            );
            add_template_builtin_family(
                document, "Ayvon Dining Chair North", "builtin-chair-dining-v1",
                "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
                levels.front(), {.x = 9.50, .y = 7.15}, 0.52, 0.55, 0.90
            );
            add_template_builtin_family(
                document, "Ayvon Dining Chair South", "builtin-chair-dining-v1",
                "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
                levels.front(), {.x = 9.50, .y = 5.35}, 0.52, 0.55, 0.90
            );
            add_template_builtin_family(
                document, "Ayvon Dining Chair West", "builtin-chair-dining-v1",
                "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
                levels.front(), {.x = 8.25, .y = 6.25}, 0.52, 0.55, 0.90
            );
            add_template_builtin_family(
                document, "Ayvon Dining Chair East", "builtin-chair-dining-v1",
                "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
                levels.front(), {.x = 10.75, .y = 6.25}, 0.52, 0.55, 0.90
            );

            // Carport parked vehicle (Sedan car)
            add_template_builtin_family(
                document, "Family Car · Sedan", "builtin-vehicle-car-sedan-v1",
                "builtin-vehicle-car-sedan-v1-type", "Sedan 1850 × 4800 × 1450", "genericModel",
                levels.front(), {.x = 14.25, .y = -3.50}, 1.85, 4.80, 1.45
            );

            // Courtyard double swing gate (Darvoza)
            add_template_builtin_family(
                document, "Courtyard Vehicle Swing Gate", "builtin-gate-courtyard-swing-v1",
                "builtin-gate-courtyard-swing-v1-3600", "Swing Gate 3600 × 200 × 2400", "genericModel",
                levels.front(), {.x = 14.25, .y = -8.00}, 3.60, 0.20, 2.40
            );

            // Pedestrian entrance wicket gate (Darvoza eshigi / Piyodalar darvozasi)
            add_template_builtin_family(
                document, "Pedestrian Wicket Gate", "builtin-gate-wicket-pedestrian-v1",
                "builtin-gate-wicket-pedestrian-v1-1000", "Wicket Gate 1000 × 140 × 2200", "genericModel",
                levels.front(), {.x = 3.80, .y = -8.00}, 1.00, 0.14, 2.20
            );

            // Perimeter boundary fence panels
            const std::vector<Point2> fence_posts{
                {-4.75, -8.0}, {-2.25, -8.0}, {0.25, -8.0}, // Front West
                {6.45, -8.0}, {8.95, -8.0}, {11.45, -8.0},  // Front Middle (between wicket and car gate)
                {17.05, -8.0},                               // Front East
            };
            for (std::size_t i = 0; i < fence_posts.size(); ++i) {
                add_template_builtin_family(
                    document, "Front Fence Panel " + std::to_string(i + 1), "builtin-fence-perimeter-panel-v1",
                    "builtin-fence-perimeter-panel-v1-1800", "Slat Fence Panel 2500 × 80 × 1800", "genericModel",
                    levels.front(), fence_posts[i], 2.50, 0.08, 1.80
                );
            }

            // Garden bollard luminaires
            const std::vector<Point2> bollard_positions{
                {2.10, -2.50}, {2.10, -6.00}, {5.50, -2.50}, {5.50, -6.00}, // Pathway
                {6.60, 8.80}, {12.40, 8.80}, {17.0, 0.0}, {17.0, 6.0},      // Garden & Terrace
            };
            for (std::size_t i = 0; i < bollard_positions.size(); ++i) {
                add_template_builtin_family(
                    document, "Garden Bollard Light " + std::to_string(i + 1), "builtin-lighting-garden-bollard-v1",
                    "builtin-lighting-garden-bollard-v1-type", "Garden Bollard Luminaire", "genericModel",
                    levels.front(), bollard_positions[i], 0.18, 0.18, 0.85
                );
            }

            // Interior Furniture - Level 1
            add_template_builtin_family(
                document, "Living Room Sectional Sofa", "builtin-sofa-sectional-v1",
                "builtin-sofa-sectional-v1-type", "Sectional Sofa 2600 × 1800 × 850", "furniture",
                levels[0], {.x = 4.80, .y = 6.00}, 2.60, 1.80, 0.85
            );
            add_template_builtin_family(
                document, "Living Room Coffee Table", "builtin-table-coffee-simple-v1",
                "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 500 × 420", "furniture",
                levels[0], {.x = 4.80, .y = 4.70}, 1.00, 0.50, 0.42
            );
            add_template_builtin_family(
                document, "Living Room Armchair", "builtin-chair-armchair-simple-v1",
                "builtin-chair-armchair-simple-v1-type", "Armchair 850 × 800 × 800", "furniture",
                levels[0], {.x = 6.40, .y = 6.00}, 0.85, 0.80, 0.80
            );
            add_template_builtin_family(
                document, "Living Room Bookshelf", "builtin-bookshelf-open-simple-v1",
                "builtin-bookshelf-open-simple-v1-type", "Bookshelf 900 × 320 × 1800", "casework",
                levels[0], {.x = 3.20, .y = 7.40}, 0.90, 0.32, 1.80
            );
            add_template_builtin_family(
                document, "Kitchen Base Cabinets", "builtin-kitchen-base-cabinet-v1",
                "builtin-kitchen-base-cabinet-v1-type", "Base 2400 × 650 × 900", "casework",
                levels[0], {.x = 10.20, .y = 0.50}, 2.40, 0.65, 0.90
            );
            add_template_builtin_family(
                document, "Kitchen Refrigerator", "builtin-appliance-refrigerator-v1",
                "builtin-appliance-refrigerator-v1-type", "Freestanding Refrigerator", "casework",
                levels[0], {.x = 11.35, .y = 3.40}, 0.90, 0.75, 2.05
            );
            add_template_builtin_family(
                document, "Kitchen Island Table", "builtin-table-kitchen-island-v1",
                "builtin-table-kitchen-island-v1-type", "Kitchen Island 2200 × 900 × 950", "furniture",
                levels[0], {.x = 9.40, .y = 2.00}, 2.20, 0.90, 0.95
            );
            add_template_builtin_family(
                document, "Guest WC Toilet", "builtin-fixture-toilet-v1",
                "builtin-fixture-toilet-v1-type", "Floor Mounted Toilet", "genericModel",
                levels[0], {.x = 1.40, .y = 0.80}, 0.40, 0.70, 0.45
            );
            add_template_builtin_family(
                document, "Guest WC Vanity", "builtin-fixture-vanity-v1",
                "builtin-fixture-vanity-v1-type", "Single Vanity 900 × 550 × 850", "casework",
                levels[0], {.x = 2.20, .y = 0.80}, 0.90, 0.55, 0.85
            );
            add_template_builtin_family(
                document, "Boiler & Laundry Storage", "builtin-storage-cabinet-v1",
                "builtin-storage-cabinet-v1-type", "Storage Cabinet 2560 × 750 × 2620", "casework",
                levels[0], {.x = 1.40, .y = 3.00}, 2.56, 0.75, 2.62
            );
            add_template_builtin_family(
                document, "Study Home Office Desk", "builtin-table-desk-simple-v1",
                "builtin-table-desk-simple-v1-type", "Desk 1200 × 600 × 750", "furniture",
                levels[0], {.x = 1.40, .y = 4.50}, 1.20, 0.60, 0.75
            );

            // Interior Furniture - Level 2 (if story_count >= 2)
            if (story_count >= 2) {
                add_template_builtin_family(
                    document, "Master Suite Double Bed", "builtin-bed-double-v1",
                    "builtin-bed-double-v1-type", "Double Bed 1800 × 2000 × 1050", "furniture",
                    levels[1], {.x = 9.50, .y = 2.00}, 1.80, 2.00, 1.05
                );
                add_template_builtin_family(
                    document, "Master Suite Nightstand Left", "builtin-nightstand-bedside-simple-v1",
                    "builtin-nightstand-bedside-simple-v1-type", "Nightstand 450 × 400 × 500", "casework",
                    levels[1], {.x = 8.30, .y = 2.00}, 0.45, 0.40, 0.50
                );
                add_template_builtin_family(
                    document, "Master Suite Nightstand Right", "builtin-nightstand-bedside-simple-v1",
                    "builtin-nightstand-bedside-simple-v1-type", "Nightstand 450 × 400 × 500", "casework",
                    levels[1], {.x = 10.70, .y = 2.00}, 0.45, 0.40, 0.50
                );
                add_template_builtin_family(
                    document, "Master Suite Wardrobe", "builtin-wardrobe-two-door-simple-v1",
                    "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1200 × 600 × 2100", "casework",
                    levels[1], {.x = 11.20, .y = 3.60}, 1.20, 0.60, 2.10
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 1 Single Bed", "builtin-bed-single-v1",
                    "builtin-bed-single-v1-type", "Single Bed 1000 × 2000 × 950", "furniture",
                    levels[1], {.x = 1.40, .y = 6.50}, 1.00, 2.00, 0.95
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 1 Nightstand", "builtin-nightstand-bedside-simple-v1",
                    "builtin-nightstand-bedside-simple-v1-type", "Nightstand 450 × 400 × 500", "casework",
                    levels[1], {.x = 0.60, .y = 6.50}, 0.45, 0.40, 0.50
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 1 Study Desk", "builtin-table-desk-simple-v1",
                    "builtin-table-desk-simple-v1-type", "Desk 1200 × 600 × 750", "furniture",
                    levels[1], {.x = 1.40, .y = 4.80}, 1.20, 0.60, 0.75
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 1 Wardrobe", "builtin-wardrobe-two-door-simple-v1",
                    "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1000 × 600 × 2000", "casework",
                    levels[1], {.x = 2.40, .y = 4.80}, 1.00, 0.60, 2.00
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 2 Single Bed", "builtin-bed-single-v1",
                    "builtin-bed-single-v1-type", "Single Bed 1000 × 2000 × 950", "furniture",
                    levels[1], {.x = 4.80, .y = 6.50}, 1.00, 2.00, 0.95
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 2 Nightstand", "builtin-nightstand-bedside-simple-v1",
                    "builtin-nightstand-bedside-simple-v1-type", "Nightstand 450 × 400 × 500", "casework",
                    levels[1], {.x = 4.00, .y = 6.50}, 0.45, 0.40, 0.50
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 2 Study Desk", "builtin-table-desk-simple-v1",
                    "builtin-table-desk-simple-v1-type", "Desk 1200 × 600 × 750", "furniture",
                    levels[1], {.x = 4.80, .y = 4.80}, 1.20, 0.60, 0.75
                );
                add_template_builtin_family(
                    document, "Kids Bedroom 2 Wardrobe", "builtin-wardrobe-two-door-simple-v1",
                    "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1000 × 600 × 2000", "casework",
                    levels[1], {.x = 5.80, .y = 4.80}, 1.00, 0.60, 2.00
                );
                add_template_builtin_family(
                    document, "Family Bathroom Bathtub", "builtin-fixture-bathtub-v1",
                    "builtin-fixture-bathtub-v1-type", "Standard Bathtub 1700 × 750 × 600", "genericModel",
                    levels[1], {.x = 1.40, .y = 1.10}, 1.70, 0.75, 0.60
                );
                add_template_builtin_family(
                    document, "Family Bathroom Toilet", "builtin-fixture-toilet-v1",
                    "builtin-fixture-toilet-v1-type", "Floor Mounted Toilet", "genericModel",
                    levels[1], {.x = 2.20, .y = 1.10}, 0.40, 0.70, 0.45
                );
                add_template_builtin_family(
                    document, "Family Bathroom Vanity", "builtin-fixture-vanity-v1",
                    "builtin-fixture-vanity-v1-type", "Single Vanity 900 × 550 × 850", "casework",
                    levels[1], {.x = 2.20, .y = 2.20}, 0.90, 0.55, 0.85
                );
            }

            // Interior Furniture - Level 3 (if story_count >= 3)
            if (story_count >= 3) {
                add_template_builtin_family(
                    document, "Penthouse Lounge Three-Seat Sofa", "builtin-sofa-three-seat-v1",
                    "builtin-sofa-three-seat-v1-type", "Three Seat Sofa", "furniture",
                    levels[2], {.x = 4.50, .y = 6.00}, 2.20, 0.90, 0.85
                );
                add_template_builtin_family(
                    document, "Penthouse Lounge Coffee Table", "builtin-table-coffee-simple-v1",
                    "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 500 × 420", "furniture",
                    levels[2], {.x = 4.50, .y = 4.80}, 1.00, 0.50, 0.42
                );
                add_template_builtin_family(
                    document, "Penthouse Two-Seat Sofa", "builtin-sofa-two-seat-simple-v1",
                    "builtin-sofa-two-seat-simple-v1-type", "Two Seat 1500 × 800 × 800", "furniture",
                    levels[2], {.x = 6.20, .y = 6.00}, 1.50, 0.80, 0.80
                );
                add_template_builtin_family(
                    document, "Penthouse Armchair", "builtin-chair-armchair-simple-v1",
                    "builtin-chair-armchair-simple-v1-type", "Armchair 850 × 800 × 800", "furniture",
                    levels[2], {.x = 2.80, .y = 6.00}, 0.85, 0.80, 0.80
                );
                add_template_builtin_family(
                    document, "Penthouse Executive Desk", "builtin-table-desk-simple-v1",
                    "builtin-table-desk-simple-v1-type", "Desk 1400 × 700 × 750", "furniture",
                    levels[2], {.x = 9.50, .y = 2.00}, 1.40, 0.70, 0.75
                );
                add_template_builtin_family(
                    document, "Penthouse Open Bookshelf", "builtin-bookshelf-open-simple-v1",
                    "builtin-bookshelf-open-simple-v1-type", "Bookshelf 900 × 320 × 1800", "casework",
                    levels[2], {.x = 9.50, .y = 3.20}, 0.90, 0.32, 1.80
                );
                add_template_builtin_family(
                    document, "Penthouse Library Cabinet", "builtin-storage-cabinet-v1",
                    "builtin-storage-cabinet-v1-type", "Storage Cabinet", "casework",
                    levels[2], {.x = 1.40, .y = 6.00}, 2.56, 0.75, 2.62
                );
            }
        }
        std::vector<ElementId> top_perimeter;
        for (int story = 0; story < story_count; ++story) {
            const auto level_id = levels[static_cast<std::size_t>(story)];
            std::vector<ElementId> perimeter;
            perimeter.reserve(footprint.size());
            for (std::size_t edge = 0; edge < footprint.size(); ++edge) {
                const auto wall_id = document.create_wall(
                    "Building " + std::to_string(building + 1) + " exterior wall",
                    Line2{.start = footprint[edge], .end = footprint[(edge + 1) % footprint.size()]},
                    0.24,
                    3.2,
                    level_id
                );
                document.set_wall_type(wall_id, exterior_wall_type);
                if (story + 1 < story_count) {
                    document.set_wall_level_constraints(wall_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
                }
                perimeter.push_back(wall_id);
            }

            // Clean architectural floor plan zoning with watertight wall junctions:
            // 1. East wing divider separating Wing B (Kitchen/Dining on L1, Master Suite on L2) from the central core
            const auto wing_partition_id = document.create_wall(
                story == 0 ? "Level 1 East Wing Divider · Kitchen & Dining"
                           : ("Level " + std::to_string(story + 1) + " East Wing Divider"),
                Line2{.start = {.x = split_x, .y = origin_y}, .end = {.x = split_x, .y = split_y}},
                0.16,
                3.2,
                level_id
            );
            document.set_wall_type(wing_partition_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(wing_partition_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // 2. Main cross partition separating northern living quarters from southern foyer/stair hall
            const auto cross_partition_id = document.create_wall(
                story == 0 ? "Level 1 Main Cross Partition · Living Room"
                           : ("Level " + std::to_string(story + 1) + " Main Cross Partition"),
                Line2{.start = {.x = origin_x, .y = split_y}, .end = {.x = split_x, .y = split_y}},
                0.16,
                3.2,
                level_id
            );
            document.set_wall_type(cross_partition_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(cross_partition_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // 3. North wing partition separating grand salon from study/guest bedroom
            const auto north_partition_id = document.create_wall(
                story == 0 ? "Level 1 North Partition · Salon & Study"
                           : ("Level " + std::to_string(story + 1) + " North Partition"),
                Line2{.start = {.x = origin_x + 2.80, .y = split_y}, .end = {.x = origin_x + 2.80, .y = origin_y + depth}},
                0.12,
                3.2,
                level_id
            );
            document.set_wall_type(north_partition_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(north_partition_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // 4. South wing partition separating entrance vestibule/bath from central stair hall
            const auto south_partition_id = document.create_wall(
                story == 0 ? "Level 1 South Partition · Foyer & Service"
                           : ("Level " + std::to_string(story + 1) + " South Partition"),
                Line2{.start = {.x = origin_x + 2.80, .y = origin_y}, .end = {.x = origin_x + 2.80, .y = split_y}},
                0.12,
                3.2,
                level_id
            );
            document.set_wall_type(south_partition_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(south_partition_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // 5. West service divider separating powder room/WC from boiler & laundry room
            const auto service_divider_id = document.create_wall(
                story == 0 ? "Level 1 Service Divider · WC & Laundry"
                           : ("Level " + std::to_string(story + 1) + " Service Divider"),
                Line2{.start = {.x = origin_x, .y = origin_y + 2.00}, .end = {.x = origin_x + 2.80, .y = origin_y + 2.00}},
                0.12,
                3.2,
                level_id
            );
            document.set_wall_type(service_divider_id, interior_wall_type);
            if (story + 1 < story_count) {
                document.set_wall_level_constraints(service_divider_id, level_id, levels[static_cast<std::size_t>(story + 1)], 0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
            }

            // Doors: 8 architectural doors per storey with generous clearances to all wall intersections
            // 1. Exterior main entrance / balcony door (South facade)
            document.create_door(
                story == 0 ? "Main Entrance Portal Door" : ("Level " + std::to_string(story + 1) + " Balcony Door"),
                perimeter[0], 3.80, story == 0 ? 1.00 : 0.90, 2.20
            );

            // 2. Exterior garden terrace door (East facade)
            document.create_door(
                story == 0 ? "Garden Patio Terrace Door" : ("Level " + std::to_string(story + 1) + " Terrace Door"),
                perimeter[1], 2.00, 0.90, 2.10
            );

            // 3. Guest powder room / bathroom door
            document.create_door(
                story == 0 ? "Guest Powder Room Door" : ("Level " + std::to_string(story + 1) + " Bathroom Door"),
                service_divider_id, 1.40, 0.80, 2.10
            );

            // 4. Boiler & laundry / dressing room door
            document.create_door(
                story == 0 ? "Boiler & Laundry Room Door" : ("Level " + std::to_string(story + 1) + " Dressing Room Door"),
                south_partition_id, 3.00, 0.80, 2.10
            );

            // 5. Kitchen & dining portal door
            document.create_door(
                story == 0 ? "Kitchen & Dining Portal Door" : ("Level " + std::to_string(story + 1) + " East Wing Suite Door"),
                wing_partition_id, 2.00, 1.00, 2.20
            );

            // 6. Living room grand portal door
            document.create_door(
                story == 0 ? "Living Room Grand Portal Door" : ("Level " + std::to_string(story + 1) + " Bedroom 1 Door"),
                cross_partition_id, 4.90, 1.20, 2.20
            );

            // 7. Study / ground floor guest room door
            document.create_door(
                story == 0 ? "Study / Guest Bedroom Door" : ("Level " + std::to_string(story + 1) + " Bedroom 2 Door"),
                north_partition_id, 1.50, 0.85, 2.10
            );

            // 8. Foyer vestibule circulation door
            document.create_door(
                story == 0 ? "Foyer Vestibule Inner Door" : ("Level " + std::to_string(story + 1) + " Gallery Hall Door"),
                south_partition_id, 1.00, 0.85, 2.10
            );

            // Facade Windows: Daylight for all rooms with realistic sill heights and generous proportions
            document.create_window("Kitchen South Daylight Window", perimeter[0], 9.80, 1.80, 1.40, 0.90);
            document.create_window("Stair Hall South Window", perimeter[0], 6.20, 1.40, 1.40, 0.90);
            document.create_window("Dining Patio Panorama Window", perimeter[2], 2.50, 1.60, 1.50, 0.80);
            document.create_window("Living Room Courtyard Window", perimeter[3], 2.00, 1.60, 1.50, 0.80);
            document.create_window("Living Room North Panorama Window", perimeter[4], 2.40, 2.00, 1.50, 0.80);
            document.create_window("Study / Bedroom West Daylight Window", perimeter[5], 2.00, 1.60, 1.40, 0.90);
            document.create_window("Service & Sanitary Ventilation Window", perimeter[5], 6.00, 0.80, 0.80, 1.40);

            // Structural concrete columns at primary grid nodes
            document.create_column(level_id, {.x = origin_x + 2.80, .y = split_y}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = split_x, .y = split_y}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = origin_x + 2.80, .y = origin_y}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = split_x, .y = origin_y}, 0.28, 0.28, 3.2, concrete);

            // Structural load-bearing beams along primary grid axes
            document.create_beam(level_id, {.x = origin_x, .y = split_y}, {.x = origin_x + width, .y = split_y}, 0.24, 0.42, concrete);
            document.create_beam(level_id, {.x = origin_x + 2.80, .y = origin_y}, {.x = origin_x + 2.80, .y = origin_y + depth}, 0.24, 0.42, concrete);
            document.create_beam(level_id, {.x = split_x, .y = origin_y}, {.x = split_x, .y = origin_y + depth}, 0.24, 0.42, concrete);

            // Circulation stairs inside the stair hall with generous clearances to partitions
            if (story + 1 < story_count) {
                document.create_stair_layout(
                    level_id,
                    levels[static_cast<std::size_t>(story + 1)],
                    {
                        {.x = origin_x + 5.75, .y = origin_y + 0.40},
                        {.x = origin_x + 5.75, .y = origin_y + 3.20}
                    },
                    1.05, 3.2, 18, 17, 0.0,
                    tbe::core::StairLayoutKind::Straight, true,
                    concrete, stair_assembly
                );
            }

            document.create_slab(
                level_id,
                footprint,
                0.242,
                concrete,
                floor_assembly,
                0.0
            );
            document.create_ceiling_system_from_profile(level_id, footprint, ceiling_assembly, 2.85);
            if (story + 1 == story_count) {
                top_perimeter = perimeter;
            }
        }
        // The starter model demonstrates the same automatic footprint path
        // used by authoring: an L-shaped boundary, slope and overhang are
        // resolved in the C++ engine and remain linked to source walls.
        document.create_roof(roof_level_id, footprint, tbe::core::RoofType::AutoFootprint, 0.20, concrete, roof_assembly, 25.0, 0.50, std::move(top_perimeter));
    }
    // Resolve the template's perimeter and partition intersections once all
    // walls exist.  This gives the starter buildings real mitered/corner
    // joins while avoiding repeated work during creation of each wall.
    document.auto_join_walls();
    document.set_automatic_wall_join_enabled(true);
    document.auto_join_structural_elements();
    (void)document.detect_rooms();
    document.clear_dirty_room_requests();
    document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    return project;
}

Project make_structural_building_template(bool with_infill_walls) {
    const std::string name = with_infill_walls
        ? "Structural Concrete Frame + Infill Walls"
        : "Complete Structural Concrete Frame";
    Project project{name};
    auto& doc = project.active_document();
    doc.set_automatic_wall_join_enabled(false);

    const auto catalog = tbe::core::ensure_default_project_catalog(doc);
    const auto concrete_b25 = doc.create_material(
        "Reinforced Concrete B25",
        tbe::core::MaterialCategory::Structural,
        2500.0,
        120.0,
        {{"standard", "GOST 26633"}, {"compressive_strength", "25 MPa"}},
        "#8E9AA8"
    );

    const auto lvl_found = doc.create_level("Level -1 (Poydevor)", -2.00, 2.00);
    const auto lvl_fl1   = doc.create_level("Level 1 (1-qavat)",    0.00, 3.30);
    const auto lvl_fl2   = doc.create_level("Level 2 (2-qavat)",    3.30, 3.30);
    const auto lvl_roof  = doc.create_level("Level 3 (Tom)",        6.60, 2.50);

    const std::vector<double> grid_x = {0.0, 6.0, 12.0};
    const std::vector<double> grid_y = {0.0, 6.0, 12.0};

    // Deep / Shallow foundations and stub columns
    for (size_t ix = 0; ix < grid_x.size(); ++ix) {
        for (size_t iy = 0; iy < grid_y.size(); ++iy) {
            const double x = grid_x[ix];
            const double y = grid_y[iy];

            MeshBuffer footing_mesh{};
            const double h = 0.9;
            // Level -1 elevation is -2.00m. In level-local coordinates, the 0.60m thick isolated
            // footing spans from z = -0.60m up to z = 0.00m so its top surface sits flush at world z = -2.00m,
            // directly supporting the column bottom and tie beams with zero gap.
            footing_mesh.vertices = {
                {x - h, y - h, -0.60}, {x + h, y - h, -0.60}, {x + h, y + h, -0.60}, {x - h, y + h, -0.60},
                {x - h, y - h,  0.00}, {x + h, y - h,  0.00}, {x + h, y + h,  0.00}, {x - h, y + h,  0.00}
            };
            footing_mesh.indices = {
                0,1,2, 0,2,3, 4,6,5, 4,7,6,
                0,4,5, 0,5,1, 1,5,6, 1,6,2,
                2,6,7, 2,7,3, 3,7,4, 3,4,0
            };
            const auto fid = doc.create_proxy(
                "Footing " + std::to_string(ix+1) + "-" + std::to_string(iy+1),
                lvl_found, {x, y}, 1.80, 1.80, 0.60, std::move(footing_mesh)
            );
            doc.set_element_family_reference(
                fid, "builtin-foundation-isolated-footing-v1", "Footing", "1800x1800", "1800x1800x600", "structural"
            );

            doc.create_column(lvl_found, {x, y}, 0.50, 0.50, 2.00, concrete_b25);
        }
    }

    // Tie Beams at Foundation level: frame into the stub columns from Z = -2.00m up to Z = -1.40m
    // (resting on the foundation datum, intersecting the 0.50x0.50m column base directly).
    for (double y : grid_y) {
        doc.create_beam(lvl_found, {0.0, y}, {6.0, y}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
        doc.create_beam(lvl_found, {6.0, y}, {12.0, y}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
    }
    for (double x : grid_x) {
        doc.create_beam(lvl_found, {x, 0.0}, {x, 6.0}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
        doc.create_beam(lvl_found, {x, 6.0}, {x, 12.0}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
    }

    // 1st Floor Frame (Ground Floor 0.00m)
    // Slabs are at 0.00m. Beams supporting 2nd floor (Level 2: 3.30m) hang down from Level 2!
    const std::vector<Point2> slab_poly = {{0.0, 0.0}, {12.0, 0.0}, {12.0, 12.0}, {0.0, 12.0}};
    doc.create_slab(lvl_fl1, slab_poly, 0.20, concrete_b25);

    for (double x : grid_x) {
        for (double y : grid_y) {
            doc.create_column(lvl_fl1, {x, y}, 0.40, 0.40, 3.30, concrete_b25);
        }
    }
    // Floor 1 framing beams are hosted on Level 2 (3.30m) and hang down into Level 1 ceiling
    for (double y : grid_y) {
        doc.create_beam(lvl_fl2, {0.0, y}, {6.0, y}, 0.40, 0.60, concrete_b25);
        doc.create_beam(lvl_fl2, {6.0, y}, {12.0, y}, 0.40, 0.60, concrete_b25);
    }
    for (double x : grid_x) {
        doc.create_beam(lvl_fl2, {x, 0.0}, {x, 6.0}, 0.30, 0.50, concrete_b25);
        doc.create_beam(lvl_fl2, {x, 6.0}, {x, 12.0}, 0.30, 0.50, concrete_b25);
    }

    // 2nd Floor Frame (Level 2: 3.30m)
    doc.create_slab(lvl_fl2, slab_poly, 0.22, concrete_b25);
    for (double x : grid_x) {
        for (double y : grid_y) {
            doc.create_column(lvl_fl2, {x, y}, 0.40, 0.40, 3.30, concrete_b25);
        }
    }
    // Roof framing beams are hosted on Level 3 (Roof: 6.60m) and hang down into Level 2 ceiling
    for (double y : grid_y) {
        doc.create_beam(lvl_roof, {0.0, y}, {6.0, y}, 0.30, 0.50, concrete_b25);
        doc.create_beam(lvl_roof, {6.0, y}, {12.0, y}, 0.30, 0.50, concrete_b25);
    }
    for (double x : grid_x) {
        doc.create_beam(lvl_roof, {x, 0.0}, {x, 6.0}, 0.30, 0.50, concrete_b25);
        doc.create_beam(lvl_roof, {x, 6.0}, {x, 12.0}, 0.30, 0.50, concrete_b25);
    }

    // Roof (Level 3: 6.60m)
    const std::vector<Point2> roof_poly = {{-0.5, -0.5}, {12.5, -0.5}, {12.5, 12.5}, {-0.5, 12.5}};
    doc.create_roof(lvl_roof, roof_poly, tbe::core::RoofType::Flat, 0.20, concrete_b25);

    // If requested, add architectural infill walls and hosted openings
    // Infill walls fit perfectly between columns and underneath beams (H = 3.30m - 0.60m beam = 2.70m)
    if (with_infill_walls) {
        const auto w1_south = doc.create_wall("Ground South Wall", Line2{{0.0, 0.0}, {12.0, 0.0}}, 0.30, 2.70, lvl_fl1);
        (void)doc.create_wall("Ground East Wall",  Line2{{12.0, 0.0}, {12.0, 12.0}}, 0.30, 2.70, lvl_fl1);
        (void)doc.create_wall("Ground North Wall", Line2{{12.0, 12.0}, {0.0, 12.0}}, 0.30, 2.70, lvl_fl1);
        (void)doc.create_wall("Ground West Wall",  Line2{{0.0, 12.0}, {0.0, 0.0}}, 0.30, 2.70, lvl_fl1);
        const auto w1_inner = doc.create_wall("Ground Inner Wall", Line2{{0.0, 6.0}, {12.0, 6.0}}, 0.20, 2.70, lvl_fl1);

        (void)doc.create_wall("Upper South Wall", Line2{{0.0, 0.0}, {12.0, 0.0}}, 0.30, 2.80, lvl_fl2);
        (void)doc.create_wall("Upper East Wall",  Line2{{12.0, 0.0}, {12.0, 12.0}}, 0.30, 2.80, lvl_fl2);
        (void)doc.create_wall("Upper North Wall", Line2{{12.0, 12.0}, {0.0, 12.0}}, 0.30, 2.80, lvl_fl2);
        (void)doc.create_wall("Upper West Wall",  Line2{{0.0, 12.0}, {0.0, 0.0}}, 0.30, 2.80, lvl_fl2);

        // Door (H=2.10m) fits under 2.70m infill wall with 0.60m concrete lintel/beam above
        doc.create_door("Entry Door", w1_south, 3.0, 1.00, 2.10);
        doc.create_window("Facade Window", w1_south, 8.5, 1.50, 1.40, 0.9);
        doc.create_door("Interior Door", w1_inner, 3.0, 0.90, 2.10);
    }

    doc.auto_join_walls();
    doc.set_automatic_wall_join_enabled(true);
    doc.auto_join_structural_elements();
    doc.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    return project;
}

Project make_professional_house_template() {
    Project project{"Modern Courtyard Villa · 2 Storey"};
    auto& document = project.active_document();
    // Author the whole fixture in one batch. This keeps the initial frame
    // cheap and leaves joins/room discovery deterministic after all hosts,
    // openings and reusable family instances have been added.
    document.set_automatic_wall_join_enabled(false);

    const auto catalog = tbe::core::ensure_default_project_catalog(document);
    const auto concrete = catalog.concrete_material;
    const auto exterior_wall_type = catalog.exterior_wall_type;
    const auto interior_wall_type = catalog.interior_wall_type;
    const auto floor_assembly = catalog.wood_floor_assembly;
    const auto foundation_assembly = catalog.foundation_assembly;
    const auto ceiling_assembly = catalog.ceiling_assembly;
    const auto roof_assembly = catalog.roof_assembly;
    const auto stair_assembly = catalog.stair_assembly;

    const auto level_1 = document.create_level("Level 1", 0.0, 3.2);
    const auto level_2 = document.create_level("Level 2", 3.2, 3.2);
    const auto roof_level = document.create_level("Roof", 6.4, 3.2);
    const std::vector<Point2> footprint{
        {.x = 0.0, .y = 0.0},
        {.x = 12.0, .y = 0.0},
        {.x = 12.0, .y = 10.0},
        {.x = 0.0, .y = 10.0},
    };
    const auto rectangle = [](double min_x, double min_y, double max_x, double max_y) {
        return std::vector<Point2>{
            {.x = min_x, .y = min_y},
            {.x = max_x, .y = min_y},
            {.x = max_x, .y = max_y},
            {.x = min_x, .y = max_y},
        };
    };

    // Site datum is intentionally stepped: grass, driveway and paving never
    // share a coplanar face, which avoids mobile depth-buffer shimmer.
    document.create_slab(level_1, rectangle(-4.0, -5.0, 16.0, 15.0), 0.12,
                         catalog.grass_material, catalog.grass_assembly, -0.52);
    document.create_slab(level_1, rectangle(4.6, -4.0, 7.4, 0.0), 0.08,
                         catalog.asphalt_material, catalog.asphalt_floor_assembly, -0.34);
    document.create_slab(level_1, rectangle(3.4, -1.4, 8.6, 0.0), 0.06,
                         catalog.paving_material, catalog.paving_assembly, -0.24);
    document.create_slab(level_1, rectangle(1.0, 10.2, 11.0, 12.0), 0.06,
                         catalog.paving_material, catalog.paving_assembly, -0.24);
    document.create_slab(level_1, rectangle(-0.35, -0.35, 12.35, 10.35), 0.30,
                         concrete, foundation_assembly, -0.34);

    const auto add_wall = [&](std::string name, Point2 start, Point2 end, ElementId level_id,
                              ElementId type_id, ElementId top_level_id) {
        const auto wall_id = document.create_wall(std::move(name), Line2{.start = start, .end = end},
                                                  0.20, 3.2, level_id);
        document.set_wall_type(wall_id, type_id);
        document.set_wall_level_constraints(wall_id, level_id, top_level_id, 0.0, 0.0,
                                            tbe::core::WallHeightMode::TopLevel);
        return wall_id;
    };

    const auto add_family = [&](std::string_view name, std::string_view asset_id,
                                std::string_view type_id, std::string_view type_name,
                                std::string_view category, ElementId level_id, Point2 position,
                                double width_meters, double depth_meters, double height_meters) {
        const auto instance_id = document.create_proxy(
            std::string(name), level_id, position, width_meters, depth_meters, height_meters,
            make_family_detailed_mesh(asset_id, position, width_meters, depth_meters, height_meters));
        document.set_element_family_reference(
            instance_id, std::string(asset_id), std::string(name), std::string(type_id),
            std::string(type_name), std::string(category), {}, {}, {},
            family_plan_symbol(width_meters, depth_meters, category, asset_id, name));
        return instance_id;
    };

    const auto family_type = [](std::string_view asset_id) {
        return std::string(asset_id) + "-type";
    };
    const auto add_builtin_family = [&](std::string_view name, std::string_view asset_id,
                                        std::string_view type_name, std::string_view category,
                                        ElementId level_id, Point2 position,
                                        double width_meters, double depth_meters, double height_meters) {
        const auto type_id = family_type(asset_id);
        return add_family(name, asset_id, type_id, type_name, category, level_id, position,
                          width_meters, depth_meters, height_meters);
    };

    std::vector<ElementId> top_perimeter;
    for (const auto& [story_index, level_id] : std::array<std::pair<int, ElementId>, 2>{
             std::pair{0, level_1}, std::pair{1, level_2}}) {
        const auto top_level_id = story_index == 0 ? level_2 : roof_level;
        std::vector<ElementId> perimeter;
        perimeter.reserve(4);
        for (std::size_t edge = 0; edge < footprint.size(); ++edge) {
            perimeter.push_back(add_wall(
                story_index == 0 ? "Level 1 exterior wall" : "Level 2 exterior wall",
                footprint[edge], footprint[(edge + 1) % footprint.size()], level_id,
                exterior_wall_type, top_level_id));
        }

        // Architectural interior division forming fully enclosed, functional rooms
        // with exact joins to perimeter and spine walls:
        // West division between living and bedroom/study zones:
        (void)add_wall(
            story_index == 0 ? "Level 1 west dividing wall" : "Level 2 west dividing wall",
            {.x = 0.0, .y = 6.0}, {.x = 4.50, .y = 6.0}, level_id,
            interior_wall_type, top_level_id);
        // East division between kitchen and bathrooms/dressing zones:
        (void)add_wall(
            story_index == 0 ? "Level 1 east dividing wall" : "Level 2 east dividing wall",
            {.x = 7.50, .y = 6.0}, {.x = 12.0, .y = 6.0}, level_id,
            interior_wall_type, top_level_id);
        // Central foyer entrance walls (South zone):
        const auto wall_foyer_w = add_wall(
            story_index == 0 ? "Level 1 foyer west wall" : "Level 2 vestibule west wall",
            {.x = 4.50, .y = 0.0}, {.x = 4.50, .y = 4.0}, level_id,
            interior_wall_type, top_level_id);
        const auto wall_foyer_e = add_wall(
            story_index == 0 ? "Level 1 foyer east wall" : "Level 2 vestibule east wall",
            {.x = 7.50, .y = 0.0}, {.x = 7.50, .y = 4.0}, level_id,
            interior_wall_type, top_level_id);
        const auto wall_foyer_n = add_wall(
            story_index == 0 ? "Level 1 foyer north arch" : "Level 2 vestibule north wall",
            {.x = 4.50, .y = 4.0}, {.x = 7.50, .y = 4.0}, level_id,
            interior_wall_type, top_level_id);
        // Central staircase and gallery hall walls (North zone):
        const auto wall_hall_w = add_wall(
            story_index == 0 ? "Level 1 hall west wall" : "Level 2 gallery west wall",
            {.x = 4.50, .y = 4.0}, {.x = 4.50, .y = 10.0}, level_id,
            interior_wall_type, top_level_id);
        const auto wall_hall_e = add_wall(
            story_index == 0 ? "Level 1 hall east wall" : "Level 2 gallery east wall",
            {.x = 7.50, .y = 4.0}, {.x = 7.50, .y = 10.0}, level_id,
            interior_wall_type, top_level_id);
        // Bathrooms / service partition:
        (void)add_wall(
            story_index == 0 ? "Level 1 bath divider" : "Level 2 bath divider",
            {.x = 7.50, .y = 8.0}, {.x = 12.0, .y = 8.0}, level_id,
            interior_wall_type, top_level_id);

        // Interior doors connecting rooms seamlessly:
        document.create_door(story_index == 0 ? "Level 1 living room door" : "Level 2 master bed door",
                             wall_foyer_w, 2.00, 1.00, 2.10);
        document.create_door(story_index == 0 ? "Level 1 kitchen door" : "Level 2 bedroom door",
                             wall_foyer_e, 2.00, 1.00, 2.10);
        document.create_door(story_index == 0 ? "Level 1 hall portal" : "Level 2 gallery portal",
                             wall_foyer_n, 1.50, 1.10, 2.10);
        document.create_door(story_index == 0 ? "Level 1 guest room door" : "Level 2 study door",
                             wall_hall_w, 3.20, 0.90, 2.10);
        document.create_door(story_index == 0 ? "Level 1 guest bath door" : "Level 2 dressing door",
                             wall_hall_e, 2.80, 0.85, 2.10);
        document.create_door(story_index == 0 ? "Level 1 family bath door" : "Level 2 master bath door",
                             wall_hall_e, 4.80, 0.85, 2.10);

        // Exterior doors and facade windows:
        document.create_door(story_index == 0 ? "Level 1 main entrance" : "Level 2 balcony portal",
                             perimeter.front(), 6.00, 1.20, 2.20);
        document.create_door(story_index == 0 ? "Level 1 garden terrace door" : "Level 2 rear terrace door",
                             perimeter[2], 6.00, 1.20, 2.20);

        // Windows for natural illumination in all living areas:
        document.create_window(story_index == 0 ? "Level 1 living window south" : "Level 2 master window south",
                               perimeter.front(), 2.25, 2.20, 1.50, 0.80);
        document.create_window(story_index == 0 ? "Level 1 kitchen window south" : "Level 2 bedroom window south",
                               perimeter.front(), 9.75, 2.20, 1.50, 0.80);
        document.create_window(story_index == 0 ? "Level 1 living window west" : "Level 2 master window west",
                               perimeter[3], 7.50, 1.80, 1.45, 0.80);
        document.create_window(story_index == 0 ? "Level 1 study window west" : "Level 2 study window west",
                               perimeter[3], 2.50, 1.60, 1.45, 0.80);
        document.create_window(story_index == 0 ? "Level 1 dining window east" : "Level 2 bedroom window east",
                               perimeter[1], 2.50, 1.80, 1.45, 0.80);
        document.create_window(story_index == 0 ? "Level 1 guest bath window" : "Level 2 dressing window",
                               perimeter[1], 7.00, 0.90, 0.90, 1.40);
        document.create_window(story_index == 0 ? "Level 1 guest room window north" : "Level 2 study window north",
                               perimeter[2], 9.75, 1.80, 1.45, 0.80);
        document.create_window(story_index == 0 ? "Level 1 family bath window" : "Level 2 master bath window",
                               perimeter[2], 2.25, 0.90, 0.90, 1.40);

        // Structural columns on 6.0m grid:
        document.create_column(level_id, {.x = 0.70, .y = 0.70}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 6.00, .y = 0.70}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 11.30, .y = 0.70}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 0.70, .y = 5.00}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 11.30, .y = 5.00}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 0.70, .y = 9.30}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 6.00, .y = 9.30}, 0.30, 0.30, 3.2, concrete);
        document.create_column(level_id, {.x = 11.30, .y = 9.30}, 0.30, 0.30, 3.2, concrete);
        document.create_beam(level_id, {.x = 0.80, .y = 5.00}, {.x = 11.20, .y = 5.00}, 0.24, 0.42, concrete);
        document.create_beam(level_id, {.x = 0.80, .y = 9.30}, {.x = 11.20, .y = 9.30}, 0.24, 0.42, concrete);

        document.create_slab(level_id, footprint, 0.20, concrete, floor_assembly, 0.0);
        document.create_ceiling_system_from_profile(level_id, footprint, ceiling_assembly, 2.85);
        if (story_index == 0) {
            document.create_stair_layout(
                level_1, level_2,
                {{.x = 5.00, .y = 5.20}, {.x = 5.00, .y = 8.20}, {.x = 6.80, .y = 8.20}},
                1.15, 3.2, 18, 17, 0.90, tbe::core::StairLayoutKind::LShape, true,
                concrete, stair_assembly);
        } else {
            top_perimeter = perimeter;
        }
    }

    // Smooth entry garden terrace feature: elegant architectural curved balustrade
    // wall welcoming guests into the courtyard at the main entry portico.
    const auto arc_center = Point2{.x = 6.0, .y = -3.50};
    const auto arc_radius = std::hypot(3.0, 1.70);
    const auto arc_start = std::atan2(1.70, -3.0);
    const auto arc_end = std::atan2(1.70, 3.0);
    document.create_curved_wall(
        "Curved entrance facade", Line2{.start = {.x = 3.0, .y = -1.80}, .end = {.x = 9.0, .y = -1.80}},
        tbe::core::WallArcData{
            .center = arc_center,
            .radius_meters = arc_radius,
            .start_angle_radians = arc_start,
            .sweep_radians = arc_end - arc_start,
        }, 0.20, 1.20, level_1, 0, exterior_wall_type);

    document.create_roof(roof_level, footprint, tbe::core::RoofType::AutoFootprint, 0.20,
                         concrete, roof_assembly, 25.0, 0.60, std::move(top_perimeter));

    // Comprehensive architectural furnishings:
    // Level 1:
    // Mehmonxona (Living Room):
    add_builtin_family("Sofa · Three Seat", "builtin-sofa-three-seat-v1",
                       "Three Seat 2200 × 900 × 850", "furniture", level_1,
                       {.x = 2.25, .y = 2.00}, 2.20, 0.90, 0.85);
    add_builtin_family("Sofa · Two Seat", "builtin-sofa-two-seat-simple-v1",
                       "Two Seat 1600 × 850 × 820", "furniture", level_1,
                       {.x = 1.20, .y = 3.60}, 1.60, 0.85, 0.82);
    add_builtin_family("Armchair · Simple", "builtin-chair-armchair-simple-v1",
                       "Armchair 850 × 850 × 850", "furniture", level_1,
                       {.x = 3.40, .y = 3.60}, 0.85, 0.85, 0.85);
    add_builtin_family("Table · Coffee", "builtin-table-coffee-simple-v1",
                       "Coffee 1100 × 600 × 450", "furniture", level_1,
                       {.x = 2.25, .y = 3.20}, 1.10, 0.60, 0.45);
    add_builtin_family("Cabinet · Media Console", "builtin-storage-cabinet-v1",
                       "Modern 2560 × 750 × 2620", "casework", level_1,
                       {.x = 1.50, .y = 0.50}, 2.40, 0.50, 0.65);

    // Oshxona & Dining (Kitchen & Dining):
    add_builtin_family("Table · Dining", "builtin-table-dining-v1",
                       "Dining 1800 × 900 × 750", "furniture", level_1,
                       {.x = 9.75, .y = 2.50}, 1.80, 0.90, 0.75);
    add_builtin_family("Chair · Dining A", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 8.80, .y = 2.50}, 0.52, 0.55, 0.90);
    add_builtin_family("Chair · Dining B", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 10.70, .y = 2.50}, 0.52, 0.55, 0.90);
    add_builtin_family("Chair · Dining C", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 9.75, .y = 1.80}, 0.52, 0.55, 0.90);
    add_builtin_family("Chair · Dining D", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 9.75, .y = 3.20}, 0.52, 0.55, 0.90);
    add_builtin_family("Cabinet · Kitchen Base", "builtin-kitchen-base-cabinet-v1",
                       "Base 2400 × 650 × 900", "casework", level_1,
                       {.x = 10.50, .y = 0.65}, 2.40, 0.65, 0.90);
    add_builtin_family("Table · Kitchen Island", "builtin-table-kitchen-island-v1",
                       "Island 1800 × 900 × 900", "casework", level_1,
                       {.x = 9.75, .y = 4.50}, 1.80, 0.90, 0.90);
    add_builtin_family("Appliance · Refrigerator", "builtin-appliance-refrigerator-v1",
                       "Freestanding 900 × 750 × 2050", "casework", level_1,
                       {.x = 11.20, .y = 5.20}, 0.90, 0.75, 2.05);

    // Dahliz / Foyer:
    add_builtin_family("Cabinet · Cloakroom Wardrobe", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_1,
                       {.x = 5.20, .y = 3.50}, 1.20, 0.60, 2.10);

    // Guest Bedroom:
    add_builtin_family("Bed · Double Guest", "builtin-bed-double-v1",
                       "Double 1800 × 2000 × 1050", "furniture", level_1,
                       {.x = 2.25, .y = 8.20}, 1.80, 2.00, 1.05);
    add_builtin_family("Nightstand · Guest Left", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_1,
                       {.x = 1.00, .y = 8.20}, 0.50, 0.45, 0.55);
    add_builtin_family("Nightstand · Guest Right", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_1,
                       {.x = 3.50, .y = 8.20}, 0.50, 0.45, 0.55);
    add_builtin_family("Table · Desk Guest", "builtin-table-desk-simple-v1",
                       "Desk 1400 × 700 × 750", "furniture", level_1,
                       {.x = 3.60, .y = 6.60}, 1.40, 0.70, 0.75);
    add_builtin_family("Chair · Office Guest", "builtin-chair-office-v1",
                       "Office Chair 600 × 600 × 950", "furniture", level_1,
                       {.x = 3.60, .y = 7.10}, 0.60, 0.60, 0.95);
    add_builtin_family("Wardrobe · Guest", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_1,
                       {.x = 0.60, .y = 6.60}, 1.20, 0.60, 2.10);

    // Bathrooms Level 1:
    add_builtin_family("Fixture · Toilet Guest", "builtin-fixture-toilet-v1",
                       "Floor Mounted 400 × 700 × 450", "genericModel", level_1,
                       {.x = 8.40, .y = 6.80}, 0.40, 0.70, 0.45);
    add_builtin_family("Fixture · Vanity Guest", "builtin-fixture-vanity-v1",
                       "Single 900 × 550 × 850", "casework", level_1,
                       {.x = 10.50, .y = 6.80}, 0.90, 0.55, 0.85);
    add_builtin_family("Fixture · Bathtub Family", "builtin-fixture-bathtub-v1",
                       "Standard 1700 × 750 × 600", "genericModel", level_1,
                       {.x = 10.50, .y = 9.10}, 1.70, 0.75, 0.60);
    add_builtin_family("Fixture · Toilet Family", "builtin-fixture-toilet-v1",
                       "Floor Mounted 400 × 700 × 450", "genericModel", level_1,
                       {.x = 8.40, .y = 9.10}, 0.40, 0.70, 0.45);
    add_builtin_family("Fixture · Vanity Family", "builtin-fixture-vanity-v1",
                       "Single 900 × 550 × 850", "casework", level_1,
                       {.x = 8.40, .y = 8.30}, 0.90, 0.55, 0.85);

    // Columns:
    add_builtin_family("Column · Exterior Classic West", "builtin-exterior-column-v1",
                       "Classic 620 × 620 × 3120", "column", level_1,
                       {.x = 3.20, .y = -0.80}, 0.62, 0.62, 3.12);
    add_builtin_family("Column · Exterior Classic East", "builtin-exterior-column-v1",
                       "Classic 620 × 620 × 3120", "column", level_1,
                       {.x = 8.80, .y = -0.80}, 0.62, 0.62, 3.12);

    // Level 2 Furnishings:
    // Master Bedroom Suite:
    add_builtin_family("Bed · Double Master", "builtin-bed-double-v1",
                       "Double 1800 × 2000 × 1050", "furniture", level_2,
                       {.x = 2.25, .y = 2.80}, 1.80, 2.00, 1.05);
    add_builtin_family("Nightstand · Master Left", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_2,
                       {.x = 1.00, .y = 2.80}, 0.50, 0.45, 0.55);
    add_builtin_family("Nightstand · Master Right", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_2,
                       {.x = 3.50, .y = 2.80}, 0.50, 0.45, 0.55);
    add_builtin_family("Armchair · Master Lounge", "builtin-chair-armchair-simple-v1",
                       "Armchair 850 × 850 × 850", "furniture", level_2,
                       {.x = 1.20, .y = 1.20}, 0.85, 0.85, 0.85);
    add_builtin_family("Wardrobe · Master", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_2,
                       {.x = 3.60, .y = 5.20}, 1.20, 0.60, 2.10);

    // Children Bedroom:
    add_builtin_family("Bed · Single Children A", "builtin-bed-single-v1",
                       "Single 1000 × 2000 × 950", "furniture", level_2,
                       {.x = 8.50, .y = 2.20}, 1.00, 2.00, 0.95);
    add_builtin_family("Bed · Single Children B", "builtin-bed-single-v1",
                       "Single 1000 × 2000 × 950", "furniture", level_2,
                       {.x = 11.00, .y = 2.20}, 1.00, 2.00, 0.95);
    add_builtin_family("Nightstand · Children", "builtin-nightstand-bedside-simple-v1",
                       "Nightstand 500 × 450 × 550", "furniture", level_2,
                       {.x = 9.75, .y = 2.20}, 0.50, 0.45, 0.55);
    add_builtin_family("Table · Desk Children", "builtin-table-desk-simple-v1",
                       "Desk 1400 × 700 × 750", "furniture", level_2,
                       {.x = 9.75, .y = 5.20}, 1.40, 0.70, 0.75);
    add_builtin_family("Chair · Office Children", "builtin-chair-office-v1",
                       "Office Chair 600 × 600 × 950", "furniture", level_2,
                       {.x = 9.75, .y = 4.60}, 0.60, 0.60, 0.95);
    add_builtin_family("Bookshelf · Children", "builtin-bookshelf-open-simple-v1",
                       "Bookshelf 1200 × 350 × 1800", "furniture", level_2,
                       {.x = 11.30, .y = 4.00}, 1.20, 0.35, 1.80);

    // Home Office / Study:
    add_builtin_family("Table · Desk Study", "builtin-table-desk-simple-v1",
                       "Desk 1400 × 700 × 750", "furniture", level_2,
                       {.x = 2.25, .y = 8.50}, 1.40, 0.70, 0.75);
    add_builtin_family("Chair · Office Study", "builtin-chair-office-v1",
                       "Office Chair 600 × 600 × 950", "furniture", level_2,
                       {.x = 2.25, .y = 7.80}, 0.60, 0.60, 0.95);
    add_builtin_family("Bookshelf · Study", "builtin-bookshelf-open-simple-v1",
                       "Bookshelf 1200 × 350 × 1800", "furniture", level_2,
                       {.x = 0.60, .y = 8.50}, 1.20, 0.35, 1.80);
    add_builtin_family("Sofa · Study Lounge", "builtin-sofa-two-seat-simple-v1",
                       "Two Seat 1600 × 850 × 820", "furniture", level_2,
                       {.x = 3.50, .y = 7.50}, 1.60, 0.85, 0.82);

    // Walk-in Dressing:
    add_builtin_family("Wardrobe · Dressing A", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_2,
                       {.x = 8.50, .y = 6.80}, 1.20, 0.60, 2.10);
    add_builtin_family("Wardrobe · Dressing B", "builtin-wardrobe-two-door-simple-v1",
                       "Wardrobe 1200 × 600 × 2100", "casework", level_2,
                       {.x = 10.50, .y = 6.80}, 1.20, 0.60, 2.10);

    // Bathrooms Level 2:
    add_builtin_family("Fixture · Bathtub Master", "builtin-fixture-bathtub-v1",
                       "Standard 1700 × 750 × 600", "genericModel", level_2,
                       {.x = 10.50, .y = 9.10}, 1.70, 0.75, 0.60);
    add_builtin_family("Fixture · Toilet Master", "builtin-fixture-toilet-v1",
                       "Floor Mounted 400 × 700 × 450", "genericModel", level_2,
                       {.x = 8.40, .y = 9.10}, 0.40, 0.70, 0.45);
    add_builtin_family("Fixture · Vanity Master", "builtin-fixture-vanity-v1",
                       "Single 900 × 550 × 850", "casework", level_2,
                       {.x = 8.40, .y = 8.30}, 0.90, 0.55, 0.85);

    // Railing for upper gallery:
    add_builtin_family("Railing · Gallery Glass", "builtin-railing-glass-modern-v1",
                       "Glass Railing 2000 × 100 × 1000", "genericModel", level_2,
                       {.x = 5.00, .y = 7.00}, 2.00, 0.10, 1.00);

    // Courtyard compound site elements: driveway vehicle, gates, fencing and lighting
    add_builtin_family("Sedan Vehicle · Driveway", "builtin-vehicle-car-sedan-v1",
                       "Sedan 1850 × 4800 × 1450", "genericModel", level_1,
                       {.x = 6.00, .y = -2.50}, 1.85, 4.80, 1.45);
    add_builtin_family("Courtyard Swing Gate", "builtin-gate-courtyard-swing-v1",
                       "Swing Gate 3600 × 200 × 2400", "genericModel", level_1,
                       {.x = 6.00, .y = -4.20}, 3.60, 0.20, 2.40);
    add_builtin_family("Pedestrian Wicket Gate", "builtin-gate-wicket-pedestrian-v1",
                       "Wicket Gate 1000 × 140 × 2200", "genericModel", level_1,
                       {.x = 3.60, .y = -4.20}, 1.00, 0.14, 2.20);
    add_builtin_family("Boundary Fence Panel West", "builtin-fence-perimeter-panel-v1",
                       "Slat Fence Panel 2500 × 80 × 1800", "genericModel", level_1,
                       {.x = 0.50, .y = -4.20}, 2.50, 0.08, 1.80);
    add_builtin_family("Boundary Fence Panel East", "builtin-fence-perimeter-panel-v1",
                       "Slat Fence Panel 2500 × 80 × 1800", "genericModel", level_1,
                       {.x = 10.50, .y = -4.20}, 2.50, 0.08, 1.80);
    add_builtin_family("Garden Bollard Light 1", "builtin-lighting-garden-bollard-v1",
                       "Garden Bollard Luminaire", "genericModel", level_1,
                       {.x = 3.00, .y = -1.20}, 0.18, 0.18, 0.85);
    add_builtin_family("Garden Bollard Light 2", "builtin-lighting-garden-bollard-v1",
                       "Garden Bollard Luminaire", "genericModel", level_1,
                       {.x = 9.00, .y = -1.20}, 0.18, 0.18, 0.85);
    add_builtin_family("Garden Bollard Light 3", "builtin-lighting-garden-bollard-v1",
                       "Garden Bollard Luminaire", "genericModel", level_1,
                       {.x = 0.80, .y = 10.50}, 0.18, 0.18, 0.85);
    add_builtin_family("Garden Bollard Light 4", "builtin-lighting-garden-bollard-v1",
                       "Garden Bollard Luminaire", "genericModel", level_1,
                       {.x = 11.20, .y = 10.50}, 0.18, 0.18, 0.85);
    add_builtin_family("Garden Terrace Dining Table", "builtin-table-dining-v1",
                       "Dining 1800 × 900 × 750", "furniture", level_1,
                       {.x = 6.00, .y = 11.10}, 1.80, 0.90, 0.75);
    add_builtin_family("Garden Terrace Dining Chair A", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 4.90, .y = 11.10}, 0.52, 0.55, 0.90);
    add_builtin_family("Garden Terrace Dining Chair B", "builtin-chair-dining-v1",
                       "Dining Chair", "furniture", level_1,
                       {.x = 7.10, .y = 11.10}, 0.52, 0.55, 0.90);

    document.auto_join_walls();
    document.set_automatic_wall_join_enabled(true);
    document.auto_join_structural_elements();
    const auto room_ids = document.detect_rooms();
    for (const auto room_id : room_ids) {
        const auto* elem = document.find_ptr(room_id);
        if (elem == nullptr || elem->room() == nullptr) continue;
        const auto* room = elem->room();
        const auto& poly = !room->interior_boundary_polygon.empty()
            ? room->interior_boundary_polygon
            : room->centerline_boundary_polygon;
        if (poly.empty()) continue;
        double cx = 0.0, cy = 0.0;
        for (const auto& pt : poly) {
            cx += pt.x;
            cy += pt.y;
        }
        cx /= poly.size();
        cy /= poly.size();

        if (room->level_id == level_1) {
            if (cx < 4.5 && cy < 6.0) {
                document.update_room(room_id, "Mehmonxona (Living Room)", "101");
            } else if (cx > 7.5 && cy < 6.0) {
                document.update_room(room_id, "Oshxona va Oshxona zali (Kitchen & Dining)", "102");
            } else if (cx >= 4.5 && cx <= 7.5 && cy < 4.0) {
                document.update_room(room_id, "Dahliz / Kirish (Entrance Foyer)", "103");
            } else if (cx >= 4.5 && cx <= 7.5 && cy >= 4.0) {
                document.update_room(room_id, "Asosiy Pillapoya zali (Staircase Hall)", "104");
            } else if (cx < 4.5 && cy >= 6.0) {
                document.update_room(room_id, "Mehmonlar xonasi (Guest Bedroom)", "105");
            } else if (cx > 7.5 && cy >= 6.0 && cy < 8.0) {
                document.update_room(room_id, "Mehmonlar sanuzeli (Guest Powder Room)", "106");
            } else if (cx > 7.5 && cy >= 8.0) {
                document.update_room(room_id, "Katta hammom (Family Bathroom)", "107");
            }
        } else if (room->level_id == level_2) {
            if (cx < 4.5 && cy < 6.0) {
                document.update_room(room_id, "Master yotoqxona (Master Bedroom Suite)", "201");
            } else if (cx > 7.5 && cy < 6.0) {
                document.update_room(room_id, "Bolalar yotoqxonasi (Children's Bedroom)", "202");
            } else if (cx >= 4.5 && cx <= 7.5 && cy < 4.0) {
                document.update_room(room_id, "Balkon vestibyuli (Balcony Foyer)", "203");
            } else if (cx >= 4.5 && cx <= 7.5 && cy >= 4.0) {
                document.update_room(room_id, "2-qavat Galereyasi (Upper Gallery)", "204");
            } else if (cx < 4.5 && cy >= 6.0) {
                document.update_room(room_id, "Shaxsiy ish kabineti (Home Office & Study)", "205");
            } else if (cx > 7.5 && cy >= 6.0 && cy < 8.0) {
                document.update_room(room_id, "Kiyinish xonasi (Walk-in Dressing)", "206");
            } else if (cx > 7.5 && cy >= 8.0) {
                document.update_room(room_id, "2-qavat Master hammomi (Upper Master Bath)", "207");
            }
        }
    }
    (void)document.generate_floor_systems_for_all_rooms(floor_assembly);
    (void)document.generate_ceiling_systems_for_all_rooms(ceiling_assembly, 2.85);
    document.clear_dirty_room_requests();
    document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    return project;
}

Project make_showcase_template(int template_kind) {
    if (template_kind == 3) {
        return make_professional_house_template();
    }
    if (template_kind == 5) {
        return make_structural_building_template(false);
    }
    if (template_kind == 6) {
        return make_structural_building_template(true);
    }
    if (template_kind < 0 || template_kind > 8) {
        throw std::invalid_argument("showcase template kind must be 0..8");
    }

    const auto is_campus = template_kind == 2;
    const auto is_town = template_kind == 4;
    const auto is_megatown = template_kind == 7;
    const auto is_megacity = template_kind == 8;
    const auto is_town_network = is_town || is_megatown || is_megacity;
    const auto building_count = (is_megatown || is_megacity) ? 100 : (is_town ? 12 : (is_campus ? 6 : 1));
    const auto story_count = is_megacity ? 90 : (template_kind == 0 ? 3 : 9);
    const auto project_name = template_kind == 0
        ? "Modern Glass Courtyard House"
        : template_kind == 1
            ? "Modern Glass Residential Tower"
            : is_megacity
                ? "Arvela Megacity · 100 Skyscrapers × 90 Storeys"
                : is_megatown
                    ? "Arvela Megatown · 100 Buildings × 9 Storeys"
                    : is_town
                        ? "Arvela Meadow Town"
                        : "Modern Glass Courtyard Campus";
    Project project{project_name};
    auto& document = project.active_document();
    // The showcase fixture is intentionally authored as one deterministic
    // transaction. Joins and room discovery run once after all buildings and
    // site elements exist, so each building remains easy to edit afterwards.
    document.set_automatic_wall_join_enabled(false);

    const auto catalog = tbe::core::ensure_default_project_catalog(document);
    const auto concrete = catalog.concrete_material;
    const auto asphalt = catalog.asphalt_material;
    const auto paving = catalog.paving_material;
    const auto grass = catalog.grass_material;
    const auto glass_wall_type = catalog.exterior_glass_wall_type;
    const auto structural_wall_type = catalog.concrete_core_wall_type;
    const auto glass_partition_type = catalog.interior_glass_wall_type;
    const auto interior_floor_assembly = catalog.wood_floor_assembly;
    const auto asphalt_assembly = catalog.asphalt_floor_assembly;
    const auto paving_assembly = catalog.paving_assembly;
    const auto lawn_assembly = catalog.grass_assembly;
    const auto foundation_assembly = catalog.showcase_foundation_assembly;
    const auto ceiling_assembly = catalog.ceiling_assembly;
    const auto roof_assembly = catalog.roof_assembly;
    const auto stair_assembly = catalog.stair_assembly;

    std::vector<ElementId> levels;
    levels.reserve(static_cast<std::size_t>(story_count + 1));
    for (int story = 0; story < story_count; ++story) {
        levels.push_back(document.create_level(
            "Showcase Level " + std::to_string(story + 1),
            story * 3.2,
            3.2));
    }
    const auto roof_level_id = document.create_level(
        "Showcase Roof",
        story_count * 3.2,
        3.2);

    constexpr double width = 14.0;
    constexpr double depth = 10.0;
    constexpr double pitch_x = 24.0;
    constexpr double pitch_y = 20.0;
    constexpr double margin_x = 4.0;
    constexpr double margin_y = 5.0;
    const auto columns = (is_megatown || is_megacity) ? 10 : (is_town ? 4 : (is_campus ? 3 : 1));
    const auto rows = (is_megatown || is_megacity) ? 10 : (is_town ? 3 : (is_campus ? 2 : 1));
    const auto max_building_width = is_town_network ? 19.0 : width;
    const auto max_building_depth = is_town_network ? 12.0 : depth;
    const auto site_min_x = -margin_x;
    const auto site_min_y = -margin_y;
    const auto site_max_x = is_campus
        ? 5.0 + (columns - 1) * pitch_x + width + margin_x
        : is_town_network
            ? 5.0 + (columns - 1) * pitch_x + max_building_width + margin_x
        : 5.0 + width + margin_x;
    const auto site_max_y = is_campus
        ? (rows - 1) * pitch_y + depth + margin_y
        : is_town_network
            ? (rows - 1) * pitch_y + max_building_depth + margin_y
        : depth + margin_y;
    const auto rectangle = [](double min_x, double min_y, double max_x, double max_y) {
        return std::vector<Point2>{
            {.x = min_x, .y = min_y},
            {.x = max_x, .y = min_y},
            {.x = max_x, .y = max_y},
            {.x = min_x, .y = max_y},
        };
    };

    // Site vertical datum: building floors finish at z=0. The lawn, road and
    // paving are stepped below that datum so their coplanar borders never
    // compete in the depth buffer on mobile GPUs.
    document.create_slab(
        levels.front(), rectangle(site_min_x, site_min_y, site_max_x, site_max_y),
        0.12, grass, lawn_assembly, -0.46);
    // Asphalt is kept in simple, non-overlapping bands so it reads as a road
    // and parking surface in both solid and shaded viewport modes.
    document.create_slab(
        levels.front(), rectangle(site_min_x, 0.8, site_max_x, 2.0),
        0.08, asphalt, asphalt_assembly, -0.34);
    if (is_campus) {
        document.create_slab(
            levels.front(), rectangle(site_min_x, 18.2, site_max_x, 22.0),
            0.08, asphalt, asphalt_assembly, -0.34);
    }
    if (is_town_network) {
        // A town/city reads better as a connected street network than as a
        // grid of isolated towers. Split the north/south roads at each
        // east/west road so their coplanar intersections never shimmer on
        // mobile depth buffers.
        std::vector<double> horizontal_road_starts;
        for (int row = 0; row < rows - 1; ++row) {
            const auto road_start = 5.0 + ((row + 1) * pitch_y) - 6.8;
            horizontal_road_starts.push_back(road_start);
            document.create_slab(
                levels.front(), rectangle(site_min_x, road_start, site_max_x, road_start + 3.8),
                0.08, asphalt, asphalt_assembly, -0.34);
        }
        for (int column = 1; column < columns; ++column) {
            const auto road_start = 5.0 + (column * pitch_x) - 2.2;
            auto segment_start = site_min_y;
            for (const auto road_y : horizontal_road_starts) {
                document.create_slab(
                    levels.front(), rectangle(road_start, segment_start, road_start + 2.2, road_y),
                    0.08, asphalt, asphalt_assembly, -0.34);
                segment_start = road_y + 3.8;
            }
            document.create_slab(
                levels.front(), rectangle(road_start, segment_start, road_start + 2.2, site_max_y),
                0.08, asphalt, asphalt_assembly, -0.34);
        }
        const auto plaza_col = is_megatown || is_megacity ? 4.5 : 1.5;
        const auto plaza_row = is_megatown || is_megacity ? 4.5 : 1.0;
        const auto plaza_x = 5.0 + (plaza_col * pitch_x);
        const auto plaza_y = 5.0 + (plaza_row * pitch_y) - 5.5;
        document.create_slab(
            levels.front(), rectangle(plaza_x, plaza_y, plaza_x + 9.0, plaza_y + 5.0),
            0.06, paving, paving_assembly, -0.25);
    }
    for (int building = 0; building < building_count; ++building) {
        if ((building + 1) % 10 == 0 || building == 0) {
            LOG_BENCH("Creating building %d / %d (%d storeys)...", building + 1, building_count, story_count);
        }
        const auto column = building % columns;
        const auto row = building / columns;
        const auto origin_x = 5.0 + static_cast<double>(column) * pitch_x;
        const auto origin_y = 5.0 + static_cast<double>(row) * pitch_y;
        const auto variant = is_town_network ? building % 4 : 0;
        const auto is_office = is_town_network && (building % 5 == 0 || building % 5 == 3);
        const auto width = is_town_network
            ? (variant == 3 ? 19.0 : (variant == 1 ? 16.0 : (variant == 2 ? 13.0 : 12.0)))
            : 14.0;
        const auto depth = is_town_network
            ? (variant == 3 ? 8.0 : (variant == 1 ? 10.0 : (variant == 2 ? 12.0 : 9.0)))
            : 10.0;
        const auto building_label = std::string(is_office ? "Office " : (is_megacity ? "Skyscraper " : "Residential ")) +
            std::to_string(building + 1) + " ";
        const std::vector<Point2> footprint = is_town_network && variant == 2
            ? std::vector<Point2>{
                {.x = origin_x, .y = origin_y},
                {.x = origin_x + width, .y = origin_y},
                {.x = origin_x + width, .y = origin_y + depth * 0.50},
                {.x = origin_x + width * 0.58, .y = origin_y + depth * 0.50},
                {.x = origin_x + width * 0.58, .y = origin_y + depth},
                {.x = origin_x, .y = origin_y + depth},
            }
            : rectangle(origin_x, origin_y, origin_x + width, origin_y + depth);

        // Each entrance gets a short paving apron. The walk stays outside the
        // footprint, so the site never fights the building's floor slabs.
        document.create_slab(
            levels.front(), rectangle(origin_x + width * 0.5 - 2.0, origin_y - 3.0,
                                      origin_x + width * 0.5 + 2.0, origin_y - 1.1),
            0.06, paving, paving_assembly, -0.26);
        document.create_slab(
            levels.front(), rectangle(origin_x - 1.0, origin_y - 1.1,
                                      origin_x + width + 1.0, origin_y),
            0.06, paving, paving_assembly, -0.26);

        document.create_slab(
            levels.front(), footprint, 0.34, concrete, foundation_assembly, -0.34);
        std::vector<ElementId> top_perimeter;
        for (int story = 0; story < story_count; ++story) {
            const auto level_id = levels[static_cast<std::size_t>(story)];
            std::vector<ElementId> perimeter;
            perimeter.reserve(4);
            for (std::size_t edge = 0; edge < footprint.size(); ++edge) {
                const auto wall_id = document.create_wall(
                    building_label + "curtain wall",
                    Line2{.start = footprint[edge], .end = footprint[(edge + 1) % footprint.size()]},
                    is_town ? (is_office ? 0.30 : 0.28) : 0.24,
                    3.2,
                    level_id);
                // Keep the entrance and facade glazing on solid host walls.
                // The long side elevations are uninterrupted curtain walls;
                // they are intentionally not valid opening hosts.
                document.set_wall_type(wall_id, edge == 1 || edge == 3
                    ? glass_wall_type
                    : structural_wall_type);
                if (story + 1 < story_count) {
                    document.set_wall_level_constraints(
                        wall_id, level_id, levels[static_cast<std::size_t>(story + 1)],
                        0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
                }
                perimeter.push_back(wall_id);
            }

            // The core is deliberately centered and fully inside the footprint:
            // the stair and core door can never land on a facade corner.
            const auto core_min_x = origin_x + 5.2;
            const auto core_max_x = origin_x + 8.8;
            const auto core_min_y = origin_y + 2.3;
            const auto core_max_y = origin_y + 7.7;
            const std::vector<Line2> core_axes{
                Line2{.start = {.x = core_min_x, .y = core_min_y}, .end = {.x = core_max_x, .y = core_min_y}},
                Line2{.start = {.x = core_max_x, .y = core_min_y}, .end = {.x = core_max_x, .y = core_max_y}},
                Line2{.start = {.x = core_max_x, .y = core_max_y}, .end = {.x = core_min_x, .y = core_max_y}},
                Line2{.start = {.x = core_min_x, .y = core_max_y}, .end = {.x = core_min_x, .y = core_min_y}},
            };
            ElementId front_core_wall_id{};
            for (std::size_t edge = 0; edge < core_axes.size(); ++edge) {
                const auto core_wall = document.create_wall(
                    "Building " + std::to_string(building + 1) + " service core",
                    core_axes[edge], 0.18, 3.2, level_id);
                if (edge == 0) {
                    front_core_wall_id = core_wall;
                }
                document.set_wall_type(
                    core_wall, edge == 1 ? glass_partition_type : structural_wall_type);
                if (story + 1 < story_count) {
                    document.set_wall_level_constraints(
                        core_wall, level_id, levels[static_cast<std::size_t>(story + 1)],
                        0.0, 0.0, tbe::core::WallHeightMode::TopLevel);
                }
            }
            // Both door and window offsets have a 0.80 m corner clearance.
            // The town's compact/L-shaped variants keep a single robust main
            // entry; the facade windows are added only to the regular campus
            // rectangles where their host intervals are deterministic.
            if (!is_town && !is_megatown && !is_megacity) {
                document.create_door(
                    "Building " + std::to_string(building + 1) + " core door",
                    front_core_wall_id,
                    1.30, 1.0, 2.1);

                document.create_door(
                    "Building " + std::to_string(building + 1) + " main entry",
                    perimeter.front(), width * 0.5 - 0.65, 1.30, 2.20);
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front glazing",
                    perimeter.front(), 2.40, 1.80, 1.45, 0.90);
                if (!(variant == 2)) {
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear glazing",
                        perimeter[2], 4.20, 2.20, 1.45, 0.90);
                }
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front window A",
                    perimeter.front(), 9.20, 1.60, 1.35, 1.00);
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front window B",
                    perimeter.front(), width >= 14.0 ? width - 2.60 : 7.20, 1.60, 1.35, 1.00);
                if (variant == 2) {
                    // The L-wing's short rear edge cannot host the same offsets as
                    // a rectangle. Use its long return edge instead and keep both
                    // openings comfortably away from the corners.
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window A",
                        perimeter[4], 1.00, 1.60, 1.20, 1.00);
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window B",
                        perimeter[4], 4.40, 1.60, 1.20, 1.00);
                } else {
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window A",
                        perimeter[2], 1.50, 1.60, 1.35, 1.00);
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window B",
                        perimeter[2], std::max(1.0, width - 5.00), 1.60, 1.35, 1.00);
                }
            } else if (is_megatown || is_megacity) {
                // Symmetrically spaced and robust doors and windows for mega-grid architectures
                document.create_door(
                    "Building " + std::to_string(building + 1) + " core door",
                    front_core_wall_id,
                    1.80, 1.0, 2.1);

                document.create_door(
                    "Building " + std::to_string(building + 1) + " main entry",
                    perimeter.front(), width * 0.50, 1.20, 2.20);

                // Front windows placed symmetrically around entry
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front window left",
                    perimeter.front(), width * 0.22, 1.40, 1.40, 0.90);
                document.create_window(
                    "Building " + std::to_string(building + 1) + " front window right",
                    perimeter.front(), width * 0.78, 1.40, 1.40, 0.90);

                // Rear windows
                if (variant == 2) {
                    const auto rear_len = width * 0.58;
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window",
                        perimeter[4], rear_len * 0.50, 1.40, 1.30, 0.90);
                } else {
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window left",
                        perimeter[2], width * 0.28, 1.40, 1.30, 0.90);
                    document.create_window(
                        "Building " + std::to_string(building + 1) + " rear window right",
                        perimeter[2], width * 0.72, 1.40, 1.30, 0.90);
                }
            } else {
                document.create_door(
                    "Building " + std::to_string(building + 1) + " main entry",
                    perimeter.front(), width * 0.5 - 0.65, 1.30, 2.20);
            }

            document.create_column(level_id, {.x = origin_x + 1.2, .y = origin_y + 1.2}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = origin_x + width - 1.2, .y = origin_y + 1.2}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = origin_x + 1.2, .y = origin_y + depth - 1.2}, 0.28, 0.28, 3.2, concrete);
            document.create_column(level_id, {.x = origin_x + width - 1.2, .y = origin_y + depth - 1.2}, 0.28, 0.28, 3.2, concrete);
            document.create_beam(level_id, {.x = origin_x + 1.0, .y = origin_y + 5.0}, {.x = origin_x + width - 1.0, .y = origin_y + 5.0}, 0.24, 0.42, concrete);
            document.create_beam(level_id, {.x = origin_x + 7.0, .y = origin_y + 1.0}, {.x = origin_x + 7.0, .y = origin_y + depth - 1.0}, 0.24, 0.42, concrete);

            if (story + 1 < story_count) {
                document.create_stair(
                    level_id, levels[static_cast<std::size_t>(story + 1)],
                    {.x = core_min_x + 0.40, .y = core_min_y + 0.50},
                    {.x = 0.0, .y = 1.0}, 1.20, 3.2, 3.8, 18, 17,
                    concrete, stair_assembly);
            }
            document.create_slab(level_id, footprint, 0.198, concrete, interior_floor_assembly, 0.0);
            document.create_ceiling_system_from_profile(level_id, footprint, ceiling_assembly, 2.85);
            if (story + 1 == story_count) {
                top_perimeter = perimeter;
            }
        }
        document.create_roof(
            roof_level_id, footprint, tbe::core::RoofType::Flat, 0.20,
            concrete, roof_assembly, std::nullopt, 0.35, std::move(top_perimeter));
    }

    if (template_kind == 0) {
        // Modern Glass Courtyard House site & interior architectural furnishings
        add_template_builtin_family(
            document, "Sedan Vehicle · Driveway", "builtin-vehicle-car-sedan-v1",
            "builtin-vehicle-car-sedan-v1-type", "Sedan 1850 × 4800 × 1450", "genericModel",
            levels[0], {.x = 3.50, .y = 1.40}, 1.85, 4.80, 1.45
        );
        add_template_builtin_family(
            document, "Terrace Dining Table", "builtin-table-dining-v1",
            "builtin-table-dining-v1-type", "Dining 1800 × 900 × 750", "furniture",
            levels[0], {.x = 12.00, .y = -2.00}, 1.80, 0.90, 0.75
        );
        add_template_builtin_family(
            document, "Terrace Dining Chair A", "builtin-chair-dining-v1",
            "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
            levels[0], {.x = 12.00, .y = -2.85}, 0.52, 0.55, 0.90
        );
        add_template_builtin_family(
            document, "Terrace Dining Chair B", "builtin-chair-dining-v1",
            "builtin-chair-dining-v1-type", "Dining Chair", "furniture",
            levels[0], {.x = 12.00, .y = -1.15}, 0.52, 0.55, 0.90
        );
        add_template_builtin_family(
            document, "Living Room Sectional Sofa", "builtin-sofa-sectional-v1",
            "builtin-sofa-sectional-v1-type", "Sectional Sofa 2600 × 1800 × 850", "furniture",
            levels[0], {.x = 2.50, .y = 5.00}, 2.60, 1.80, 0.85
        );
        add_template_builtin_family(
            document, "Living Room Coffee Table", "builtin-table-coffee-simple-v1",
            "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 600 × 420", "furniture",
            levels[0], {.x = 2.50, .y = 6.20}, 1.00, 0.60, 0.42
        );
        add_template_builtin_family(
            document, "Living Room Armchair", "builtin-chair-armchair-simple-v1",
            "builtin-chair-armchair-simple-v1-type", "Armchair 800 × 800 × 800", "furniture",
            levels[0], {.x = 4.20, .y = 5.50}, 0.80, 0.80, 0.80
        );
        add_template_builtin_family(
            document, "Living Room Open Bookshelf", "builtin-bookshelf-open-simple-v1",
            "builtin-bookshelf-open-simple-v1-type", "Bookshelf 900 × 350 × 1800", "casework",
            levels[0], {.x = 0.80, .y = 7.50}, 0.90, 0.35, 1.80
        );
        add_template_builtin_family(
            document, "Kitchen Base Cabinets", "builtin-kitchen-base-cabinet-v1",
            "builtin-kitchen-base-cabinet-v1-type", "Base 2400 × 650 × 900", "casework",
            levels[0], {.x = 12.80, .y = 5.00}, 2.40, 0.65, 0.90
        );
        add_template_builtin_family(
            document, "Kitchen Refrigerator", "builtin-appliance-refrigerator-v1",
            "builtin-appliance-refrigerator-v1-type", "Freestanding Refrigerator", "casework",
            levels[0], {.x = 13.00, .y = 8.50}, 0.90, 0.75, 2.05
        );
        add_template_builtin_family(
            document, "Master Suite Double Bed", "builtin-bed-double-v1",
            "builtin-bed-double-v1-type", "Double Bed 1800 × 2000 × 1050", "furniture",
            levels[1], {.x = 2.50, .y = 5.00}, 1.80, 2.00, 1.05
        );
        add_template_builtin_family(
            document, "Master Suite Nightstand Left", "builtin-nightstand-bedside-simple-v1",
            "builtin-nightstand-bedside-simple-v1-type", "Nightstand 500 × 450 × 500", "casework",
            levels[1], {.x = 1.30, .y = 5.00}, 0.50, 0.45, 0.50
        );
        add_template_builtin_family(
            document, "Master Suite Nightstand Right", "builtin-nightstand-bedside-simple-v1",
            "builtin-nightstand-bedside-simple-v1-type", "Nightstand 500 × 450 × 500", "casework",
            levels[1], {.x = 3.70, .y = 5.00}, 0.50, 0.45, 0.50
        );
        add_template_builtin_family(
            document, "Master Suite Wardrobe", "builtin-wardrobe-two-door-simple-v1",
            "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1000 × 600 × 2000", "casework",
            levels[1], {.x = 4.60, .y = 8.50}, 1.00, 0.60, 2.00
        );
        add_template_builtin_family(
            document, "Master Suite Study Desk", "builtin-table-desk-simple-v1",
            "builtin-table-desk-simple-v1-type", "Desk 1200 × 650 × 750", "furniture",
            levels[1], {.x = 4.60, .y = 5.00}, 1.20, 0.65, 0.75
        );
        add_template_builtin_family(
            document, "Master Suite Armchair", "builtin-chair-armchair-simple-v1",
            "builtin-chair-armchair-simple-v1-type", "Armchair 800 × 800 × 800", "furniture",
            levels[1], {.x = 4.60, .y = 6.20}, 0.80, 0.80, 0.80
        );
        add_template_builtin_family(
            document, "Luxury Bathroom Bathtub", "builtin-fixture-bathtub-v1",
            "builtin-fixture-bathtub-v1-type", "Standard Bathtub 1700 × 750 × 600", "genericModel",
            levels[1], {.x = 2.50, .y = 8.50}, 1.70, 0.75, 0.60
        );
        add_template_builtin_family(
            document, "Luxury Bathroom Vanity", "builtin-fixture-vanity-v1",
            "builtin-fixture-vanity-v1-type", "Single Vanity 900 × 550 × 850", "casework",
            levels[1], {.x = 1.00, .y = 8.50}, 0.90, 0.55, 0.85
        );
        add_template_builtin_family(
            document, "Luxury Bathroom Toilet", "builtin-fixture-toilet-v1",
            "builtin-fixture-toilet-v1-type", "Floor Mounted Toilet", "genericModel",
            levels[1], {.x = 1.00, .y = 7.20}, 0.40, 0.70, 0.45
        );
        add_template_builtin_family(
            document, "Penthouse Lounge Sofa", "builtin-sofa-three-seat-v1",
            "builtin-sofa-three-seat-v1-type", "Three Seat Sofa", "furniture",
            levels[2], {.x = 2.50, .y = 5.00}, 2.20, 0.90, 0.85
        );
        add_template_builtin_family(
            document, "Penthouse Coffee Table", "builtin-table-coffee-simple-v1",
            "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 600 × 420", "furniture",
            levels[2], {.x = 2.50, .y = 6.20}, 1.00, 0.60, 0.42
        );
        add_template_builtin_family(
            document, "Penthouse Two-Seat Sofa", "builtin-sofa-two-seat-simple-v1",
            "builtin-sofa-two-seat-simple-v1-type", "Two Seat Sofa 1500 × 850 × 800", "furniture",
            levels[2], {.x = 4.20, .y = 5.00}, 1.50, 0.85, 0.80
        );
        add_template_builtin_family(
            document, "Penthouse Armchair", "builtin-chair-armchair-simple-v1",
            "builtin-chair-armchair-simple-v1-type", "Armchair 800 × 800 × 800", "furniture",
            levels[2], {.x = 0.80, .y = 5.00}, 0.80, 0.80, 0.80
        );
        add_template_builtin_family(
            document, "Penthouse Desk", "builtin-table-dining-v1",
            "builtin-table-dining-v1-type", "Executive Desk", "furniture",
            levels[2], {.x = 11.50, .y = 5.00}, 1.80, 0.90, 0.75
        );
        add_template_builtin_family(
            document, "Penthouse Open Bookshelf", "builtin-bookshelf-open-simple-v1",
            "builtin-bookshelf-open-simple-v1-type", "Bookshelf 900 × 350 × 1800", "casework",
            levels[2], {.x = 11.50, .y = 7.00}, 0.90, 0.35, 1.80
        );
        add_template_builtin_family(
            document, "Penthouse Storage Wardrobe", "builtin-wardrobe-two-door-simple-v1",
            "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1000 × 600 × 2000", "casework",
            levels[2], {.x = 13.00, .y = 7.00}, 1.00, 0.60, 2.00
        );
        add_template_builtin_family(
            document, "Garden Bollard Light 1", "builtin-lighting-garden-bollard-v1",
            "builtin-lighting-garden-bollard-v1-type", "Garden Bollard Luminaire", "genericModel",
            levels[0], {.x = 5.00, .y = -2.00}, 0.18, 0.18, 0.85
        );
        add_template_builtin_family(
            document, "Garden Bollard Light 2", "builtin-lighting-garden-bollard-v1",
            "builtin-lighting-garden-bollard-v1-type", "Garden Bollard Luminaire", "genericModel",
            levels[0], {.x = 9.00, .y = -2.00}, 0.18, 0.18, 0.85
        );
        add_template_builtin_family(
            document, "Garden Bollard Light 3", "builtin-lighting-garden-bollard-v1",
            "builtin-lighting-garden-bollard-v1-type", "Garden Bollard Luminaire", "genericModel",
            levels[0], {.x = 13.00, .y = -2.00}, 0.18, 0.18, 0.85
        );
    } else if (is_megatown || is_megacity) {
        // Furnish representative units and ground-floor lobbies with full architecture
        const auto furnished_buildings = std::min(building_count, 16);
        for (int b = 0; b < furnished_buildings; ++b) {
            const auto col = b % columns;
            const auto rw = b / columns;
            const auto bx = 5.0 + static_cast<double>(col) * pitch_x;
            const auto by = 5.0 + static_cast<double>(rw) * pitch_y;
            // Car in driveway
            add_template_builtin_family(
                document, "Vehicle · Building " + std::to_string(b + 1), "builtin-vehicle-car-sedan-v1",
                "builtin-vehicle-car-sedan-v1-type", "Sedan 1850 × 4800 × 1450", "genericModel",
                levels[0], {.x = bx + 2.0, .y = by - 3.50}, 1.85, 4.80, 1.45
            );
            // Living room sectional sofa
            add_template_builtin_family(
                document, "Sectional Sofa · Building " + std::to_string(b + 1), "builtin-sofa-sectional-v1",
                "builtin-sofa-sectional-v1-type", "Sectional Sofa 2600 × 1800 × 850", "furniture",
                levels[0], {.x = bx + 2.50, .y = by + 4.80}, 2.60, 1.80, 0.85
            );
            // Coffee table
            add_template_builtin_family(
                document, "Coffee Table · Building " + std::to_string(b + 1), "builtin-table-coffee-simple-v1",
                "builtin-table-coffee-simple-v1-type", "Coffee Table 1000 × 600 × 420", "furniture",
                levels[0], {.x = bx + 2.50, .y = by + 6.00}, 1.00, 0.60, 0.42
            );
            // Conference / dining table
            add_template_builtin_family(
                document, "Dining Table · Building " + std::to_string(b + 1), "builtin-table-dining-v1",
                "builtin-table-dining-v1-type", "Dining 1800 × 900 × 750", "furniture",
                levels[0], {.x = bx + 10.00, .y = by + 2.20}, 1.80, 0.90, 0.75
            );
            // Office study desk
            add_template_builtin_family(
                document, "Work Desk · Building " + std::to_string(b + 1), "builtin-table-desk-simple-v1",
                "builtin-table-desk-simple-v1-type", "Desk 1200 × 600 × 750", "furniture",
                levels[0], {.x = bx + 1.40, .y = by + 1.40}, 1.20, 0.60, 0.75
            );
            // Wardrobe cabinet
            add_template_builtin_family(
                document, "Wardrobe Cabinet · Building " + std::to_string(b + 1), "builtin-wardrobe-two-door-simple-v1",
                "builtin-wardrobe-two-door-simple-v1-type", "Wardrobe 1200 × 600 × 2100", "casework",
                levels[0], {.x = bx + 0.80, .y = by + 7.20}, 1.20, 0.60, 2.10
            );
        }
    }

    LOG_BENCH("All buildings generated. Starting auto_join_walls...");
    document.auto_join_walls();
    LOG_BENCH("auto_join_walls done. Starting auto_join_structural_elements...");
    document.set_automatic_wall_join_enabled(true);
    document.auto_join_structural_elements();
    LOG_BENCH("auto_join_structural_elements done. Starting room detection...");
    // Room-derived systems exercise the same authoring path users will use
    // after opening a template, while manual slabs remain visible as the
    // structural floor plates. Multi-building templates already have floor plates.
    if (is_megatown || is_megacity) {
        (void)document.detect_rooms_for_levels({levels.front()});
    } else {
        (void)document.detect_rooms();
    }
    LOG_BENCH("Room detection done. Generating floor/ceiling systems if applicable...");
    if (!is_campus && !is_town && !is_megatown && !is_megacity) {
        (void)document.generate_floor_systems_for_all_rooms(interior_floor_assembly);
        (void)document.generate_ceiling_systems_for_all_rooms(ceiling_assembly, 2.85);
    }
    document.clear_dirty_room_requests();
    LOG_BENCH("Starting regenerate_dirty_geometry(Envelope)...");
    document.regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
    LOG_BENCH("regenerate_dirty_geometry done! Showcase project is ready.");
    return project;
}

double distance(Point2 left, Point2 right) {
    const auto dx = left.x - right.x;
    const auto dy = left.y - right.y;
    return std::sqrt((dx * dx) + (dy * dy));
}

double clamp(double value, double min_value, double max_value) {
    return std::max(min_value, std::min(value, max_value));
}

double line_length(Line2 line) {
    return distance(line.start, line.end);
}

bool near_zero(double value) {
    return std::abs(value) < 1.0e-9;
}

double distance_point_to_segment(Point2 point, Line2 line, double* out_param = nullptr, Point2* out_projected = nullptr) {
    const auto dx = line.end.x - line.start.x;
    const auto dy = line.end.y - line.start.y;
    const auto length_squared = (dx * dx) + (dy * dy);
    if (length_squared <= 1.0e-12) {
        if (out_param != nullptr) {
            *out_param = 0.0;
        }
        if (out_projected != nullptr) {
            *out_projected = line.start;
        }
        return distance(point, line.start);
    }
    const auto t = clamp((((point.x - line.start.x) * dx) + ((point.y - line.start.y) * dy)) / length_squared, 0.0, 1.0);
    const auto projected = Point2{.x = line.start.x + (dx * t), .y = line.start.y + (dy * t)};
    if (out_param != nullptr) {
        *out_param = t;
    }
    if (out_projected != nullptr) {
        *out_projected = projected;
    }
    return distance(point, projected);
}

bool point_in_polygon(Point2 point, const std::vector<Point2>& polygon) {
    if (polygon.size() < 3) {
        return false;
    }
    auto inside = false;
    for (std::size_t i = 0, j = polygon.size() - 1; i < polygon.size(); j = i++) {
        const auto intersects = ((polygon[i].y > point.y) != (polygon[j].y > point.y)) &&
            (point.x < (polygon[j].x - polygon[i].x) * (point.y - polygon[i].y) / ((polygon[j].y - polygon[i].y) + 1.0e-12) + polygon[i].x);
        if (intersects) {
            inside = !inside;
        }
    }
    return inside;
}

AABB2D bounds_from_points(const std::vector<Point2>& points) {
    AABB2D bounds{};
    if (points.empty()) {
        return bounds;
    }
    bounds.min_x = bounds.max_x = points.front().x;
    bounds.min_y = bounds.max_y = points.front().y;
    for (const auto& point : points) {
        bounds.min_x = std::min(bounds.min_x, point.x);
        bounds.min_y = std::min(bounds.min_y, point.y);
        bounds.max_x = std::max(bounds.max_x, point.x);
        bounds.max_y = std::max(bounds.max_y, point.y);
    }
    return bounds;
}

std::vector<Point2> wall_body_polygon(Line2 axis, double thickness_meters) {
    const auto length_value = line_length(axis);
    if (length_value <= 1.0e-12) {
        return {};
    }
    const auto direction = Point2{.x = (axis.end.x - axis.start.x) / length_value, .y = (axis.end.y - axis.start.y) / length_value};
    const auto normal = Point2{.x = -direction.y * (thickness_meters / 2.0), .y = direction.x * (thickness_meters / 2.0)};
    return {
        Point2{.x = axis.start.x + normal.x, .y = axis.start.y + normal.y},
        Point2{.x = axis.end.x + normal.x, .y = axis.end.y + normal.y},
        Point2{.x = axis.end.x - normal.x, .y = axis.end.y - normal.y},
        Point2{.x = axis.start.x - normal.x, .y = axis.start.y - normal.y},
    };
}

// Declared here because the spatial index is built before the scene
// serialization helpers below. Curved walls must use their authored arc path
// for picking; the endpoint chord is only a compatibility axis and does not
// cover the visible wall body.
std::vector<Point2> wall_centerline_points(const tbe::core::WallData& wall);

std::vector<Point2> curved_wall_body_polygon(const tbe::core::WallData& wall) {
    const auto centerline = wall_centerline_points(wall);
    if (centerline.size() < 2 || wall.thickness_meters <= 1.0e-12) {
        return wall_body_polygon(wall.axis, wall.thickness_meters);
    }

    const auto half_thickness = wall.thickness_meters * 0.5;
    std::vector<Point2> outside;
    std::vector<Point2> inside;
    outside.reserve(centerline.size());
    inside.reserve(centerline.size());
    for (std::size_t index = 0; index < centerline.size(); ++index) {
        const auto previous = index == 0 ? centerline[index] : centerline[index - 1];
        const auto next = index + 1 == centerline.size() ? centerline[index] : centerline[index + 1];
        const auto dx = next.x - previous.x;
        const auto dy = next.y - previous.y;
        const auto tangent_length = std::hypot(dx, dy);
        if (tangent_length <= 1.0e-12) {
            continue;
        }
        const auto normal = Point2{
            .x = -dy / tangent_length * half_thickness,
            .y = dx / tangent_length * half_thickness,
        };
        outside.push_back(Point2{
            .x = centerline[index].x + normal.x,
            .y = centerline[index].y + normal.y,
        });
        inside.push_back(Point2{
            .x = centerline[index].x - normal.x,
            .y = centerline[index].y - normal.y,
        });
    }
    if (outside.size() < 2 || inside.size() != outside.size()) {
        return wall_body_polygon(wall.axis, wall.thickness_meters);
    }

    std::vector<Point2> polygon;
    polygon.reserve(outside.size() + inside.size());
    polygon.insert(polygon.end(), outside.begin(), outside.end());
    polygon.insert(polygon.end(), inside.rbegin(), inside.rend());
    return polygon;
}

// Stairs are one semantic element even when their path has several flights.
// The spatial index still needs one conservative plan footprint so every
// flight remains selectable (the old straight-run-only envelope covered only
// the first direction and made L/U stairs appear unselectable in 2D).
std::vector<Point2> stair_plan_polygon(const tbe::core::StairData& stair) {
    std::vector<Point2> footprint_points;
    const auto append_segment = [&](Point2 start, Point2 end) {
        const auto segment = wall_body_polygon(
            Line2{.start = start, .end = end},
            stair.width_meters);
        footprint_points.insert(
            footprint_points.end(),
            segment.begin(),
            segment.end());
    };

    if (stair.path_points.size() >= 2) {
        for (std::size_t index = 1; index < stair.path_points.size(); ++index) {
            append_segment(stair.path_points[index - 1], stair.path_points[index]);
        }
    } else {
        const auto direction_length = std::hypot(stair.direction.x, stair.direction.y);
        if (direction_length > 1.0e-12) {
            const auto unit = Point2{
                .x = stair.direction.x / direction_length,
                .y = stair.direction.y / direction_length,
            };
            append_segment(
                stair.start,
                Point2{
                    .x = stair.start.x + unit.x * stair.total_run_meters,
                    .y = stair.start.y + unit.y * stair.total_run_meters,
                });
        }
    }

    // Include each intermediate landing in the conservative envelope.  A
    // landing follows the next flight direction, matching the mesh builder.
    if (stair.path_points.size() >= 3 && stair.landing_depth_meters > 0.0) {
        for (std::size_t index = 1; index + 1 < stair.path_points.size(); ++index) {
            const auto landing = stair.path_points[index];
            const auto next = stair.path_points[index + 1];
            const auto dx = next.x - landing.x;
            const auto dy = next.y - landing.y;
            const auto length_value = std::hypot(dx, dy);
            if (length_value <= 1.0e-12) {
                continue;
            }
            const auto unit = Point2{.x = dx / length_value, .y = dy / length_value};
            const auto half_width = stair.width_meters / 2.0;
            const auto half_depth = std::max(stair.landing_depth_meters, stair.width_meters) / 2.0;
            const auto normal = Point2{.x = -unit.y, .y = unit.x};
            for (const auto sign : {-1.0, 1.0}) {
                const auto side = Point2{.x = normal.x * half_width * sign, .y = normal.y * half_width * sign};
                const auto along = Point2{.x = unit.x * half_depth, .y = unit.y * half_depth};
                footprint_points.push_back(Point2{.x = landing.x + side.x - along.x, .y = landing.y + side.y - along.y});
                footprint_points.push_back(Point2{.x = landing.x + side.x + along.x, .y = landing.y + side.y + along.y});
            }
        }
    }

    if (footprint_points.empty()) {
        return {};
    }
    const auto bounds = bounds_from_points(footprint_points);
    return {
        Point2{.x = bounds.min_x, .y = bounds.min_y},
        Point2{.x = bounds.max_x, .y = bounds.min_y},
        Point2{.x = bounds.max_x, .y = bounds.max_y},
        Point2{.x = bounds.min_x, .y = bounds.max_y},
    };
}

int hit_priority(HitKind kind) {
    switch (kind) {
    case HitKind::Opening: return 10;
    case HitKind::Column: return 15;
    case HitKind::Stair: return 16;
    case HitKind::WallBody: return 20;
    case HitKind::Beam: return 22;
    case HitKind::WallAxis: return 30;
    case HitKind::FloorSystem: return 40;
    case HitKind::CeilingSystem: return 41;
    case HitKind::Slab: return 42;
    case HitKind::Roof: return 45;
    case HitKind::RoomInterior: return 100;
    case HitKind::None: return 1000;
    }
    return 1000;
}

int snap_priority(SnapType type) {
    switch (type) {
    case SnapType::Endpoint: return 10;
    case SnapType::WallIntersection: return 11;
    case SnapType::RoomCorner: return 12;
    case SnapType::Midpoint: return 20;
    case SnapType::OrthogonalProjection: return 30;
    case SnapType::WallAxis: return 35;
    case SnapType::Grid: return 50;
    case SnapType::None: return 1000;
    }
    return 1000;
}

ApiStatus status_from_exception(const std::exception& error) {
    if (dynamic_cast<const std::invalid_argument*>(&error) != nullptr) {
        return ApiStatus::InvalidArgument;
    }
    return ApiStatus::InternalError;
}

ElementIdDTO to_id(ElementId id) {
    return ElementIdDTO{.value = id};
}

Vec2 to_vec2(Point2 point) {
    return Vec2{.x = point.x, .y = point.y};
}

std::vector<Vec2> to_vec2_list(const std::vector<Point2>& points) {
    std::vector<Vec2> values;
    values.reserve(points.size());
    for (const auto& point : points) {
        values.push_back(to_vec2(point));
    }
    return values;
}

Vec3 to_vec3(Point3 point) {
    return Vec3{.x = point.x, .y = point.y, .z = point.z};
}

AABB3D make_bounds3d(const std::vector<Vec3>& positions) {
    AABB3D bounds{};
    if (positions.empty()) {
        return bounds;
    }
    bounds.min = bounds.max = positions.front();
    for (const auto& point : positions) {
        bounds.min.x = std::min(bounds.min.x, point.x);
        bounds.min.y = std::min(bounds.min.y, point.y);
        bounds.min.z = std::min(bounds.min.z, point.z);
        bounds.max.x = std::max(bounds.max.x, point.x);
        bounds.max.y = std::max(bounds.max.y, point.y);
        bounds.max.z = std::max(bounds.max.z, point.z);
    }
    return bounds;
}

bool is_finite_vec3(Vec3 point) {
    return std::isfinite(point.x) && std::isfinite(point.y) && std::isfinite(point.z);
}

double safe_value(double value) {
    return std::isfinite(value) ? value : 0.0;
}

std::string escape_json(std::string_view value) {
    std::string escaped;
    escaped.reserve(value.size());
    for (const auto character : value) {
        switch (character) {
        case '\\': escaped += "\\\\"; break;
        case '"': escaped += "\\\""; break;
        case '\b': escaped += "\\b"; break;
        case '\f': escaped += "\\f"; break;
        case '\n': escaped += "\\n"; break;
        case '\r': escaped += "\\r"; break;
        case '\t': escaped += "\\t"; break;
        default:
            if (static_cast<unsigned char>(character) < 0x20) {
                escaped += "\\u00";
                const auto value_byte = static_cast<unsigned char>(character);
                const char* digits = "0123456789abcdef";
                escaped.push_back(digits[(value_byte >> 4) & 0x0f]);
                escaped.push_back(digits[value_byte & 0x0f]);
            } else {
                escaped.push_back(character);
            }
            break;
        }
    }
    return escaped;
}

std::string api_kind_name(ApiElementKind kind) {
    switch (kind) {
    case ApiElementKind::Level: return "Level";
    case ApiElementKind::Wall: return "Wall";
    case ApiElementKind::Door: return "Door";
    case ApiElementKind::Window: return "Window";
    case ApiElementKind::Room: return "Room";
    case ApiElementKind::Slab: return "Slab";
    case ApiElementKind::FloorSystem: return "FloorSystem";
    case ApiElementKind::CeilingSystem: return "CeilingSystem";
    case ApiElementKind::Roof: return "Roof";
    case ApiElementKind::Column: return "Column";
    case ApiElementKind::Beam: return "Beam";
    case ApiElementKind::Stair: return "Stair";
    case ApiElementKind::Proxy: return "Proxy";
    case ApiElementKind::Unknown: return "Unknown";
    }
    return "Unknown";
}

std::string material_category_name(ApiElementKind kind) {
    switch (kind) {
    case ApiElementKind::Window: return "glass";
    case ApiElementKind::Door: return "wood";
    case ApiElementKind::Wall:
    case ApiElementKind::Slab:
    case ApiElementKind::FloorSystem:
    case ApiElementKind::CeilingSystem:
    case ApiElementKind::Roof:
    case ApiElementKind::Column:
    case ApiElementKind::Beam:
    case ApiElementKind::Stair:
    case ApiElementKind::Proxy:
        return "structural";
    case ApiElementKind::Level:
    case ApiElementKind::Room:
    case ApiElementKind::Unknown:
        return "generic";
    }
    return "generic";
}

std::string floor_surface_key(
    const Document& document,
    const tbe::core::LayeredAssemblyData* assembly,
    ElementId fallback_material_id = 0
) {
    std::string searchable;
    if (assembly != nullptr) {
        searchable += assembly->name;
        for (const auto& layer : assembly->layers) {
            if (const auto* material = document.get_material(layer.material_id); material != nullptr) {
                searchable += ' ';
                searchable += material->name;
            }
        }
    } else if (fallback_material_id != 0) {
        if (const auto* material = document.get_material(fallback_material_id); material != nullptr) {
            searchable = material->name;
        }
    }
    std::transform(searchable.begin(), searchable.end(), searchable.begin(), [](unsigned char character) {
        return static_cast<char>(std::tolower(character));
    });
    if (searchable.find("grass") != std::string::npos ||
        searchable.find("lawn") != std::string::npos ||
        searchable.find("landscape") != std::string::npos) {
        return "grass";
    }
    if (searchable.find("paving") != std::string::npos ||
        searchable.find("walkway") != std::string::npos ||
        searchable.find("sidewalk") != std::string::npos ||
        searchable.find("paver") != std::string::npos) {
        return "paving";
    }
    if (searchable.find("asphalt") != std::string::npos ||
        searchable.find("bitumen") != std::string::npos) {
        return "asphalt";
    }
    if (searchable.find("wood") != std::string::npos ||
        searchable.find("timber") != std::string::npos ||
        searchable.find("laminate") != std::string::npos ||
        searchable.find("parquet") != std::string::npos) {
        return "wood";
    }
    if (searchable.find("concrete") != std::string::npos ||
        searchable.find("cement") != std::string::npos ||
        searchable.find("screed") != std::string::npos) {
        return "concrete";
    }
    return "generic";
}

std::vector<Vec3> mesh_positions(const tbe::core::MeshBuffer& mesh) {
    std::vector<Vec3> positions;
    positions.reserve(mesh.vertices.size());
    for (const auto& vertex : mesh.vertices) {
        positions.push_back(to_vec3(vertex));
    }
    return positions;
}

enum class RenderSceneDetail {
    Interactive,
    Exact,
};

// The primary stage is intentionally architectural: it contains the objects
// needed to frame and navigate a project immediately. Secondary coordination
// objects are requested by the normal scene query after the first frame is
// already visible. The source Document is never changed by this filter.
enum class RenderSceneStage {
    Primary,
    Openings,
    Full,
};

bool render_scene_stage_includes_kind(RenderSceneStage stage, ApiElementKind kind) {
    if (stage == RenderSceneStage::Full) return true;
    if (kind == ApiElementKind::Wall ||
        kind == ApiElementKind::Slab ||
        kind == ApiElementKind::FloorSystem ||
        kind == ApiElementKind::CeilingSystem ||
        kind == ApiElementKind::Roof ||
        kind == ApiElementKind::Column ||
        kind == ApiElementKind::Beam ||
        kind == ApiElementKind::Door ||
        kind == ApiElementKind::Window) {
        return true;
    }
    if (stage == RenderSceneStage::Openings &&
        (kind == ApiElementKind::Door || kind == ApiElementKind::Window)) {
        return true;
    }
    return false;
}

bool has_exact_ifc_geometry(const Element& element) {
    const auto found = element.metadata().find("ifc_exact_geometry");
    return found != element.metadata().end() && found->second.value == "true";
}

std::string_view ifc_entity_type(const Element& element) {
    const auto found = element.metadata().find("ifc_entity");
    return found == element.metadata().end() ? std::string_view{} : found->second.value;
}

bool is_small_ifc_detail_proxy(const Element& element) {
    if (!element.proxy() || !has_exact_ifc_geometry(element)) return false;

    const auto type = ifc_entity_type(element);
    // These categories are useful for coordination and selection, but their
    // dense source meshes should not determine the architectural viewport
    // budget. The exact meshes remain in the document JSON and IFC export.
    if (type == "IFCFURNISHINGELEMENT" || type == "IFCFURNITURE" ||
        type == "IFCRAILING" || type == "IFCFASTENER" ||
        type == "IFCMECHANICALFASTENER" || type == "IFCDISCRETEACCESSORY" ||
        type == "IFCELECTRICAPPLIANCE" || type == "IFCFLOWSEGMENT" ||
        type == "IFCFLOWFITTING" || type == "IFCFLOWTERMINAL" ||
        type == "IFCOPENINGELEMENT" ||
        type == "IFCFLOWCONTROLLER" || type == "IFCFLOWMOVINGDEVICE" ||
        type == "IFCFLOWSTORAGEDEVICE" || type == "IFCFLOWTREATMENTDEVICE" ||
        type == "IFCFLOWINSTRUMENT" || type == "IFCDISTRIBUTIONELEMENT" ||
        type == "IFCDISTRIBUTIONFLOWELEMENT" || type == "IFCDISTRIBUTIONCONTROLELEMENT" ||
        type == "IFCENERGYCONVERSIONDEVICE" || type == "IFCMOTORCONNECTION" ||
        type == "IFCLIGHTFIXTURE" || type == "IFCSENSOR" ||
        type == "IFCSANITARYTERMINAL" || type == "IFCSPACEHEATER" ||
        type == "IFCUNITARYEQUIPMENT" || type == "IFCVEHICLE") {
        return true;
    }

    // Generic proxies are ambiguous. Only small ones are treated as detail;
    // large structural/architectural proxies stay exact by default.
    if (type != "IFCBUILDINGELEMENTPROXY") return false;
    const auto* proxy = element.proxy();
    const auto largest_dimension = std::max({
        proxy->width_meters,
        proxy->depth_meters,
        proxy->height_meters,
    });
    return largest_dimension > 0.0 && largest_dimension <= 2.5;
}

bool is_runtime_hidden_ifc_proxy(const Element& element, RenderSceneDetail detail) {
    // IFCOPENINGELEMENT describes a void/cutter, not a visible architectural
    // object. IFC spatial containers are likewise coordination metadata: some
    // exporters attach a site/building envelope to them, and drawing that
    // envelope in the interactive viewport produces a giant box around the
    // actual building. Keep all of them in the exact document/IFC round trip,
    // but do not turn their container bounds into viewport geometry.
    if (detail != RenderSceneDetail::Interactive || element.proxy() == nullptr) return false;
    const auto type = ifc_entity_type(element);
    return type == "IFCOPENINGELEMENT" ||
        type == "IFCPROJECT" ||
        type == "IFCSITE" ||
        type == "IFCBUILDING";
}

RenderSceneMeshDTO mesh_dto_from_mesh_buffer(
    const tbe::core::MeshBuffer& mesh,
    double z_offset = 0.0,
    std::size_t triangle_budget = 0
) {
    RenderSceneMeshDTO dto;
    const auto triangle_count = mesh.indices.size() / 3;
    if (triangle_budget == 0 || triangle_count <= triangle_budget) {
        dto.positions = mesh_positions(mesh);
        if (z_offset != 0.0) {
            for (auto& point : dto.positions) {
                point.z += z_offset;
            }
        }
        dto.indices = mesh.indices;
        dto.triangle_material_ids = mesh.triangle_material_ids;
        return dto;
    }

    // Runtime LOD is deliberately deterministic and preserves the six
    // coordinate extremes before uniform sampling. This keeps the object's
    // culling/fit envelope stable while dropping dense IFC tessellation. The
    // source MeshBuffer is never modified, so project save/export remains exact.
    std::array<std::size_t, 6> extreme_vertices{};
    std::array<double, 6> extreme_values{
        std::numeric_limits<double>::max(),
        std::numeric_limits<double>::lowest(),
        std::numeric_limits<double>::max(),
        std::numeric_limits<double>::lowest(),
        std::numeric_limits<double>::max(),
        std::numeric_limits<double>::lowest(),
    };
    for (std::size_t vertex_index = 0; vertex_index < mesh.vertices.size(); ++vertex_index) {
        const auto& vertex = mesh.vertices[vertex_index];
        const std::array<double, 6> values{
            vertex.x, vertex.x, vertex.y, vertex.y, vertex.z, vertex.z,
        };
        for (std::size_t axis = 0; axis < values.size(); ++axis) {
            const bool lower = axis % 2 == 0;
            if ((lower && values[axis] < extreme_values[axis]) ||
                (!lower && values[axis] > extreme_values[axis])) {
                extreme_values[axis] = values[axis];
                extreme_vertices[axis] = vertex_index;
            }
        }
    }

    std::vector<bool> selected_triangles(triangle_count, false);
    const auto select_triangle = [&](std::size_t triangle_index) {
        if (triangle_index < selected_triangles.size()) selected_triangles[triangle_index] = true;
    };
    for (const auto extreme_vertex : extreme_vertices) {
        for (std::size_t triangle_index = 0; triangle_index < triangle_count; ++triangle_index) {
            const auto offset = triangle_index * 3;
            if (mesh.indices[offset] == extreme_vertex ||
                mesh.indices[offset + 1] == extreme_vertex ||
                mesh.indices[offset + 2] == extreme_vertex) {
                select_triangle(triangle_index);
                break;
            }
        }
    }
    const auto stride = std::max<std::size_t>(1, (triangle_count + triangle_budget - 1) / triangle_budget);
    for (std::size_t triangle_index = 0; triangle_index < triangle_count; triangle_index += stride) {
        select_triangle(triangle_index);
    }
    select_triangle(triangle_count - 1);

    const auto invalid_index = std::numeric_limits<std::uint32_t>::max();
    std::vector<std::uint32_t> remap(mesh.vertices.size(), invalid_index);
    const auto append_vertex = [&](std::uint32_t source_index) {
        if (source_index >= mesh.vertices.size()) return invalid_index;
        auto& mapped = remap[source_index];
        if (mapped == invalid_index) {
            mapped = static_cast<std::uint32_t>(dto.positions.size());
            auto point = to_vec3(mesh.vertices[source_index]);
            point.z += z_offset;
            dto.positions.push_back(point);
        }
        return mapped;
    };
    for (std::size_t triangle_index = 0; triangle_index < triangle_count; ++triangle_index) {
        if (!selected_triangles[triangle_index]) continue;
        const auto offset = triangle_index * 3;
        const auto first = append_vertex(mesh.indices[offset]);
        const auto second = append_vertex(mesh.indices[offset + 1]);
        const auto third = append_vertex(mesh.indices[offset + 2]);
        if (first == invalid_index || second == invalid_index || third == invalid_index) continue;
        dto.indices.insert(dto.indices.end(), {first, second, third});
        if (triangle_index < mesh.triangle_material_ids.size()) {
            dto.triangle_material_ids.push_back(mesh.triangle_material_ids[triangle_index]);
        }
    }
    return dto;
}

std::size_t interactive_triangle_budget(
    const Element& element,
    const tbe::core::MeshBuffer& mesh,
    RenderSceneDetail detail
) {
    constexpr std::size_t kDetailTriangleBudget = 128;
    if (detail == RenderSceneDetail::Exact || !is_small_ifc_detail_proxy(element)) return 0;
    const auto budget = kDetailTriangleBudget;
    return mesh.indices.size() / 3 > budget
        ? budget
        : 0;
}

RenderSceneMeshDTO make_flat_polygon_mesh(const std::vector<tbe::core::Point2>& polygon, double z, double thickness = 0.02) {
    RenderSceneMeshDTO dto;
    if (polygon.size() < 3) {
        return dto;
    }
    dto.positions.reserve(polygon.size() * 2);
    for (const auto& point : polygon) {
        dto.positions.push_back(Vec3{.x = point.x, .y = point.y, .z = z});
    }
    for (const auto& point : polygon) {
        dto.positions.push_back(Vec3{.x = point.x, .y = point.y, .z = z + thickness});
    }
    const auto top_triangles = tbe::core::triangulate_simple_polygon(polygon);
    for (std::size_t index = 0; index + 2 < top_triangles.size(); index += 3) {
        const auto first = top_triangles[index];
        const auto second = top_triangles[index + 1];
        const auto third = top_triangles[index + 2];
        dto.indices.push_back(first);
        dto.indices.push_back(second);
        dto.indices.push_back(third);
        dto.indices.push_back(static_cast<std::uint32_t>(polygon.size() + third));
        dto.indices.push_back(static_cast<std::uint32_t>(polygon.size() + second));
        dto.indices.push_back(static_cast<std::uint32_t>(polygon.size() + first));
    }
    return dto;
}

RenderSceneMeshDTO make_opening_mesh(
    const tbe::core::WallData& wall,
    const tbe::core::HostedOpening& opening,
    double z_offset = 0.0,
    std::vector<RenderSceneFeatureEdgeDTO>* out_edges = nullptr,
    RenderSceneMeshDTO* out_glass_mesh = nullptr,
    std::vector<RenderSceneFeatureEdgeDTO>* out_glass_edges = nullptr
) {
    RenderSceneMeshDTO dto;
    const auto& axis = wall.axis;
    const auto dx = axis.end.x - axis.start.x;
    const auto dy = axis.end.y - axis.start.y;
    const auto length = wall.arc.has_value()
        ? std::abs(wall.arc->radius_meters * wall.arc->sweep_radians)
        : std::sqrt((dx * dx) + (dy * dy));
    const auto wall_thickness = wall.thickness_meters;
    if (!std::isfinite(length) || length <= 1.0e-9 ||
        !std::isfinite(opening.offset_meters) ||
        !std::isfinite(opening.width_meters) ||
        !std::isfinite(opening.height_meters) ||
        !std::isfinite(opening.sill_height_meters) ||
        !std::isfinite(opening.vertical_offset_meters) ||
        !std::isfinite(wall_thickness) ||
        opening.width_meters <= 0.0 || opening.height_meters <= 0.0 || wall_thickness <= 0.0) {
        return dto;
    }
    double ux = dx / length;
    double uy = dy / length;
    double center_x = axis.start.x + (ux * opening.offset_meters);
    double center_y = axis.start.y + (uy * opening.offset_meters);
    if (wall.arc.has_value()) {
        const auto& arc = *wall.arc;
        const auto fraction = std::clamp(opening.offset_meters / length, 0.0, 1.0);
        const auto angle = arc.start_angle_radians + (arc.sweep_radians * fraction);
        center_x = arc.center.x + (std::cos(angle) * arc.radius_meters);
        center_y = arc.center.y + (std::sin(angle) * arc.radius_meters);
        const auto direction = arc.sweep_radians >= 0.0 ? 1.0 : -1.0;
        ux = -std::sin(angle) * direction;
        uy = std::cos(angle) * direction;
    }
    const auto nx = -uy;
    const auto ny = ux;
    const auto sill = safe_value(opening.sill_height_meters);
    const auto width = opening.width_meters;
    const auto height = opening.height_meters;
    const auto half_width = width / 2.0;
    // vertical_offset_meters is relative to the host wall base. z_offset is
    // that wall base's world elevation, so both are required here.
    const auto bottom = opening.vertical_offset_meters + sill + z_offset;
    const auto top = opening.vertical_offset_meters + sill + height + z_offset;

    auto pt = [&](double u, double n, double z) -> Vec3 {
        return Vec3{
            .x = center_x + (ux * u) + (nx * n),
            .y = center_y + (uy * u) + (ny * n),
            .z = z,
        };
    };

    auto add_edge = [&](Vec3 start, Vec3 end) {
        if (!out_edges) return;
        out_edges->push_back(RenderSceneFeatureEdgeDTO{
            .start = start,
            .end = end,
            .role = RenderSceneFeatureEdgeRole::OpeningContour,
        });
    };

    auto add_rect = [&](double u_min, double u_max, double n, double z_min, double z_max) {
        if (!out_edges || u_min >= u_max || z_min >= z_max) return;
        const auto p0 = pt(u_min, n, z_min);
        const auto p1 = pt(u_max, n, z_min);
        const auto p2 = pt(u_max, n, z_max);
        const auto p3 = pt(u_min, n, z_max);
        add_edge(p0, p1);
        add_edge(p1, p2);
        add_edge(p2, p3);
        add_edge(p3, p0);
    };

    auto append_box_to = [&](RenderSceneMeshDTO& target, double u_min, double u_max, double n_min, double n_max, double z_min, double z_max) {
        if (u_min >= u_max || n_min >= n_max || z_min >= z_max) return;
        const auto base_idx = static_cast<std::uint32_t>(target.positions.size());
        target.positions.push_back(Vec3{.x = center_x + (ux * u_min) + (nx * n_min), .y = center_y + (uy * u_min) + (ny * n_min), .z = z_min});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_max) + (nx * n_min), .y = center_y + (uy * u_max) + (ny * n_min), .z = z_min});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_max) + (nx * n_max), .y = center_y + (uy * u_max) + (ny * n_max), .z = z_min});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_min) + (nx * n_max), .y = center_y + (uy * u_min) + (ny * n_max), .z = z_min});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_min) + (nx * n_min), .y = center_y + (uy * u_min) + (ny * n_min), .z = z_max});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_max) + (nx * n_min), .y = center_y + (uy * u_max) + (ny * n_min), .z = z_max});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_max) + (nx * n_max), .y = center_y + (uy * u_max) + (ny * n_max), .z = z_max});
        target.positions.push_back(Vec3{.x = center_x + (ux * u_min) + (nx * n_max), .y = center_y + (uy * u_min) + (ny * n_max), .z = z_max});

        const std::uint32_t box_indices[] = {
            base_idx + 0, base_idx + 1, base_idx + 2, base_idx + 0, base_idx + 2, base_idx + 3,
            base_idx + 4, base_idx + 6, base_idx + 5, base_idx + 4, base_idx + 7, base_idx + 6,
            base_idx + 0, base_idx + 4, base_idx + 5, base_idx + 0, base_idx + 5, base_idx + 1,
            base_idx + 1, base_idx + 5, base_idx + 6, base_idx + 1, base_idx + 6, base_idx + 2,
            base_idx + 2, base_idx + 6, base_idx + 7, base_idx + 2, base_idx + 7, base_idx + 3,
            base_idx + 3, base_idx + 7, base_idx + 4, base_idx + 3, base_idx + 4, base_idx + 0,
        };
        target.indices.insert(target.indices.end(), std::begin(box_indices), std::end(box_indices));
    };

    auto add_rect_to = [&](std::vector<RenderSceneFeatureEdgeDTO>& target_edges, double u_min, double u_max, double n, double z_min, double z_max) {
        if (u_min >= u_max || z_min >= z_max) return;
        const auto p0 = pt(u_min, n, z_min);
        const auto p1 = pt(u_max, n, z_min);
        const auto p2 = pt(u_max, n, z_max);
        const auto p3 = pt(u_min, n, z_max);
        target_edges.push_back(RenderSceneFeatureEdgeDTO{.start = p0, .end = p1, .role = RenderSceneFeatureEdgeRole::OpeningContour});
        target_edges.push_back(RenderSceneFeatureEdgeDTO{.start = p1, .end = p2, .role = RenderSceneFeatureEdgeRole::OpeningContour});
        target_edges.push_back(RenderSceneFeatureEdgeDTO{.start = p2, .end = p3, .role = RenderSceneFeatureEdgeRole::OpeningContour});
        target_edges.push_back(RenderSceneFeatureEdgeDTO{.start = p3, .end = p0, .role = RenderSceneFeatureEdgeRole::OpeningContour});
    };

    auto append_box = [&](double u_min, double u_max, double n_min, double n_max, double z_min, double z_max) {
        append_box_to(dto, u_min, u_max, n_min, n_max, z_min, z_max);
    };

    if (width < 0.25 || height < 0.25) {
        // Fallback for extremely small openings: single envelope box
        constexpr auto through_wall_clearance_meters = 0.02;
        const auto panel_thickness = std::max(0.05, wall_thickness + (through_wall_clearance_meters * 2.0));
        const auto half_thickness = panel_thickness / 2.0;
        append_box(-half_width, half_width, -half_thickness, half_thickness, bottom, top);
        return dto;
    }

    if (opening.kind == tbe::core::OpeningKind::Window) {
        // Master frame dimensions
        const auto frame_w = std::clamp(width * 0.055, 0.045, 0.065);
        const auto frame_d = std::clamp(wall_thickness * 0.45, 0.065, 0.090);
        const auto half_fd = frame_d / 2.0;

        // 1. Outer Master Frame (Asosiy korobka rom)
        append_box(-half_width, -half_width + frame_w, -half_fd, half_fd, bottom, top);
        append_box(half_width - frame_w, half_width, -half_fd, half_fd, bottom, top);
        append_box(-half_width + frame_w, half_width - frame_w, -half_fd, half_fd, top - frame_w, top);
        append_box(-half_width + frame_w, half_width - frame_w, -half_fd, half_fd, bottom, bottom + frame_w);

        // Feature edges: Outer frame perimeter (exterior & interior)
        add_rect(-half_width, half_width, -half_fd, bottom, top);
        add_rect(-half_width, half_width, half_fd, bottom, top);

        // 2. Exterior Drip Sill / Otliv (-n side)
        // Protrudes outwards beyond exterior wall face with a slight overhang
        const auto ext_overhang = 0.025;
        const auto ext_n_outer = -((wall_thickness / 2.0) + 0.035);
        const auto ext_n_inner = -half_fd + 0.005;
        const auto ext_sill_h = frame_w * 0.40;
        append_box(
            -half_width - ext_overhang,
            half_width + ext_overhang,
            ext_n_outer,
            ext_n_inner,
            bottom,
            bottom + ext_sill_h
        );

        // Feature edges: Exterior Drip Sill
        add_edge(pt(-half_width - ext_overhang, ext_n_outer, bottom + ext_sill_h), pt(half_width + ext_overhang, ext_n_outer, bottom + ext_sill_h));
        add_edge(pt(-half_width - ext_overhang, ext_n_outer, bottom), pt(half_width + ext_overhang, ext_n_outer, bottom));
        add_edge(pt(-half_width - ext_overhang, ext_n_inner, bottom + ext_sill_h), pt(-half_width - ext_overhang, ext_n_outer, bottom + ext_sill_h));
        add_edge(pt(half_width + ext_overhang, ext_n_inner, bottom + ext_sill_h), pt(half_width + ext_overhang, ext_n_outer, bottom + ext_sill_h));

        // 3. Interior Window Sill Board / Podokonnik (+n side)
        // Elegant interior sill board, extending 35mm past jambs and 45mm into room
        const auto int_overhang = 0.035;
        const auto int_n_inner = half_fd - 0.005;
        const auto int_n_outer = (wall_thickness / 2.0) + 0.045;
        const auto int_sill_h = frame_w * 0.55;
        append_box(
            -half_width - int_overhang,
            half_width + int_overhang,
            int_n_inner,
            int_n_outer,
            bottom,
            bottom + int_sill_h
        );

        // Feature edges: Interior Sill Board (Podokonnik)
        add_edge(pt(-half_width - int_overhang, int_n_outer, bottom + int_sill_h), pt(half_width + int_overhang, int_n_outer, bottom + int_sill_h));
        add_edge(pt(-half_width - int_overhang, int_n_outer, bottom), pt(half_width + int_overhang, int_n_outer, bottom));
        add_edge(pt(-half_width - int_overhang, int_n_inner, bottom + int_sill_h), pt(-half_width - int_overhang, int_n_outer, bottom + int_sill_h));
        add_edge(pt(half_width + int_overhang, int_n_inner, bottom + int_sill_h), pt(half_width + int_overhang, int_n_outer, bottom + int_sill_h));

        // Inner clear daylight opening
        const auto inner_u_min = -half_width + frame_w;
        const auto inner_u_max = half_width - frame_w;
        const auto inner_z_min = bottom + frame_w;
        const auto inner_z_max = top - frame_w;
        const auto inner_w = inner_u_max - inner_u_min;
        const auto inner_h = inner_z_max - inner_z_min;

        // Daylight perimeter lines
        add_rect(inner_u_min, inner_u_max, -half_fd, inner_z_min, inner_z_max);
        add_rect(inner_u_min, inner_u_max, half_fd, inner_z_min, inner_z_max);

        const auto glass_t = 0.014;
        const auto half_gt = glass_t / 2.0;

        if (inner_w <= 0.1 || inner_h <= 0.1) {
            if (out_glass_mesh != nullptr) {
                append_box_to(*out_glass_mesh, inner_u_min, inner_u_max, -half_gt, half_gt, inner_z_min, inner_z_max);
            } else {
                append_box(inner_u_min, inner_u_max, -half_gt, half_gt, inner_z_min, inner_z_max);
            }
            return dto;
        }

        // Helper lambda to append a casement sash (stvorka) with its 4-sided frame, glass, and optional handle
        auto append_sash = [&](double su_min, double su_max, double sz_min, double sz_max, bool is_operable, bool handle_on_left) {
            const auto sw = su_max - su_min;
            const auto sh = sz_max - sz_min;
            if (sw <= 0.08 || sh <= 0.08) {
                if (out_glass_mesh != nullptr) {
                    append_box_to(*out_glass_mesh, su_min, su_max, -half_gt, half_gt, sz_min, sz_max);
                    if (out_glass_edges != nullptr) {
                        add_rect_to(*out_glass_edges, su_min, su_max, half_fd, sz_min, sz_max);
                    }
                } else {
                    append_box(su_min, su_max, -half_gt, half_gt, sz_min, sz_max);
                    add_rect(su_min, su_max, half_fd, sz_min, sz_max);
                }
                return;
            }

            const auto sash_prof_w = std::min(0.045, sw * 0.22);
            const auto sash_d = is_operable ? (frame_d * 0.72) : (frame_d * 0.55);
            const auto half_sd = sash_d / 2.0;
            const auto sn_min = is_operable ? (-half_sd - 0.004) : -half_sd;
            const auto sn_max = is_operable ? (half_sd + 0.007) : half_sd;

            // 4 sash frame profile bars (Left, Right, Top, Bottom)
            append_box(su_min, su_min + sash_prof_w, sn_min, sn_max, sz_min, sz_max);
            append_box(su_max - sash_prof_w, su_max, sn_min, sn_max, sz_min, sz_max);
            append_box(su_min + sash_prof_w, su_max - sash_prof_w, sn_min, sn_max, sz_max - sash_prof_w, sz_max);
            append_box(su_min + sash_prof_w, su_max - sash_prof_w, sn_min, sn_max, sz_min, sz_min + sash_prof_w);

            // Feature edges: Sash frame outer perimeter
            add_rect(su_min, su_max, sn_max, sz_min, sz_max);
            add_rect(su_min, su_max, sn_min, sz_min, sz_max);

            // Glazing bead & double-glazed glass unit
            const auto g_u_min = su_min + sash_prof_w;
            const auto g_u_max = su_max - sash_prof_w;
            const auto g_z_min = sz_min + sash_prof_w;
            const auto g_z_max = sz_max - sash_prof_w;
            if (g_u_max > g_u_min && g_z_max > g_z_min) {
                // Double-glazed glass unit
                if (out_glass_mesh != nullptr) {
                    append_box_to(*out_glass_mesh, g_u_min, g_u_max, -half_gt, half_gt, g_z_min, g_z_max);
                    if (out_glass_edges != nullptr) {
                        add_rect_to(*out_glass_edges, g_u_min, g_u_max, sn_max, g_z_min, g_z_max);
                        add_rect_to(*out_glass_edges, g_u_min, g_u_max, sn_min, g_z_min, g_z_max);
                    }
                } else {
                    append_box(g_u_min, g_u_max, -half_gt, half_gt, g_z_min, g_z_max);
                    add_rect(g_u_min, g_u_max, sn_max, g_z_min, g_z_max);
                    add_rect(g_u_min, g_u_max, sn_min, g_z_min, g_z_max);
                }

                // Subtle glazing bead (shtapik) profile around the pane
                const auto bead_w = 0.008;
                if ((g_u_max - g_u_min) > (bead_w * 3.0) && (g_z_max - g_z_min) > (bead_w * 3.0)) {
                    append_box(g_u_min, g_u_min + bead_w, sn_min, sn_max, g_z_min, g_z_max);
                    append_box(g_u_max - bead_w, g_u_max, sn_min, sn_max, g_z_min, g_z_max);
                    append_box(g_u_min + bead_w, g_u_max - bead_w, sn_min, sn_max, g_z_max - bead_w, g_z_max);
                    append_box(g_u_min + bead_w, g_u_max - bead_w, sn_min, sn_max, g_z_min, g_z_min + bead_w);
                }
            }

            // Window handle on operable sash
            if (is_operable) {
                const auto u_h = handle_on_left
                    ? (su_min + (sash_prof_w / 2.0))
                    : (su_max - (sash_prof_w / 2.0));
                const auto z_h = sz_min + (sh * 0.44);

                // Handle rosette / base plate (interior +n face)
                append_box(u_h - 0.013, u_h + 0.013, sn_max, sn_max + 0.009, z_h - 0.035, z_h + 0.035);
                add_rect(u_h - 0.013, u_h + 0.013, sn_max + 0.009, z_h - 0.035, z_h + 0.035);

                // Handle neck / stem
                append_box(u_h - 0.007, u_h + 0.007, sn_max + 0.009, sn_max + 0.026, z_h - 0.008, z_h + 0.008);

                // Ergonomic downward lever handle
                append_box(u_h - 0.008, u_h + 0.008, sn_max + 0.022, sn_max + 0.033, z_h - 0.080, z_h + 0.008);
                add_edge(pt(u_h, sn_max + 0.033, z_h), pt(u_h, sn_max + 0.033, z_h - 0.075));
            }
        };

        if (width >= 1.70 && inner_w > 0.9) {
            // 3-bay panoramic window (Fixed Left, Operable Center, Fixed Right)
            const auto mullion_w = 0.038;
            const auto bay_w = (inner_w - (mullion_w * 2.0)) / 3.0;

            const auto u1 = inner_u_min + bay_w;
            const auto u2 = u1 + mullion_w;
            const auto u3 = u2 + bay_w;
            const auto u4 = u3 + mullion_w;

            // Mullion 1 & Mullion 2
            append_box(u1, u2, -half_fd, half_fd, inner_z_min, inner_z_max);
            append_box(u3, u4, -half_fd, half_fd, inner_z_min, inner_z_max);

            // Mullion feature edges
            add_edge(pt(u1, half_fd, inner_z_min), pt(u1, half_fd, inner_z_max));
            add_edge(pt(u2, half_fd, inner_z_min), pt(u2, half_fd, inner_z_max));
            add_edge(pt(u3, half_fd, inner_z_min), pt(u3, half_fd, inner_z_max));
            add_edge(pt(u4, half_fd, inner_z_min), pt(u4, half_fd, inner_z_max));
            add_edge(pt(u1, -half_fd, inner_z_min), pt(u1, -half_fd, inner_z_max));
            add_edge(pt(u2, -half_fd, inner_z_min), pt(u2, -half_fd, inner_z_max));
            add_edge(pt(u3, -half_fd, inner_z_min), pt(u3, -half_fd, inner_z_max));
            add_edge(pt(u4, -half_fd, inner_z_min), pt(u4, -half_fd, inner_z_max));

            // Left bay (Fixed sash)
            append_sash(inner_u_min, u1, inner_z_min, inner_z_max, false, false);
            // Center bay (Operable sash with handle)
            append_sash(u2, u3, inner_z_min, inner_z_max, true, true);
            // Right bay (Fixed sash)
            append_sash(u4, inner_u_max, inner_z_min, inner_z_max, false, false);
        } else if (width >= 0.85 && inner_w > 0.4) {
            // 2-bay standard architectural window (Fixed Left, Operable Right with Handle)
            const auto mullion_w = 0.038;
            const auto half_mw = mullion_w / 2.0;

            // Central vertical mullion (impost)
            append_box(-half_mw, half_mw, -half_fd, half_fd, inner_z_min, inner_z_max);

            // Mullion feature edges
            add_edge(pt(-half_mw, half_fd, inner_z_min), pt(-half_mw, half_fd, inner_z_max));
            add_edge(pt(half_mw, half_fd, inner_z_min), pt(half_mw, half_fd, inner_z_max));
            add_edge(pt(-half_mw, -half_fd, inner_z_min), pt(-half_mw, -half_fd, inner_z_max));
            add_edge(pt(half_mw, -half_fd, inner_z_min), pt(half_mw, -half_fd, inner_z_max));

            // Left bay (Fixed sash)
            append_sash(inner_u_min, -half_mw, inner_z_min, inner_z_max, false, false);
            // Right bay (Operable sash with handle on the mullion-side)
            append_sash(half_mw, inner_u_max, inner_z_min, inner_z_max, true, true);
        } else {
            // Single-bay window (Full operable sash with handle on the right)
            append_sash(inner_u_min, inner_u_max, inner_z_min, inner_z_max, true, false);
        }
    } else {
        // Door: 3-sided frame (jambs + head), slim floor threshold, recessed leaf panel, panel accents, and lever handle
        const auto frame_w = std::min(0.06, width * 0.12);
        const auto frame_d = std::clamp(wall_thickness * 0.55, 0.07, 0.14);
        const auto half_fd = frame_d / 2.0;

        // Frame: Left jamb, Right jamb, Top head
        append_box(-half_width, -half_width + frame_w, -half_fd, half_fd, bottom, top);
        append_box(half_width - frame_w, half_width, -half_fd, half_fd, bottom, top);
        append_box(-half_width + frame_w, half_width - frame_w, -half_fd, half_fd, top - frame_w, top);

        // Feature edges: Door frame outer perimeter (front and back)
        add_edge(pt(-half_width, half_fd, bottom), pt(-half_width, half_fd, top));
        add_edge(pt(half_width, half_fd, bottom), pt(half_width, half_fd, top));
        add_edge(pt(-half_width, half_fd, top), pt(half_width, half_fd, top));
        add_edge(pt(-half_width, -half_fd, bottom), pt(-half_width, -half_fd, top));
        add_edge(pt(half_width, -half_fd, bottom), pt(half_width, -half_fd, top));
        add_edge(pt(-half_width, -half_fd, top), pt(half_width, -half_fd, top));

        // Feature edges: Door frame inner jambs
        add_edge(pt(-half_width + frame_w, half_fd, bottom), pt(-half_width + frame_w, half_fd, top - frame_w));
        add_edge(pt(half_width - frame_w, half_fd, bottom), pt(half_width - frame_w, half_fd, top - frame_w));
        add_edge(pt(-half_width + frame_w, half_fd, top - frame_w), pt(half_width - frame_w, half_fd, top - frame_w));
        add_edge(pt(-half_width + frame_w, -half_fd, bottom), pt(-half_width + frame_w, -half_fd, top - frame_w));
        add_edge(pt(half_width - frame_w, -half_fd, bottom), pt(half_width - frame_w, -half_fd, top - frame_w));
        add_edge(pt(-half_width + frame_w, -half_fd, top - frame_w), pt(half_width - frame_w, -half_fd, top - frame_w));

        // Low threshold along the floor
        const auto threshold_h = 0.015;
        append_box(-half_width + frame_w, half_width - frame_w, -half_fd, half_fd, bottom, bottom + threshold_h);

        // Main door leaf (panel)
        const auto reveal = 0.005;
        const auto leaf_u_min = -half_width + frame_w + reveal;
        const auto leaf_u_max = half_width - frame_w - reveal;
        const auto leaf_z_min = bottom + threshold_h;
        const auto leaf_z_max = top - frame_w - reveal;
        const auto leaf_t = 0.042;
        const auto half_lt = leaf_t / 2.0;
        append_box(leaf_u_min, leaf_u_max, -half_lt, half_lt, leaf_z_min, leaf_z_max);

        // Feature edges: Door leaf perimeter (front & back)
        add_rect(leaf_u_min, leaf_u_max, half_lt, leaf_z_min, leaf_z_max);
        add_rect(leaf_u_min, leaf_u_max, -half_lt, leaf_z_min, leaf_z_max);

        // Architectural door panel reliefs (embossed upper and lower panels)
        const auto leaf_w = leaf_u_max - leaf_u_min;
        if (leaf_w > 0.35 && height >= 1.6) {
            const auto panel_margin = std::max(0.06, leaf_w * 0.14);
            const auto pu_min = leaf_u_min + panel_margin;
            const auto pu_max = leaf_u_max - panel_margin;
            const auto mid_z = bottom + (height * 0.44);

            // Lower panel (front and back slight relief)
            append_box(pu_min, pu_max, -half_lt - 0.004, half_lt + 0.004, leaf_z_min + 0.10, mid_z - 0.06);
            add_rect(pu_min, pu_max, half_lt + 0.004, leaf_z_min + 0.10, mid_z - 0.06);
            add_rect(pu_min, pu_max, -half_lt - 0.004, leaf_z_min + 0.10, mid_z - 0.06);

            // Upper panel
            append_box(pu_min, pu_max, -half_lt - 0.004, half_lt + 0.004, mid_z + 0.06, leaf_z_max - 0.10);
            add_rect(pu_min, pu_max, half_lt + 0.004, mid_z + 0.06, leaf_z_max - 0.10);
            add_rect(pu_min, pu_max, -half_lt - 0.004, mid_z + 0.06, leaf_z_max - 0.10);
        }

        // Door handle & escutcheon plate
        const auto z_handle = bottom + std::clamp(height * 0.48, 0.95, 1.05);
        const auto u_latch = half_width - frame_w - 0.07;
        if (u_latch > leaf_u_min + 0.1) {
            // Escutcheon plate
            append_box(u_latch - 0.016, u_latch + 0.016, -half_lt - 0.008, half_lt + 0.008, z_handle - 0.065, z_handle + 0.065);
            add_rect(u_latch - 0.016, u_latch + 0.016, half_lt + 0.008, z_handle - 0.065, z_handle + 0.065);
            add_rect(u_latch - 0.016, u_latch + 0.016, -half_lt - 0.008, z_handle - 0.065, z_handle + 0.065);

            // Front lever handle
            append_box(u_latch - 0.085, u_latch + 0.01, half_lt + 0.008, half_lt + 0.045, z_handle - 0.01, z_handle + 0.012);
            add_edge(pt(u_latch, half_lt + 0.026, z_handle), pt(u_latch - 0.08, half_lt + 0.026, z_handle));

            // Back lever handle
            append_box(u_latch - 0.085, u_latch + 0.01, -half_lt - 0.045, -half_lt - 0.008, z_handle - 0.01, z_handle + 0.012);
            add_edge(pt(u_latch, -half_lt - 0.026, z_handle), pt(u_latch - 0.08, -half_lt - 0.026, z_handle));
        }
    }
    return dto;
}

std::map<ElementId, double> level_elevation_map(const Document& document) {
    std::map<ElementId, double> elevations;
    for (const auto& element : document.elements()) {
        if (const auto* level = element.level(); level != nullptr) {
            elevations[element.id()] = safe_value(level->elevation_meters);
        }
    }
    return elevations;
}

double level_elevation(const std::map<ElementId, double>& levels, ElementId level_id, double fallback = 0.0) {
    const auto found = levels.find(level_id);
    return found == levels.end() ? fallback : found->second;
}

double resolved_wall_base_elevation(const tbe::core::WallData& wall, const std::map<ElementId, double>& levels) {
    const auto level_id = wall.base_level_id != 0 ? wall.base_level_id : wall.level_id;
    return level_elevation(levels, level_id, 0.0) + wall.base_offset_meters;
}

double resolved_wall_height(const tbe::core::WallData& wall, const std::map<ElementId, double>& levels) {
    if (wall.height_mode == tbe::core::WallHeightMode::TopLevel && wall.top_level_id != 0) {
        const auto top = level_elevation(levels, wall.top_level_id, 0.0) + wall.top_offset_meters;
        return std::max(0.01, top - resolved_wall_base_elevation(wall, levels));
    }
    return std::max(0.01, wall.height_meters);
}

RenderSceneObjectDTO make_object_dto(
    ElementId element_id,
    ApiElementKind kind,
    ElementId level_id,
    std::uint64_t revision,
    RenderSceneMeshDTO mesh,
    std::string material_category,
    std::map<std::string, std::string> metadata = {},
    bool selectable = true,
    bool visible_by_default = true
) {
    RenderSceneObjectDTO object;
    object.element_id = to_id(element_id);
    object.kind = kind;
    object.level_id = to_id(level_id);
    object.selectable = selectable;
    object.visible_by_default = visible_by_default;
    object.revision = revision;
    object.mesh = std::move(mesh);
    object.material_category = std::move(material_category);
    object.metadata = std::move(metadata);
    object.bounds = make_bounds3d(object.mesh.positions);
    return object;
}

// Layer assemblies are deliberately sent as compact semantic metadata. The
// viewport can draw a plan cut/pattern from this profile without receiving a
// separate mesh for every layer and without duplicating the profile for each
// triangle.
std::string layer_profile(const std::vector<tbe::core::WallAssemblyLayer>& layers) {
    std::ostringstream profile;
    profile << std::setprecision(12);
    for (std::size_t index = 0; index < layers.size(); ++index) {
        if (index != 0) {
            profile << ';';
        }
        const auto& layer = layers[index];
        profile << layer.material_id << ':' << layer.thickness_meters;
    }
    return profile.str();
}

std::string wall_layer_profile(const Document& document, const tbe::core::WallData& wall) {
    if (wall.wall_type_id != 0) {
        const auto* wall_type = document.get_wall_type(wall.wall_type_id);
        if (wall_type != nullptr) return layer_profile(wall_type->layers);
    }
    // Compatibility fallback for a raw Document assembled by an older client.
    // Engine-owned projects normalize this path before a scene is built.
    if (wall.assembly_id != 0) {
        const auto* assembly = document.get_layered_assembly(wall.assembly_id);
        return assembly == nullptr ? std::string{} : layer_profile(assembly->layers);
    }
    return {};
}

std::vector<Point2> wall_centerline_points(const tbe::core::WallData& wall) {
    if (!wall.arc.has_value()) {
        return {wall.axis.start, wall.axis.end};
    }
    const auto& arc = *wall.arc;
    const auto path_length = std::abs(arc.radius_meters * arc.sweep_radians);
    const auto segment_count = std::clamp(static_cast<int>(std::ceil(path_length / 0.18)), 16, 96);
    std::vector<Point2> points;
    points.reserve(static_cast<std::size_t>(segment_count) + 1);
    for (int index = 0; index <= segment_count; ++index) {
        const auto fraction = static_cast<double>(index) / static_cast<double>(segment_count);
        const auto angle = arc.start_angle_radians + (arc.sweep_radians * fraction);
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

std::string wall_centerline_points_string(const tbe::core::WallData& wall) {
    const auto points = wall_centerline_points(wall);
    std::ostringstream result;
    result << std::setprecision(12);
    for (std::size_t index = 0; index < points.size(); ++index) {
        if (index != 0) result << ';';
        result << points[index].x << ',' << points[index].y;
    }
    return result.str();
}

std::string polygon_points_string(const std::vector<Point2>& polygon) {
    std::ostringstream result;
    result << std::setprecision(12);
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        if (index != 0) result << ';';
        result << polygon[index].x << ',' << polygon[index].y;
    }
    return result.str();
}

// GeometryService has already resolved end-to-end mitres and T-junction
// trims by the time a render scene is built. Keep those final plan profile
// corners available to the tablet authoring layer so boundary snapping uses
// the same visible join geometry as the wall mesh.
std::string wall_profile_corners(const tbe::core::WallData& wall) {
    // Mesh generation, plan projection and feature-edge metadata must never
    // derive their own wall footprint.  In mixed curved/straight joins that
    // used to make one subsystem see the raw arc while another saw a mitered
    // cap, which produced both visible seams and unstable overlay depth.
    return polygon_points_string(
        tbe::core::GeometryService{}.build_wall_footprint(wall));
}

Vec3 wall_feature_point(
    const tbe::core::WallData& wall,
    double local_x,
    double local_y,
    double local_z,
    double base_elevation
) {
    const auto dx = wall.axis.end.x - wall.axis.start.x;
    const auto dy = wall.axis.end.y - wall.axis.start.y;
    const auto length = std::sqrt((dx * dx) + (dy * dy));
    if (length <= 1.0e-9) return {};
    const auto direction_x = dx / length;
    const auto direction_y = dy / length;
    const auto perpendicular_x = -direction_y;
    const auto perpendicular_y = direction_x;
    return Vec3{
        .x = wall.axis.start.x + (local_x * direction_x) + (local_y * perpendicular_x),
        .y = wall.axis.start.y + (local_x * direction_y) + (local_y * perpendicular_y),
        .z = base_elevation + local_z,
    };
}

std::vector<RenderSceneFeatureEdgeDTO> wall_feature_edges(
    const tbe::core::WallData& wall,
    double base_elevation
) {
    std::vector<RenderSceneFeatureEdgeDTO> edges;
    const auto& profile = wall.geometry.profile;
    if (wall.arc.has_value()) {
        const auto centerline = wall_centerline_points(wall);
        const auto& arc = *wall.arc;
        const auto path_length = std::abs(arc.radius_meters * arc.sweep_radians);
        const auto half_thickness = wall.thickness_meters / 2.0;
        const auto footprint = tbe::core::GeometryService{}.build_wall_footprint(wall);
        const auto has_footprint = footprint.size() >= 4 && footprint.size() % 2 == 0;
        const auto point_at = [&](double distance, double side, double z) {
            const auto fraction = path_length <= 1.0e-9
                ? 0.0
                : std::clamp(distance / path_length, 0.0, 1.0);
            const auto angle = arc.start_angle_radians + (arc.sweep_radians * fraction);
            const auto radial_x = std::cos(angle);
            const auto radial_y = std::sin(angle);
            return Vec3{
                .x = arc.center.x + (radial_x * (arc.radius_meters + side)),
                .y = arc.center.y + (radial_y * (arc.radius_meters + side)),
                .z = base_elevation + z,
            };
        };
        const auto footprint_point = [&](const Point2& point, double elevation) {
            return Vec3{.x = point.x, .y = point.y, .z = base_elevation + elevation};
        };
        if (has_footprint) {
            // v0.2.15 curved-wall shimmer guard: the curved wall body already
            // owns its smooth top/bottom
            // silhouette through the mesh. Do not export every tessellation
            // station as a 3D edge: those dozens of coplanar ribbons are not
            // architectural corners and shimmer when the mobile camera is
            // zoomed repeatedly. Keep only the four true end-cap edges here;
            // hosted opening contours are appended below and remain explicit.
            const auto boundary_count = footprint.size() / 2;
            const auto inner_index = [&](std::size_t boundary_index) {
                return footprint.size() - 1 - boundary_index;
            };
            for (const auto boundary_index : {std::size_t{0}, boundary_count - 1}) {
                const auto inside_index = inner_index(boundary_index);
                edges.push_back({
                    .start = footprint_point(footprint[boundary_index], 0.0),
                    .end = footprint_point(footprint[boundary_index], wall.height_meters),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
                edges.push_back({
                    .start = footprint_point(footprint[inside_index], 0.0),
                    .end = footprint_point(footprint[inside_index], wall.height_meters),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
            }
        } else if (centerline.size() >= 2) {
            // Invalid/legacy arc snapshots may not have a footprint. The
            // fallback still emits only the two end-cap pairs, never a line
            // for each sampled centerline chord.
            for (const auto distance : {0.0, path_length}) {
                edges.push_back({
                    .start = point_at(distance, -half_thickness, 0.0),
                    .end = point_at(distance, -half_thickness, wall.height_meters),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
                edges.push_back({
                    .start = point_at(distance, half_thickness, 0.0),
                    .end = point_at(distance, half_thickness, wall.height_meters),
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
            }
        }
        for (const auto& opening : profile.openings) {
            for (const auto side : {-half_thickness, half_thickness}) {
                const auto lower_left = point_at(opening.x_min, side, opening.z_min);
                const auto lower_right = point_at(opening.x_max, side, opening.z_min);
                const auto upper_right = point_at(opening.x_max, side, opening.z_max);
                const auto upper_left = point_at(opening.x_min, side, opening.z_max);
                edges.push_back({.start = lower_left, .end = lower_right, .role = RenderSceneFeatureEdgeRole::OpeningContour});
                edges.push_back({.start = lower_right, .end = upper_right, .role = RenderSceneFeatureEdgeRole::OpeningContour});
                edges.push_back({.start = upper_right, .end = upper_left, .role = RenderSceneFeatureEdgeRole::OpeningContour});
                edges.push_back({.start = upper_left, .end = lower_left, .role = RenderSceneFeatureEdgeRole::OpeningContour});
            }
        }
        return edges;
    }
    if (profile.polygon.size() >= 2) {
        edges.reserve(profile.polygon.size() * 2 + profile.openings.size() * 8);
        constexpr double kBottomContourLiftMeters = 0.002;
        for (std::size_t index = 0; index < profile.polygon.size(); ++index) {
            const auto& first = profile.polygon[index];
            const auto& second = profile.polygon[(index + 1) % profile.polygon.size()];
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = wall_feature_point(wall, first.x, first.y, wall.height_meters, base_elevation),
                .end = wall_feature_point(wall, second.x, second.y, wall.height_meters, base_elevation),
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
            // Keep the lower wall contour explicit as well. A tiny lift avoids
            // z-fighting with a coincident floor/ground surface while keeping
            // the line visually attached to the wall base in 3D.
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = wall_feature_point(wall, first.x, first.y, kBottomContourLiftMeters, base_elevation),
                .end = wall_feature_point(wall, second.x, second.y, kBottomContourLiftMeters, base_elevation),
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = wall_feature_point(wall, first.x, first.y, 0.0, base_elevation),
                .end = wall_feature_point(wall, first.x, first.y, wall.height_meters, base_elevation),
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
        }
    }
    for (const auto& opening : profile.openings) {
        for (const auto y : {opening.y_min, opening.y_max}) {
            const auto lower_left = wall_feature_point(wall, opening.x_min, y, opening.z_min, base_elevation);
            const auto lower_right = wall_feature_point(wall, opening.x_max, y, opening.z_min, base_elevation);
            const auto upper_right = wall_feature_point(wall, opening.x_max, y, opening.z_max, base_elevation);
            const auto upper_left = wall_feature_point(wall, opening.x_min, y, opening.z_max, base_elevation);
            edges.push_back({.start = lower_left, .end = lower_right, .role = RenderSceneFeatureEdgeRole::OpeningContour});
            edges.push_back({.start = lower_right, .end = upper_right, .role = RenderSceneFeatureEdgeRole::OpeningContour});
            edges.push_back({.start = upper_right, .end = upper_left, .role = RenderSceneFeatureEdgeRole::OpeningContour});
            edges.push_back({.start = upper_left, .end = lower_left, .role = RenderSceneFeatureEdgeRole::OpeningContour});
        }
    }
    return edges;
}

std::vector<RenderSceneFeatureEdgeDTO> roof_feature_edges(
    const tbe::core::RoofData& roof,
    double base_elevation
) {
    std::vector<RenderSceneFeatureEdgeDTO> edges;
    constexpr double kRoofLiftMeters = 0.008;
    if (roof.boundary_polygon.size() >= 3) {
        const double thickness = roof.thickness_meters > 0.0 ? roof.thickness_meters : 0.20;
        edges.reserve(roof.boundary_polygon.size() * 3);
        for (std::size_t i = 0; i < roof.boundary_polygon.size(); ++i) {
            const auto& p1 = roof.boundary_polygon[i];
            const auto& p2 = roof.boundary_polygon[(i + 1) % roof.boundary_polygon.size()];
            // Upper perimeter contour
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = Vec3{.x = p1.x, .y = p1.y, .z = base_elevation + thickness + kRoofLiftMeters},
                .end = Vec3{.x = p2.x, .y = p2.y, .z = base_elevation + thickness + kRoofLiftMeters},
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
            // Lower perimeter contour
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = Vec3{.x = p1.x, .y = p1.y, .z = base_elevation + kRoofLiftMeters * 0.5},
                .end = Vec3{.x = p2.x, .y = p2.y, .z = base_elevation + kRoofLiftMeters * 0.5},
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
            // Vertical corners
            edges.push_back(RenderSceneFeatureEdgeDTO{
                .start = Vec3{.x = p1.x, .y = p1.y, .z = base_elevation},
                .end = Vec3{.x = p1.x, .y = p1.y, .z = base_elevation + thickness + kRoofLiftMeters},
                .role = RenderSceneFeatureEdgeRole::Silhouette,
            });
        }
    }
    // Pitched/Gable roof sharp feature edges from mesh
    if (roof.roof_type != tbe::core::RoofType::Flat && !roof.mesh.indices.empty() && !roof.mesh.vertices.empty()) {
        struct MeshEdgeKey {
            std::size_t v0;
            std::size_t v1;
            bool operator==(const MeshEdgeKey& o) const { return v0 == o.v0 && v1 == o.v1; }
        };
        struct MeshEdgeHash {
            std::size_t operator()(const MeshEdgeKey& k) const {
                return (k.v0 * 73856093) ^ (k.v1 * 19349663);
            }
        };
        std::unordered_map<MeshEdgeKey, std::size_t, MeshEdgeHash> edge_counts;
        for (std::size_t i = 0; i + 2 < roof.mesh.indices.size(); i += 3) {
            std::size_t idx[3] = {
                roof.mesh.indices[i],
                roof.mesh.indices[i + 1],
                roof.mesh.indices[i + 2],
            };
            for (int e = 0; e < 3; ++e) {
                auto a = idx[e];
                auto b = idx[(e + 1) % 3];
                if (a > b) std::swap(a, b);
                edge_counts[{a, b}]++;
            }
        }
        for (const auto& [edge, count] : edge_counts) {
            if (count == 1 && edge.v0 < roof.mesh.vertices.size() && edge.v1 < roof.mesh.vertices.size()) {
                const auto& v0 = roof.mesh.vertices[edge.v0];
                const auto& v1 = roof.mesh.vertices[edge.v1];
                edges.push_back(RenderSceneFeatureEdgeDTO{
                    .start = Vec3{.x = v0.x, .y = v0.y, .z = base_elevation + v0.z + kRoofLiftMeters},
                    .end = Vec3{.x = v1.x, .y = v1.y, .z = base_elevation + v1.z + kRoofLiftMeters},
                    .role = RenderSceneFeatureEdgeRole::Silhouette,
                });
            }
        }
    }
    return edges;
}

std::vector<RenderSceneFeatureEdgeDTO> stair_feature_edges(
    const tbe::core::StairData& stair,
    const tbe::core::LayeredAssemblyData* assembly,
    double base_elevation
) {
    std::vector<RenderSceneFeatureEdgeDTO> edges;
    if (stair.width_meters <= 0.0 || stair.total_run_meters <= 0.0 || stair.total_rise_meters <= 0.0) {
        return edges;
    }
    const bool is_assembled = assembly != nullptr && (
        assembly->name.find("Assembled") != std::string::npos ||
        assembly->name.find("Timber") != std::string::npos ||
        assembly->name.find("Yig'ma") != std::string::npos
    );

    const auto add_edge = [&](Vec3 p0, Vec3 p1) {
        edges.push_back(RenderSceneFeatureEdgeDTO{
            .start = p0,
            .end = p1,
            .role = RenderSceneFeatureEdgeRole::Silhouette,
        });
    };

    struct FlightSegment {
        Point2 start;
        Point2 end;
        double run;
        double rise;
        int step_count;
        double start_elev;
    };
    std::vector<FlightSegment> flights;

    struct LandingSegment {
        Point2 center;
        Point2 u_in;
        Point2 u_out;
        double elevation;
    };
    std::vector<LandingSegment> intermediate_landings;

    if (stair.layout_kind == tbe::core::StairLayoutKind::Straight || stair.path_points.size() < 3) {
        const auto dir_len = std::hypot(stair.direction.x, stair.direction.y);
        if (dir_len > 1e-9) {
            const auto unit = Point2{.x = stair.direction.x / dir_len, .y = stair.direction.y / dir_len};
            flights.push_back(FlightSegment{
                .start = stair.start,
                .end = Point2{
                    .x = stair.start.x + unit.x * stair.total_run_meters,
                    .y = stair.start.y + unit.y * stair.total_run_meters,
                },
                .run = stair.total_run_meters,
                .rise = stair.total_rise_meters,
                .step_count = std::max(1, stair.tread_count),
                .start_elev = base_elevation,
            });
        }
    } else {
        double total_path = 0.0;
        for (std::size_t i = 1; i < stair.path_points.size(); ++i) {
            total_path += std::hypot(
                stair.path_points[i].x - stair.path_points[i - 1].x,
                stair.path_points[i].y - stair.path_points[i - 1].y
            );
        }
        if (total_path > 1e-9) {
            const auto half_w = stair.width_meters / 2.0;
            const auto total_steps = std::max(1, stair.tread_count);
            int steps_used = 0;
            double current_rise = 0.0;
            for (std::size_t i = 1; i < stair.path_points.size(); ++i) {
                const auto s_orig = stair.path_points[i - 1];
                const auto e_orig = stair.path_points[i];
                const auto seg_len = std::hypot(e_orig.x - s_orig.x, e_orig.y - s_orig.y);
                if (seg_len <= 1e-9) continue;
                const auto u_x = (e_orig.x - s_orig.x) / seg_len;
                const auto u_y = (e_orig.y - s_orig.y) / seg_len;

                // Stop at intermediate landings so flights do not overlap
                const auto s = i == 1
                    ? s_orig
                    : Point2{.x = s_orig.x + u_x * half_w, .y = s_orig.y + u_y * half_w};
                const auto e = i + 1 == stair.path_points.size()
                    ? e_orig
                    : Point2{.x = e_orig.x - u_x * half_w, .y = e_orig.y - u_y * half_w};
                const auto run = std::hypot(e.x - s.x, e.y - s.y);
                if (run <= 1e-9) continue;

                const auto remaining = static_cast<int>(stair.path_points.size() - i - 1);
                const auto prop_steps = static_cast<int>(std::lround(static_cast<double>(total_steps) * seg_len / total_path));
                const auto steps_left = total_steps - steps_used;
                const auto step_count = i + 1 == stair.path_points.size()
                    ? std::max(1, steps_left)
                    : std::max(1, std::min(prop_steps, steps_left - remaining));
                const auto flight_rise = stair.total_rise_meters * seg_len / total_path;
                flights.push_back(FlightSegment{
                    .start = s,
                    .end = e,
                    .run = run,
                    .rise = flight_rise,
                    .step_count = step_count,
                    .start_elev = base_elevation + current_rise,
                });
                current_rise += flight_rise;
                steps_used += step_count;

                if (i + 1 < stair.path_points.size()) {
                    const auto next = stair.path_points[i + 1];
                    const auto next_len = std::hypot(next.x - e_orig.x, next.y - e_orig.y);
                    if (next_len > 1e-9) {
                        intermediate_landings.push_back(LandingSegment{
                            .center = e_orig,
                            .u_in = Point2{.x = u_x, .y = u_y},
                            .u_out = Point2{.x = (next.x - e_orig.x) / next_len, .y = (next.y - e_orig.y) / next_len},
                            .elevation = base_elevation + current_rise,
                        });
                    }
                }
            }
        }
    }

    const auto half_width = stair.width_meters / 2.0;
    const double stringer_thickness = 0.045;
    const double stringer_depth = 0.22;
    const double tread_thickness = 0.035;
    const double nosing = 0.025;

    for (const auto& flight : flights) {
        if (flight.run <= 1e-9 || flight.step_count <= 0) continue;
        const auto unit = Point2{
            .x = (flight.end.x - flight.start.x) / flight.run,
            .y = (flight.end.y - flight.start.y) / flight.run,
        };
        const auto normal_x = -unit.y;
        const auto normal_y = unit.x;
        const auto tread_run = flight.run / static_cast<double>(flight.step_count);
        const auto step_rise = flight.rise / static_cast<double>(flight.step_count);

        const auto point_at = [&](double run_offset, double across_offset, double z) {
            return Vec3{
                .x = flight.start.x + unit.x * run_offset + normal_x * across_offset,
                .y = flight.start.y + unit.y * run_offset + normal_y * across_offset,
                .z = z,
            };
        };

        if (is_assembled) {
            const auto inner_across = half_width - stringer_thickness;

            // Stringer sloped edges (top and bottom borders)
            for (const auto side : {-1.0, 1.0}) {
                const auto outer = side * half_width;
                const auto inner = side * inner_across;
                add_edge(point_at(0.0, outer, flight.start_elev),
                         point_at(flight.run, outer, flight.start_elev + flight.rise));
                add_edge(point_at(0.0, inner, flight.start_elev),
                         point_at(flight.run, inner, flight.start_elev + flight.rise));
                add_edge(point_at(0.0, outer, flight.start_elev - stringer_depth),
                         point_at(flight.run, outer, flight.start_elev + flight.rise - stringer_depth));
            }

            // Tread edges
            for (int step = 0; step < flight.step_count; ++step) {
                const auto r_start = tread_run * static_cast<double>(step) - (step > 0 ? nosing : 0.0);
                const auto r_end = tread_run * static_cast<double>(step + 1);
                const auto z_top = flight.start_elev + step_rise * static_cast<double>(step + 1);
                const auto z_bot = z_top - tread_thickness;

                // Front nosing top line (horizontal)
                add_edge(point_at(r_start, -inner_across, z_top), point_at(r_start, inner_across, z_top));
                // Front nosing bottom line
                add_edge(point_at(r_start, -inner_across, z_bot), point_at(r_start, inner_across, z_bot));
                // Back line
                add_edge(point_at(r_end, -inner_across, z_top), point_at(r_end, inner_across, z_top));
                // Left & right edges along tread run
                add_edge(point_at(r_start, -inner_across, z_top), point_at(r_end, -inner_across, z_top));
                add_edge(point_at(r_start, inner_across, z_top), point_at(r_end, inner_across, z_top));
            }
        } else {
            // Monolithic Concrete Stair
            // Sloped underside left and right borders
            add_edge(point_at(0.0, -half_width, flight.start_elev),
                     point_at(flight.run, -half_width, flight.start_elev + flight.rise));
            add_edge(point_at(0.0, half_width, flight.start_elev),
                     point_at(flight.run, half_width, flight.start_elev + flight.rise));

            for (int step = 0; step < flight.step_count; ++step) {
                const auto r_start = tread_run * static_cast<double>(step);
                const auto r_end = tread_run * static_cast<double>(step + 1);
                const auto z_step = flight.start_elev + step_rise * static_cast<double>(step + 1);
                const auto z_prev = flight.start_elev + step_rise * static_cast<double>(step);

                // Step nosing front line (horizontal across width)
                add_edge(point_at(r_start, -half_width, z_step), point_at(r_start, half_width, z_step));
                // Inner crease line (horizontal across width)
                if (step > 0) {
                    add_edge(point_at(r_start, -half_width, z_prev), point_at(r_start, half_width, z_prev));
                }
                // Left zigzag profile
                add_edge(point_at(r_start, -half_width, z_step), point_at(r_end, -half_width, z_step));
                if (step > 0) {
                    add_edge(point_at(r_start, -half_width, z_prev), point_at(r_start, -half_width, z_step));
                }
                // Right zigzag profile
                add_edge(point_at(r_start, half_width, z_step), point_at(r_end, half_width, z_step));
                if (step > 0) {
                    add_edge(point_at(r_start, half_width, z_prev), point_at(r_start, half_width, z_step));
                }
            }
        }

        // Railing feature edges
        if (stair.railing_enabled) {
            const auto rail_h = 0.90;
            for (const auto side : {-1.0, 1.0}) {
                const auto rail_across = side * (half_width - (is_assembled ? stringer_thickness / 2.0 : 0.0));
                add_edge(point_at(0.0, rail_across, flight.start_elev + rail_h),
                         point_at(flight.run, rail_across, flight.start_elev + flight.rise + rail_h));
                add_edge(point_at(0.0, rail_across, flight.start_elev),
                         point_at(0.0, rail_across, flight.start_elev + rail_h));
                add_edge(point_at(flight.run, rail_across, flight.start_elev + flight.rise),
                         point_at(flight.run, rail_across, flight.start_elev + flight.rise + rail_h));
            }
        }
    }

    // Intermediate landing perimeter borders
    for (const auto& landing : intermediate_landings) {
        const auto n_in_x = -landing.u_in.y;
        const auto n_in_y = landing.u_in.x;
        const auto cross = landing.u_in.x * landing.u_out.y - landing.u_in.y * landing.u_out.x;
        const auto turns_left = cross > 0.0;
        const auto width = half_width * 2.0;

        Point2 p_inner, p1, p_outer, p2;
        if (!turns_left) {
            p_inner = Point2{
                .x = landing.center.x - landing.u_in.x * half_width - n_in_x * half_width,
                .y = landing.center.y - landing.u_in.y * half_width - n_in_y * half_width,
            };
            p1 = Point2{
                .x = landing.center.x - landing.u_in.x * half_width + n_in_x * half_width,
                .y = landing.center.y - landing.u_in.y * half_width + n_in_y * half_width,
            };
            p_outer = Point2{
                .x = p1.x + landing.u_in.x * width,
                .y = p1.y + landing.u_in.y * width,
            };
            p2 = Point2{
                .x = landing.center.x + landing.u_out.x * half_width + (-landing.u_out.y) * half_width,
                .y = landing.center.y + landing.u_out.y * half_width + landing.u_out.x * half_width,
            };
        } else {
            p_inner = Point2{
                .x = landing.center.x - landing.u_in.x * half_width + n_in_x * half_width,
                .y = landing.center.y - landing.u_in.y * half_width + n_in_y * half_width,
            };
            p1 = Point2{
                .x = landing.center.x - landing.u_in.x * half_width - n_in_x * half_width,
                .y = landing.center.y - landing.u_in.y * half_width - n_in_y * half_width,
            };
            p_outer = Point2{
                .x = p1.x + landing.u_in.x * width,
                .y = p1.y + landing.u_in.y * width,
            };
            p2 = Point2{
                .x = landing.center.x + landing.u_out.x * half_width - (-landing.u_out.y) * half_width,
                .y = landing.center.y + landing.u_out.y * half_width - landing.u_out.x * half_width,
            };
        }

        const auto z = landing.elevation;
        const auto z_bot = z - 0.15;
        const std::array<Point2, 4> pts{p_inner, p1, p_outer, p2};
        for (std::size_t k = 0; k < 4; ++k) {
            const auto& pt_a = pts[k];
            const auto& pt_b = pts[(k + 1) % 4];
            add_edge(Vec3{.x = pt_a.x, .y = pt_a.y, .z = z}, Vec3{.x = pt_b.x, .y = pt_b.y, .z = z});
            add_edge(Vec3{.x = pt_a.x, .y = pt_a.y, .z = z_bot}, Vec3{.x = pt_b.x, .y = pt_b.y, .z = z_bot});
            add_edge(Vec3{.x = pt_a.x, .y = pt_a.y, .z = z_bot}, Vec3{.x = pt_a.x, .y = pt_a.y, .z = z});
        }
    }

    return edges;
}

std::string wall_type_category_name(tbe::core::WallTypeCategory category) {
    switch (category) {
    case tbe::core::WallTypeCategory::Interior: return "Interior";
    case tbe::core::WallTypeCategory::Exterior: return "Exterior";
    case tbe::core::WallTypeCategory::Generic: return "Generic";
    }
    return "Generic";
}

double section_cross(Point2 left, Point2 right) {
    return left.x * right.y - left.y * right.x;
}

double section_dot(Point2 left, Point2 right) {
    return left.x * right.x + left.y * right.y;
}

RenderSceneMeshDTO make_section_box(double x_min, double x_max, double y_min, double y_max, double z_min, double z_max, std::uint64_t material_id) {
    RenderSceneMeshDTO mesh;
    mesh.positions = {
        {.x = x_min, .y = y_min, .z = z_min}, {.x = x_max, .y = y_min, .z = z_min},
        {.x = x_max, .y = y_max, .z = z_min}, {.x = x_min, .y = y_max, .z = z_min},
        {.x = x_min, .y = y_min, .z = z_max}, {.x = x_max, .y = y_min, .z = z_max},
        {.x = x_max, .y = y_max, .z = z_max}, {.x = x_min, .y = y_max, .z = z_max},
    };
    const std::array<std::uint32_t, 36> indices{
        0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6,
        0, 4, 5, 0, 5, 1, 1, 5, 6, 1, 6, 2,
        2, 6, 7, 2, 7, 3, 4, 0, 3, 4, 3, 7,
    };
    mesh.indices.assign(indices.begin(), indices.end());
    mesh.triangle_material_ids.assign(mesh.indices.size() / 3, material_id);
    return mesh;
}

RenderSceneMeshDTO make_section_ribbon(
    double start_x,
    double start_z,
    double end_x,
    double end_z,
    std::uint64_t material_id,
    double half_width = 0.025,
    double half_depth = 0.03
) {
    const auto dx = end_x - start_x;
    const auto dz = end_z - start_z;
    const auto length = std::sqrt((dx * dx) + (dz * dz));
    if (length <= 1.0e-8) return {};
    const auto normal_x = -dz / length * half_width;
    const auto normal_z = dx / length * half_width;
    const auto first_a = Vec3{.x = start_x + normal_x, .y = -half_depth, .z = start_z + normal_z};
    const auto first_b = Vec3{.x = start_x - normal_x, .y = -half_depth, .z = start_z - normal_z};
    const auto second_a = Vec3{.x = end_x + normal_x, .y = -half_depth, .z = end_z + normal_z};
    const auto second_b = Vec3{.x = end_x - normal_x, .y = -half_depth, .z = end_z - normal_z};
    RenderSceneMeshDTO mesh;
    mesh.positions = {
        first_a, second_a, second_b, first_b,
        Vec3{.x = first_a.x, .y = half_depth, .z = first_a.z},
        Vec3{.x = second_a.x, .y = half_depth, .z = second_a.z},
        Vec3{.x = second_b.x, .y = half_depth, .z = second_b.z},
        Vec3{.x = first_b.x, .y = half_depth, .z = first_b.z},
    };
    const std::array<std::uint32_t, 36> indices{
        0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6,
        0, 4, 5, 0, 5, 1, 1, 5, 6, 1, 6, 2,
        2, 6, 7, 2, 7, 3, 4, 0, 3, 4, 3, 7,
    };
    mesh.indices.assign(indices.begin(), indices.end());
    mesh.triangle_material_ids.assign(mesh.indices.size() / 3, material_id);
    return mesh;
}

void append_section_object(
    RenderSceneDTO& scene,
    ElementId source_id,
    ApiElementKind kind,
    ElementId level_id,
    std::size_t layer_index,
    RenderSceneMeshDTO mesh,
    std::map<std::string, std::string> metadata,
    std::size_t fragment_index = 0
) {
    metadata["section_source_id"] = std::to_string(source_id);
    metadata["section_layer_index"] = std::to_string(layer_index);
    metadata["section_fragment_index"] = std::to_string(fragment_index);
    auto object = make_object_dto(
        9000000000000000ULL + (source_id * 10000ULL) +
            (static_cast<ElementId>(layer_index) * 100ULL) +
            static_cast<ElementId>(fragment_index),
        kind,
        level_id,
        1,
        std::move(mesh),
        kind == ApiElementKind::Wall ? "wall" : "structural",
        std::move(metadata),
        false,
        true
    );
    scene.vertex_count += object.mesh.positions.size();
    scene.index_count += object.mesh.indices.size();
    scene.objects.push_back(std::move(object));
}

bool section_line_intersection(Point2 section_start, Point2 section_direction, Point2 wall_start, Point2 wall_direction, double& section_parameter, double& wall_parameter) {
    const auto denominator = section_cross(section_direction, wall_direction);
    if (std::abs(denominator) <= 1.0e-9) return false;
    const auto delta = Point2{.x = wall_start.x - section_start.x, .y = wall_start.y - section_start.y};
    section_parameter = section_cross(delta, wall_direction) / denominator;
    wall_parameter = section_cross(delta, section_direction) / denominator;
    return true;
}

std::vector<tbe::core::WallAssemblyLayer> section_wall_layers(const Document& document, const tbe::core::WallData& wall) {
    // WallTypeData is canonical. Keep the legacy assembly fallback only for a
    // raw compatibility document, and never let it shadow a valid wall type
    // if an old payload happens to contain both references.
    if (wall.wall_type_id != 0) {
        if (const auto* wall_type = document.get_wall_type(wall.wall_type_id)) return wall_type->layers;
    }
    if (wall.assembly_id != 0) {
        if (const auto* assembly = document.get_layered_assembly(wall.assembly_id)) return assembly->layers;
    }
    return {tbe::core::WallAssemblyLayer{.material_id = 0, .thickness_meters = wall.thickness_meters}};
}

RenderSceneDTO build_section_scene(const Document& document, Vec2 start, Vec2 end) {
    const auto section_start = Point2{.x = start.x, .y = start.y};
    const auto section_end = Point2{.x = end.x, .y = end.y};
    const auto direction = Point2{.x = section_end.x - section_start.x, .y = section_end.y - section_start.y};
    const auto section_length = std::sqrt(section_dot(direction, direction));
    if (section_length <= 1.0e-9) throw std::invalid_argument("section line must have positive length");
    const auto unit = Point2{.x = direction.x / section_length, .y = direction.y / section_length};
    const auto levels = level_elevation_map(document);
    RenderSceneDTO scene;
    scene.scene_version = 2;
    scene.units = "meters";
    scene.coordinate_system = "Section distance X, Z elevation";
    // Keep the section definition in the returned scene as well. This lets
    // the Project Browser continue to expose the active section after the
    // viewport has switched from the plan scene to the generated cut scene.
    scene.sections.push_back(RenderSceneSectionDTO{
        .name = "Current Section",
        .start = start,
        .end = end,
    });
    for (const auto& element : document.elements()) {
        if (const auto* level = element.level()) {
            scene.levels.push_back(RenderSceneLevelDTO{.level_id = to_id(element.id()), .name = level->name, .elevation_meters = level->elevation_meters, .default_wall_height_meters = level->default_wall_height_meters});
        }
    }
    for (const auto& [material_id, material] : document.materials()) {
        scene.materials.push_back(RenderSceneMaterialDTO{.id = to_id(material_id), .name = material.name, .category = to_api_material_category(material.category), .display_color = material.display_color});
    }

    // A concave L/U footprint can cross the section line in several disjoint
    // spans. Pair sorted crossings instead of filling from the first to the
    // last one, otherwise a section incorrectly bridges a courtyard/notch.
    const auto polygon_intervals = [&](const std::vector<Point2>& polygon) {
        std::vector<double> intersections;
        for (std::size_t index = 0; index < polygon.size(); ++index) {
            const auto edge_start = polygon[index];
            const auto edge_end = polygon[(index + 1) % polygon.size()];
            double section_parameter = 0.0;
            double edge_parameter = 0.0;
            if (section_line_intersection(section_start, direction, edge_start,
                                          Point2{.x = edge_end.x - edge_start.x,
                                                 .y = edge_end.y - edge_start.y},
                                          section_parameter, edge_parameter) &&
                section_parameter >= -1.0e-6 && section_parameter <= 1.0 + 1.0e-6 &&
                edge_parameter >= -1.0e-6 && edge_parameter <= 1.0 + 1.0e-6) {
                intersections.push_back(section_parameter * section_length);
            }
        }
        std::sort(intersections.begin(), intersections.end());
        intersections.erase(
            std::unique(intersections.begin(), intersections.end(), [](double left, double right) {
                return std::abs(left - right) <= 1.0e-6;
            }),
            intersections.end()
        );
        std::vector<std::pair<double, double>> intervals;
        for (std::size_t index = 0; index + 1 < intersections.size(); index += 2) {
            if (intersections[index + 1] - intersections[index] > 1.0e-6) {
                intervals.emplace_back(intersections[index], intersections[index + 1]);
            }
        }
        return intervals;
    };

    auto append_horizontal_layers = [&](const std::vector<Point2>& polygon,
                                        ElementId source_id,
                                        ApiElementKind kind,
                                        ElementId level_id,
                                        double base_z,
                                        ElementId assembly_id,
                                        ElementId fallback_material_id,
                                        std::string section_kind) {
        const auto intervals = polygon_intervals(polygon);
        if (intervals.empty()) return;

        std::vector<tbe::core::WallAssemblyLayer> layers;
        if (assembly_id != 0) {
            if (const auto* assembly = document.get_layered_assembly(assembly_id)) {
                layers = assembly->layers;
            }
        }
        if (layers.empty()) {
            layers.push_back(tbe::core::WallAssemblyLayer{
                .material_id = fallback_material_id,
                .thickness_meters = 0.02,
            });
        }
        auto z = base_z;
        for (std::size_t index = 0; index < layers.size(); ++index) {
            const auto thickness = std::max(0.005, layers[index].thickness_meters);
            const auto next_z = z + thickness;
            for (std::size_t interval_index = 0;
                 interval_index < intervals.size(); ++interval_index) {
                const auto [section_start_x, section_end_x] = intervals[interval_index];
                append_section_object(
                    scene, source_id, kind, level_id, index,
                    make_section_box(section_start_x, section_end_x, -0.03, 0.03,
                                     z, next_z, layers[index].material_id),
                    {{"section_kind", section_kind},
                     {"layer_thickness_meters", std::to_string(thickness)},
                     {"assembly_id", std::to_string(assembly_id)}},
                    interval_index);
            }
            z = next_z;
        }
    };

    // Sloped roof meshes are already authoritative geometry. Intersect their
    // triangles with the vertical section plane so a section shows the real
    // pitched profile instead of a flat proxy at the roof level.
    const auto append_sloped_roof_cut = [&](const tbe::core::RoofData& roof,
                                            ElementId source_id) {
        if (roof.mesh.indices.empty() || roof.mesh.vertices.empty()) return false;
        const auto base_z = level_elevation(levels, roof.level_id, 0.0);
        auto fallback_material = roof.material_id;
        if (fallback_material == 0 && roof.assembly_id != 0) {
            if (const auto* assembly = document.get_layered_assembly(roof.assembly_id);
                assembly != nullptr && !assembly->layers.empty()) {
                fallback_material = assembly->layers.front().material_id;
            }
        }
        struct Segment {
            double start_x{};
            double start_z{};
            double end_x{};
            double end_z{};
            ElementId material_id{};
        };
        std::vector<Segment> segments;
        const auto add_segment = [&](Point3 first, Point3 second,
                                     ElementId material_id) {
            const auto first_x = section_dot(
                Point2{.x = first.x - section_start.x,
                       .y = first.y - section_start.y}, unit);
            const auto second_x = section_dot(
                Point2{.x = second.x - section_start.x,
                       .y = second.y - section_start.y}, unit);
            if (std::hypot(second_x - first_x, second.z - first.z) <= 1.0e-6) {
                return;
            }
            Segment candidate{
                .start_x = first_x,
                .start_z = first.z,
                .end_x = second_x,
                .end_z = second.z,
                .material_id = material_id,
            };
            if (candidate.end_x < candidate.start_x ||
                (std::abs(candidate.end_x - candidate.start_x) <= 1.0e-6 &&
                 candidate.end_z < candidate.start_z)) {
                std::swap(candidate.start_x, candidate.end_x);
                std::swap(candidate.start_z, candidate.end_z);
            }
            const auto duplicate = std::any_of(
                segments.begin(), segments.end(), [&](const Segment& existing) {
                    return existing.material_id == candidate.material_id &&
                        std::abs(existing.start_x - candidate.start_x) <= 1.0e-5 &&
                        std::abs(existing.start_z - candidate.start_z) <= 1.0e-5 &&
                        std::abs(existing.end_x - candidate.end_x) <= 1.0e-5 &&
                        std::abs(existing.end_z - candidate.end_z) <= 1.0e-5;
                });
            if (!duplicate) segments.push_back(candidate);
        };

        for (std::size_t index = 0; index + 2 < roof.mesh.indices.size(); index += 3) {
            const auto first_index = roof.mesh.indices[index];
            const auto second_index = roof.mesh.indices[index + 1];
            const auto third_index = roof.mesh.indices[index + 2];
            if (first_index >= roof.mesh.vertices.size() ||
                second_index >= roof.mesh.vertices.size() ||
                third_index >= roof.mesh.vertices.size()) {
                continue;
            }
            const std::array<Point3, 3> triangle{
                Point3{.x = roof.mesh.vertices[first_index].x,
                       .y = roof.mesh.vertices[first_index].y,
                       .z = roof.mesh.vertices[first_index].z + base_z},
                Point3{.x = roof.mesh.vertices[second_index].x,
                       .y = roof.mesh.vertices[second_index].y,
                       .z = roof.mesh.vertices[second_index].z + base_z},
                Point3{.x = roof.mesh.vertices[third_index].x,
                       .y = roof.mesh.vertices[third_index].y,
                       .z = roof.mesh.vertices[third_index].z + base_z},
            };
            const auto plane_distance = [&](Point3 point) {
                return section_cross(direction, Point2{
                    .x = point.x - section_start.x,
                    .y = point.y - section_start.y,
                }) / section_length;
            };
            std::array<double, 3> distances{
                plane_distance(triangle[0]), plane_distance(triangle[1]),
                plane_distance(triangle[2]),
            };
            std::vector<Point3> intersections;
            const auto append_unique = [&](Point3 point) {
                const auto already_present = std::any_of(
                    intersections.begin(), intersections.end(),
                    [&](Point3 existing) {
                        return std::abs(existing.x - point.x) <= 1.0e-6 &&
                            std::abs(existing.y - point.y) <= 1.0e-6 &&
                            std::abs(existing.z - point.z) <= 1.0e-6;
                    });
                if (!already_present) intersections.push_back(point);
            };
            for (const auto& [first_edge, second_edge] :
                 std::array<std::pair<std::size_t, std::size_t>, 3>{
                     std::pair{0U, 1U}, std::pair{1U, 2U}, std::pair{2U, 0U}}) {
                const auto first_distance = distances[first_edge];
                const auto second_distance = distances[second_edge];
                if (std::abs(first_distance) <= 1.0e-8) {
                    append_unique(triangle[first_edge]);
                }
                if ((first_distance < -1.0e-8 && second_distance > 1.0e-8) ||
                    (first_distance > 1.0e-8 && second_distance < -1.0e-8)) {
                    const auto t = first_distance / (first_distance - second_distance);
                    const auto& first = triangle[first_edge];
                    const auto& second = triangle[second_edge];
                    append_unique(Point3{
                        .x = first.x + ((second.x - first.x) * t),
                        .y = first.y + ((second.y - first.y) * t),
                        .z = first.z + ((second.z - first.z) * t),
                    });
                }
            }
            if (intersections.size() < 2) continue;
            std::size_t first = 0;
            std::size_t second = 1;
            auto farthest_distance = -1.0;
            for (std::size_t left = 0; left < intersections.size(); ++left) {
                for (std::size_t right = left + 1; right < intersections.size(); ++right) {
                    const auto distance = std::pow(intersections[right].x - intersections[left].x, 2.0) +
                        std::pow(intersections[right].y - intersections[left].y, 2.0) +
                        std::pow(intersections[right].z - intersections[left].z, 2.0);
                    if (distance > farthest_distance) {
                        farthest_distance = distance;
                        first = left;
                        second = right;
                    }
                }
            }
            const auto triangle_material_index = index / 3;
            const auto material_id = triangle_material_index < roof.mesh.triangle_material_ids.size() &&
                    roof.mesh.triangle_material_ids[triangle_material_index] != 0
                ? roof.mesh.triangle_material_ids[triangle_material_index]
                : fallback_material;
            add_segment(intersections[first], intersections[second], material_id);
        }
        for (std::size_t index = 0; index < segments.size(); ++index) {
            const auto& segment = segments[index];
            append_section_object(
                scene, source_id, ApiElementKind::Roof, roof.level_id, 0,
                make_section_ribbon(segment.start_x, segment.start_z,
                                    segment.end_x, segment.end_z,
                                    segment.material_id),
                {{"section_kind", "RoofSlopeCut"},
                 {"assembly_id", std::to_string(roof.assembly_id)}},
                index);
        }
        return !segments.empty();
    };

    for (const auto& [system_id, system] : document.floor_systems()) {
        append_horizontal_layers(system.boundary_polygon, system_id,
                                 ApiElementKind::FloorSystem, system.level_id,
                                 level_elevation(levels, system.level_id, 0.0),
                                 system.assembly_id, 0, "FloorCut");
    }
    for (const auto& [system_id, system] : document.ceiling_systems()) {
        append_horizontal_layers(
            system.boundary_polygon, system_id, ApiElementKind::CeilingSystem,
            system.level_id,
            level_elevation(levels, system.level_id, 0.0) +
                system.height_offset_meters,
            system.assembly_id, 0, "CeilingCut");
    }
    for (const auto& element : document.elements()) {
        if (const auto* wall = element.wall()) {
            const auto wall_direction = Point2{.x = wall->axis.end.x - wall->axis.start.x, .y = wall->axis.end.y - wall->axis.start.y};
            double section_parameter = 0.0;
            double wall_parameter = 0.0;
            const auto layers = section_wall_layers(document, *wall);
            const auto base_z = resolved_wall_base_elevation(*wall, levels);
            const auto height = resolved_wall_height(*wall, levels);
            const auto total_thickness = std::accumulate(layers.begin(), layers.end(), 0.0, [](double value, const auto& layer) { return value + layer.thickness_meters; });
            const auto wall_length = std::sqrt(section_dot(wall_direction, wall_direction));
            auto add_wall_layers = [&](double center,
                                       double width,
                                       const tbe::core::HostedOpening* opening) {
                auto cursor = center - width * 0.5;
                for (std::size_t index = 0; index < layers.size(); ++index) {
                    const auto next = cursor + layers[index].thickness_meters / std::max(total_thickness, 1.0e-9) * width;
                    const auto append_piece = [&](double z_min, double z_max, std::size_t fragment_index) {
                        if (z_max - z_min <= 1.0e-6) return;
                        std::map<std::string, std::string> metadata{
                            {"section_kind", "WallCut"},
                            {"layer_profile", wall_layer_profile(document, *wall)},
                            {"wall_type_category", wall->wall_type_id == 0 ? "Generic" : wall_type_category_name(document.get_wall_type(wall->wall_type_id)->category)},
                        };
                        if (opening != nullptr) {
                            metadata["section_opening_id"] = std::to_string(opening->element_id);
                        }
                        append_section_object(
                            scene, element.id(), ApiElementKind::Wall,
                            wall->level_id, index,
                            make_section_box(cursor, next, -0.03, 0.03,
                                             z_min, z_max,
                                             layers[index].material_id),
                            std::move(metadata), fragment_index);
                    };
                    if (opening == nullptr) {
                        append_piece(base_z, base_z + height, 0);
                    } else {
                        const auto opening_bottom = std::clamp(
                            base_z + opening->vertical_offset_meters + opening->sill_height_meters,
                            base_z, base_z + height);
                        const auto opening_top = std::clamp(
                            opening_bottom + opening->height_meters,
                            base_z, base_z + height);
                        append_piece(base_z, opening_bottom, 0);
                        append_piece(opening_top, base_z + height, 1);
                    }
                    cursor = next;
                }
            };
            if (section_line_intersection(section_start, direction, wall->axis.start, wall_direction, section_parameter, wall_parameter) && section_parameter >= -1.0e-6 && section_parameter <= 1.0 + 1.0e-6 && wall_parameter >= -1.0e-6 && wall_parameter <= 1.0 + 1.0e-6) {
                const auto station = wall_parameter * wall_length;
                const tbe::core::HostedOpening* opening_at_cut = nullptr;
                for (const auto& opening : wall->openings) {
                    const auto opening_start = opening.offset_meters - (opening.width_meters * 0.5);
                    const auto opening_end = opening.offset_meters + (opening.width_meters * 0.5);
                    if (station >= opening_start - 1.0e-6 &&
                        station <= opening_end + 1.0e-6) {
                        opening_at_cut = &opening;
                        break;
                    }
                }
                add_wall_layers(section_parameter * section_length,
                                total_thickness, opening_at_cut);
            } else if (std::abs(section_cross(direction, Point2{.x = wall->axis.start.x - section_start.x, .y = wall->axis.start.y - section_start.y})) <= wall->thickness_meters * section_length) {
                const auto a = section_dot(Point2{.x = wall->axis.start.x - section_start.x, .y = wall->axis.start.y - section_start.y}, unit);
                const auto b = section_dot(Point2{.x = wall->axis.end.x - section_start.x, .y = wall->axis.end.y - section_start.y}, unit);
                auto cursor = std::min(a, b);
                const auto end_cursor = std::max(a, b);
                for (std::size_t index = 0; index < layers.size(); ++index) {
                    const auto next = cursor + layers[index].thickness_meters / std::max(total_thickness, 1.0e-9) * (end_cursor - std::min(a, b));
                    append_section_object(scene, element.id(), ApiElementKind::Wall, wall->level_id, index, make_section_box(cursor, next, -0.03, 0.03, base_z, base_z + height, layers[index].material_id), {{"section_kind", "WallAlong"}, {"layer_profile", wall_layer_profile(document, *wall)}});
                    cursor = next;
                }
            }
        } else if (const auto* slab = element.slab()) {
            const auto intervals = polygon_intervals(slab->boundary_polygon);
            if (intervals.empty()) continue;
            std::vector<tbe::core::WallAssemblyLayer> layers;
            if (slab->assembly_id != 0) {
                if (const auto* assembly = document.get_layered_assembly(slab->assembly_id)) layers = assembly->layers;
            }
            if (layers.empty()) layers.push_back(tbe::core::WallAssemblyLayer{.material_id = slab->material_id, .thickness_meters = slab->thickness_meters});
            const auto slab_base = level_elevation(levels, slab->level_id, 0.0) + slab->elevation_offset_meters;
            auto z = slab_base;
            for (std::size_t index = 0; index < layers.size(); ++index) {
                const auto next_z = z + layers[index].thickness_meters;
                for (std::size_t interval_index = 0;
                     interval_index < intervals.size(); ++interval_index) {
                    const auto [slab_area_start, slab_area_end] = intervals[interval_index];
                    append_section_object(scene, element.id(), ApiElementKind::Slab, slab->level_id, index, make_section_box(slab_area_start, slab_area_end, -0.03, 0.03, z, next_z, layers[index].material_id), {{"section_kind", "SlabCut"}, {"layer_thickness_meters", std::to_string(layers[index].thickness_meters)}, {"assembly_id", std::to_string(slab->assembly_id)}}, interval_index);
                }
                z = next_z;
            }
        } else if (const auto* roof = element.roof()) {
            const auto has_sloped_profile =
                roof->roof_type != tbe::core::RoofType::Flat &&
                append_sloped_roof_cut(*roof, element.id());
            if (!has_sloped_profile) {
                append_horizontal_layers(
                    roof->boundary_polygon, element.id(), ApiElementKind::Roof,
                    roof->level_id, level_elevation(levels, roof->level_id, 0.0),
                    roof->assembly_id, roof->material_id, "RoofCut");
            }
        }
    }
    scene.object_count = scene.objects.size();
    return scene;
}

RenderSceneDTO build_render_scene(
    const Document& document,
    const std::set<ElementId>* visible_level_ids = nullptr,
    RenderSceneDetail detail = RenderSceneDetail::Exact,
    RenderSceneStage stage = RenderSceneStage::Full
) {
    RenderSceneDTO scene;
    scene.scene_version = 2;
    scene.units = "meters";
    scene.coordinate_system = "X/Y plan, Z up";

    const auto elevations = level_elevation_map(document);

    const auto mesh_for_render = [&](const tbe::core::MeshBuffer& mesh, double z_offset, const Element& owner) {
        return mesh_dto_from_mesh_buffer(
            mesh,
            z_offset,
            interactive_triangle_budget(owner, mesh, detail));
    };

    auto append_object = [&](RenderSceneObjectDTO object, const Element* source_element = nullptr) {
        if (visible_level_ids != nullptr && !visible_level_ids->contains(object.level_id.value)) {
            const auto host_level = object.metadata.find("host_render_level_id");
            if (host_level == object.metadata.end() ||
                !visible_level_ids->contains(static_cast<ElementId>(std::stoull(host_level->second)))) {
                return;
            }
        }
        if (!render_scene_stage_includes_kind(stage, object.kind)) {
            return;
        }
        const auto* source = source_element != nullptr ? source_element : document.find_ptr(object.element_id.value);
        if (source != nullptr) {
            for (const auto& [key, value] : source->metadata()) {
                object.metadata[key] = value.value;
                const auto property_key = "property." + key;
                object.metadata[property_key] = value.value;
                object.metadata[property_key + ".type"] = std::to_string(static_cast<int>(value.kind));
                if (!value.unit.empty()) object.metadata[property_key + ".unit"] = value.unit;
            }
            const auto mat_name_it = source->metadata().find("material_name");
            if (mat_name_it != source->metadata().end() && !mat_name_it->second.value.empty()) {
                object.material_category = mat_name_it->second.value;
            }
            const auto mat_color_it = source->metadata().find("material_color");
            if (mat_color_it != source->metadata().end() && !mat_color_it->second.value.empty()) {
                object.metadata["material_color"] = mat_color_it->second.value;
            }
            const auto mat_id_it = source->metadata().find("material_id");
            if (mat_id_it != source->metadata().end() && !mat_id_it->second.value.empty()) {
                object.metadata["material_id"] = mat_id_it->second.value;
            }
        }
        if (object.mesh.positions.empty() || object.mesh.indices.empty()) {
            return;
        }
        for (const auto& point : object.mesh.positions) {
            if (!is_finite_vec3(point)) {
                return;
            }
        }
        scene.vertex_count += object.mesh.positions.size();
        scene.index_count += object.mesh.indices.size();
        scene.objects.push_back(std::move(object));
    };

    for (const auto& element : document.elements()) {
        if (const auto* level = element.level(); level != nullptr) {
            scene.levels.push_back(RenderSceneLevelDTO{
                .level_id = to_id(element.id()),
                .name = level->name,
                .elevation_meters = level->elevation_meters,
                .default_wall_height_meters = level->default_wall_height_meters,
            });
        }
    }

    for (const auto& [material_id, material] : document.materials()) {
        scene.materials.push_back(RenderSceneMaterialDTO{
            .id = to_id(material_id),
            .name = material.name,
            .category = to_api_material_category(material.category),
            .display_color = material.display_color,
        });
    }

    for (const auto& [wall_type_id, wall_type] : document.wall_types()) {
        RenderSceneWallTypeDTO dto{
            .id = to_id(wall_type_id),
            .name = wall_type.name,
            .category = to_api_wall_type_category(wall_type.category),
            .total_thickness_meters = std::accumulate(
                wall_type.layers.begin(),
                wall_type.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = wall_type.core_start_layer,
            .core_end_layer = wall_type.core_end_layer,
        };
        dto.layers.reserve(wall_type.layers.size());
        for (const auto& layer : wall_type.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.wall_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Floor) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = floor_surface_key(document, &assembly),
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.floor_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Roof) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = "roof",
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.roof_types.push_back(std::move(dto));
    }

    for (const auto& [assembly_id, assembly] : document.layered_assemblies()) {
        if (assembly.kind != tbe::core::LayeredAssemblyKind::Stair) continue;
        RenderSceneFloorTypeDTO dto{
            .id = to_id(assembly_id),
            .name = assembly.name,
            .surface_key = "stair",
            .total_thickness_meters = std::accumulate(
                assembly.layers.begin(),
                assembly.layers.end(),
                0.0,
                [](double total, const auto& layer) {
                    return total + layer.thickness_meters;
                }),
            .core_start_layer = assembly.core_start_layer,
            .core_end_layer = assembly.core_end_layer,
        };
        dto.layers.reserve(assembly.layers.size());
        for (const auto& layer : assembly.layers) {
            dto.layers.push_back(RenderSceneWallLayerDTO{
                .material_id = to_id(layer.material_id),
                .thickness_meters = layer.thickness_meters,
                .function = to_api_layer_function(layer.function),
                .priority = layer.priority,
                .structural = layer.structural,
                .side = to_api_layer_side(layer.side),
                .wraps_openings = layer.wraps_openings,
                .wraps_ends = layer.wraps_ends,
            });
        }
        scene.stair_types.push_back(std::move(dto));
    }

    // Default template guidance: two perpendicular cuts through the model
    // center are visible immediately in plan. The actual section scene is
    // generated only when the user requests one.
    double min_x = std::numeric_limits<double>::max();
    double min_y = std::numeric_limits<double>::max();
    double max_x = std::numeric_limits<double>::lowest();
    double max_y = std::numeric_limits<double>::lowest();
    for (const auto& element : document.elements()) {
        if (const auto* wall = element.wall()) {
            for (const auto& point : wall_centerline_points(*wall)) {
                min_x = std::min(min_x, point.x);
                min_y = std::min(min_y, point.y);
                max_x = std::max(max_x, point.x);
                max_y = std::max(max_y, point.y);
            }
        }
    }
    if (min_x <= max_x && min_y <= max_y) {
        const auto center_x = (min_x + max_x) * 0.5;
        const auto center_y = (min_y + max_y) * 0.5;
        // Let every default cut overrun the building shell. Besides matching
        // Revit's readable section-marker convention, this keeps exterior
        // wall intersections safely inside the finite section segment.
        const auto span = std::max(max_x - min_x, max_y - min_y);
        const auto margin = std::max(1.0, span * 0.08);
        scene.sections.push_back(RenderSceneSectionDTO{.name = "Section A", .start = {.x = min_x - margin, .y = center_y}, .end = {.x = max_x + margin, .y = center_y}});
        scene.sections.push_back(RenderSceneSectionDTO{.name = "Section B", .start = {.x = center_x, .y = min_y - margin}, .end = {.x = center_x, .y = max_y + margin}});
    }

    for (const auto& element : document.elements()) {
        if (const auto* wall = element.wall(); wall != nullptr) {
            const auto base_elevation = resolved_wall_base_elevation(*wall, elevations);
            const auto layer_profile = wall_layer_profile(document, *wall);
            const auto* wall_type = wall->wall_type_id == 0 ? nullptr : document.get_wall_type(wall->wall_type_id);
            const auto* wall_assembly = wall->assembly_id == 0
                ? nullptr
                : document.get_layered_assembly(wall->assembly_id);
            bool is_glass = document.wall_uses_glass(*wall);
            if (!is_glass && wall_type != nullptr) {
                std::string tn = wall_type->name;
                for (char& c : tn) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
                if (tn.find("glass") != std::string::npos || tn.find("shisha") != std::string::npos ||
                    tn.find("curtain") != std::string::npos || tn.find("vitraj") != std::string::npos ||
                    tn.find("oyna") != std::string::npos) {
                    is_glass = true;
                }
            }
            if (!is_glass && wall_assembly != nullptr) {
                std::string an = wall_assembly->name;
                for (char& c : an) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
                if (an.find("glass") != std::string::npos || an.find("shisha") != std::string::npos ||
                    an.find("curtain") != std::string::npos || an.find("vitraj") != std::string::npos ||
                    an.find("oyna") != std::string::npos) {
                    is_glass = true;
                }
            }
            if (!is_glass && (layer_profile.find("Glass") != std::string::npos || layer_profile.find("glass") != std::string::npos ||
                              layer_profile.find("Shisha") != std::string::npos || layer_profile.find("shisha") != std::string::npos)) {
                is_glass = true;
            }
            auto wall_object = make_object_dto(
                element.id(),
                ApiElementKind::Wall,
                wall->level_id,
                element.revision(),
                mesh_for_render(wall->geometry.mesh, base_elevation, element),
                is_glass ? "glass" : material_category_name(ApiElementKind::Wall),
                {
                    {"start_x", std::to_string(wall->axis.start.x)},
                    {"start_y", std::to_string(wall->axis.start.y)},
                    {"end_x", std::to_string(wall->axis.end.x)},
                    {"end_y", std::to_string(wall->axis.end.y)},
                    // Keep Inspector geometry derived from the same semantic
                    // centerline that owns hosted openings.  For an arc this
                    // is the true arc length, not the endpoint chord.
                    {"length_meters", std::to_string(wall->arc.has_value()
                        ? std::abs(wall->arc->radius_meters * wall->arc->sweep_radians)
                        : std::hypot(
                            wall->axis.end.x - wall->axis.start.x,
                            wall->axis.end.y - wall->axis.start.y))},
                    {"thickness_meters", std::to_string(wall->thickness_meters)},
                    {"assembly_id", std::to_string(wall->assembly_id)},
                    {"wall_type_id", std::to_string(wall->wall_type_id)},
                    {"wall_type_name", wall_type != nullptr
                        ? wall_type->name
                        : wall_assembly != nullptr ? wall_assembly->name : "Generic Wall"},
                    {"wall_type_category", wall_type != nullptr
                        ? wall_type_category_name(wall_type->category)
                        : "Generic"},
                    {"height_meters", std::to_string(resolved_wall_height(*wall, elevations))},
                    {"base_level_id", std::to_string(wall->base_level_id)},
                    {"top_level_id", std::to_string(wall->top_level_id)},
                    {"base_offset_meters", std::to_string(wall->base_offset_meters)},
                    {"top_offset_meters", std::to_string(wall->top_offset_meters)},
                    {"height_mode", wall->height_mode == tbe::core::WallHeightMode::TopLevel ? "TopLevel" : "Unconnected"},
                    {"level_locked", "true"},
                    {"is_glass", is_glass ? "true" : "false"},
                    {"layer_profile", layer_profile},
                    {"profile_corners", wall_profile_corners(*wall)},
                    {"curve_kind", wall->arc.has_value() ? "arc" : "straight"},
                    {"curve_points", wall_centerline_points_string(*wall)},
                    {"curve_center_x", wall->arc.has_value() ? std::to_string(wall->arc->center.x) : std::string{}},
                    {"curve_center_y", wall->arc.has_value() ? std::to_string(wall->arc->center.y) : std::string{}},
                    {"curve_radius_meters", wall->arc.has_value() ? std::to_string(wall->arc->radius_meters) : std::string{}},
                    {"curve_start_angle_radians", wall->arc.has_value() ? std::to_string(wall->arc->start_angle_radians) : std::string{}},
                    {"curve_sweep_radians", wall->arc.has_value() ? std::to_string(wall->arc->sweep_radians) : std::string{}},
                    {"disallow_join_start", wall->disallow_join_start ? "true" : "false"},
                    {"disallow_join_end", wall->disallow_join_end ? "true" : "false"},
                }
            );
            wall_object.feature_edges = wall_feature_edges(*wall, base_elevation);
            append_object(std::move(wall_object), &element);
            for (const auto& opening : wall->openings) {
                // Structural voids cut the host wall geometry but the cutter
                // (column/beam) is rendered once as its own authoritative
                // object. Never emit a duplicate selectable opening object.
                if (opening.kind == tbe::core::OpeningKind::StructuralVoid) continue;
                const auto opening_kind = opening.kind == tbe::core::OpeningKind::Door ? ApiElementKind::Door : ApiElementKind::Window;
                // Do not build opening meshes that the current startup stage
                // will immediately discard. Large projects request these in
                // the dedicated Openings stage, which keeps the structural
                // first frame cheap without changing the source document.
                if (!render_scene_stage_includes_kind(stage, opening_kind)) continue;
                const auto* opening_element = document.find_ptr(opening.element_id);
                const auto opening_level_id =
                    opening_element != nullptr && opening_element->door() != nullptr
                        ? opening_element->door()->level_id
                        : (opening_element != nullptr && opening_element->window() != nullptr
                               ? opening_element->window()->level_id
                               : wall->level_id);
                const auto opening_locked = opening_element != nullptr && opening_element->door() != nullptr
                    ? opening_element->door()->level_locked
                    : (opening_element != nullptr && opening_element->window() != nullptr ? opening_element->window()->level_locked : true);
                const auto opening_level_offset = opening_element != nullptr && opening_element->door() != nullptr
                    ? opening_element->door()->level_offset_meters
                    : (opening_element != nullptr && opening_element->window() != nullptr
                           ? opening_element->window()->level_offset_meters
                           : 0.0);
                // Hosted door/window geometry is parametric. Always rebuild
                // the lightweight panel from the authoritative opening
                // dimensions so legacy/imported meshes cannot keep an old
                // height or sill after the Inspector changes it.
                std::vector<RenderSceneFeatureEdgeDTO> opening_edges;
                std::vector<RenderSceneFeatureEdgeDTO> glass_edges;
                RenderSceneMeshDTO glass_mesh;
                const auto is_window = opening.kind == tbe::core::OpeningKind::Window;
                const auto opening_mesh = make_opening_mesh(
                    *wall,
                    opening,
                    base_elevation,
                    &opening_edges,
                    is_window ? &glass_mesh : nullptr,
                    is_window ? &glass_edges : nullptr
                );
                std::string opening_material = is_window
                    ? "window_frame"
                    : material_category_name(opening_kind);
                const auto host_op_mat = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_name");
                if (host_op_mat != element.metadata().end() && !host_op_mat->second.value.empty()) {
                    opening_material = host_op_mat->second.value;
                }
                const auto host_op_color = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_color");
                const auto host_op_id = element.metadata().find("opening." + std::to_string(opening.element_id) + ".material_id");
                std::map<std::string, std::string> opening_meta = {
                    {"host_wall_id", std::to_string(element.id())},
                    {"host_render_level_id", std::to_string(wall->level_id)},
                    {"offset_meters", std::to_string(opening.offset_meters)},
                    {"width_meters", std::to_string(opening.width_meters)},
                    {"height_meters", std::to_string(opening.height_meters)},
                    {"sill_height_meters", std::to_string(opening.sill_height_meters)},
                    {"vertical_offset_meters", std::to_string(opening.vertical_offset_meters)},
                    {"level_offset_meters", std::to_string(opening_level_offset)},
                    {"level_locked", opening_locked ? "true" : "false"},
                };
                if (host_op_mat != element.metadata().end()) opening_meta["material_name"] = host_op_mat->second.value;
                if (host_op_color != element.metadata().end()) opening_meta["material_color"] = host_op_color->second.value;
                if (host_op_id != element.metadata().end()) opening_meta["material_id"] = host_op_id->second.value;

                auto opening_object = make_object_dto(
                    opening.element_id,
                    opening_kind,
                    opening_level_id,
                    element.revision(),
                    std::move(opening_mesh),
                    opening_material,
                    std::move(opening_meta)
                );
                opening_object.feature_edges = std::move(opening_edges);
                append_object(std::move(opening_object), opening_element);

                if (!glass_mesh.positions.empty()) {
                    constexpr std::uint64_t kVirtualOpeningGlassTag = 0x4000000000000000ULL;
                    const auto glass_id = kVirtualOpeningGlassTag | (static_cast<std::uint64_t>(opening.element_id) << 16) | 1ULL;
                    auto glass_object = make_object_dto(
                        glass_id,
                        opening_kind,
                        opening_level_id,
                        element.revision(),
                        std::move(glass_mesh),
                        "glass",
                        {
                            {"host_wall_id", std::to_string(element.id())},
                            {"host_render_level_id", std::to_string(wall->level_id)},
                            {"parent_element_id", std::to_string(opening.element_id)},
                            {"sub_part", "glazing"},
                            {"offset_meters", std::to_string(opening.offset_meters)},
                            {"width_meters", std::to_string(opening.width_meters)},
                            {"height_meters", std::to_string(opening.height_meters)},
                            {"sill_height_meters", std::to_string(opening.sill_height_meters)},
                            {"vertical_offset_meters", std::to_string(opening.vertical_offset_meters)},
                            {"level_offset_meters", std::to_string(opening_level_offset)},
                            {"level_locked", opening_locked ? "true" : "false"},
                        }
                    );
                    glass_object.feature_edges = std::move(glass_edges);
                    append_object(std::move(glass_object), opening_element);
                }
            }
            continue;
        }
        if (const auto* room = element.room(); room != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Room)) continue;
            const auto& polygon = room->interior_boundary_polygon.empty()
                ? room->centerline_boundary_polygon
                : room->interior_boundary_polygon;
            if (polygon.size() >= 3) {
                const auto elevation = level_elevation(elevations, room->level_id, 0.0);
                auto boundary_ids = std::string{};
                for (std::size_t index = 0; index < room->boundary_wall_ids.size(); ++index) {
                    if (index != 0) boundary_ids += ',';
                    boundary_ids += std::to_string(room->boundary_wall_ids[index]);
                }
                auto boundary_polygon = std::string{};
                for (std::size_t index = 0; index < polygon.size(); ++index) {
                    if (index != 0) boundary_polygon += ';';
                    boundary_polygon += std::to_string(polygon[index].x) + ',' +
                        std::to_string(polygon[index].y);
                }
                const auto area = room->interior_area_square_meters > 0.0
                    ? room->interior_area_square_meters
                    : room->centerline_area_square_meters;
                const auto perimeter = room->interior_perimeter_meters > 0.0
                    ? room->interior_perimeter_meters
                    : room->centerline_perimeter_meters;
                const auto raw_name = element.name();
                const auto room_name = raw_name.empty()
                    ? ("Room " + std::to_string(element.id()))
                    : std::string(raw_name);
                const auto num_it = element.metadata().find("room_number");
                const auto room_number = num_it != element.metadata().end() && !num_it->second.value.empty()
                    ? num_it->second.value
                    : std::to_string(element.id());

                double room_height = 3.0;
                const auto* lvl_elem = document.find_ptr(room->level_id);
                if (lvl_elem != nullptr && lvl_elem->level() != nullptr) {
                    room_height = lvl_elem->level()->default_wall_height_meters;
                }
                if (!room->boundary_wall_ids.empty()) {
                    if (const auto* w_elem = document.find_ptr(room->boundary_wall_ids.front())) {
                        if (const auto* w = w_elem->wall()) {
                            room_height = resolved_wall_height(*w, elevations);
                        }
                    }
                }
                const auto volume = area * room_height;

                append_object(make_object_dto(
                    element.id(),
                    ApiElementKind::Room,
                    room->level_id,
                    element.revision(),
                    make_flat_polygon_mesh(polygon, elevation + 0.01, 0.01),
                    material_category_name(ApiElementKind::Room),
                    {
                        {"boundary_wall_ids", boundary_ids},
                        {"boundary_polygon", boundary_polygon},
                        {"area_m2", std::to_string(area)},
                        {"perimeter_m", std::to_string(perimeter)},
                        {"height_m", std::to_string(room_height)},
                        {"volume_m3", std::to_string(volume)},
                        {"room_name", room_name},
                        {"name", room_name},
                        {"room_number", room_number},
                    }
                ), &element);
            }
            continue;
        }
        if (const auto* slab = element.slab(); slab != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Slab)) continue;
            const auto elevation = level_elevation(elevations, slab->level_id, 0.0) + slab->elevation_offset_meters;
            const auto* assembly = slab->assembly_id == 0
                ? nullptr
                : document.get_layered_assembly(slab->assembly_id);
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Slab,
                slab->level_id,
                element.revision(),
                mesh_for_render(slab->mesh, level_elevation(elevations, slab->level_id, 0.0), element),
                material_category_name(ApiElementKind::Slab),
                {
                    {"elevation_offset_meters", std::to_string(slab->elevation_offset_meters)},
                    {"assembly_id", std::to_string(slab->assembly_id)},
                    {"floor_type", floor_surface_key(document, assembly, slab->material_id)},
                    {"floor_type_name", assembly == nullptr ? "Generic Floor" : assembly->name},
                    {"footprint_points", polygon_points_string(slab->boundary_polygon)},
                }
            ), &element);
            (void)elevation;
            continue;
        }
        if (const auto* roof = element.roof(); roof != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Roof)) continue;
            const auto roof_base_elevation = level_elevation(elevations, roof->level_id, 0.0);
            auto roof_object = make_object_dto(
                element.id(),
                ApiElementKind::Roof,
                roof->level_id,
                element.revision(),
                mesh_for_render(roof->mesh, roof_base_elevation, element),
                material_category_name(ApiElementKind::Roof),
                {
                    {"assembly_id", std::to_string(roof->assembly_id)},
                    {"material_id", std::to_string(roof->material_id)},
                    {"roof_type_name", roof->assembly_id == 0
                        ? "Generic Roof"
                        : document.get_layered_assembly(roof->assembly_id) != nullptr
                            ? document.get_layered_assembly(roof->assembly_id)->name
                            : "Generic Roof"},
                    {"roof_type", roof->roof_type == tbe::core::RoofType::SimpleGable
                        ? "SimpleGable"
                        : roof->roof_type == tbe::core::RoofType::AutoFootprint ? "AutoFootprint" : "Flat"},
                    {"slope_degrees", roof->slope_degrees.has_value() ? std::to_string(*roof->slope_degrees) : ""},
                    {"overhang_meters", roof->overhang_meters.has_value() ? std::to_string(*roof->overhang_meters) : ""},
                    {"footprint_points", polygon_points_string(roof->boundary_polygon)},
                }
            );
            roof_object.feature_edges = roof_feature_edges(*roof, roof_base_elevation);
            append_object(std::move(roof_object), &element);
            continue;
        }
        if (const auto* column = element.column(); column != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Column)) continue;
            std::string column_mat = material_category_name(ApiElementKind::Column);
            if (column->material_id != 0) {
                if (const auto* mat = document.get_material(column->material_id)) {
                    column_mat = mat->category == tbe::core::MaterialCategory::Glass ? "glass" : "structural";
                }
            }
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Column,
                column->level_id,
                element.revision(),
                mesh_for_render(column->mesh, level_elevation(elevations, column->level_id, 0.0), element),
                column_mat,
                {
                    {"position_x", std::to_string(column->position.x)},
                    {"position_y", std::to_string(column->position.y)},
                    {"width_meters", std::to_string(column->width_meters)},
                    {"depth_meters", std::to_string(column->depth_meters)},
                    {"height_meters", std::to_string(column->height_meters)},
                    {"level_locked", "true"},
                }
            ), &element);
            continue;
        }
        if (const auto* beam = element.beam(); beam != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Beam)) continue;
            std::string beam_mat = material_category_name(ApiElementKind::Beam);
            if (beam->material_id != 0) {
                if (const auto* mat = document.get_material(beam->material_id)) {
                    beam_mat = mat->category == tbe::core::MaterialCategory::Glass ? "glass" : "structural";
                }
            }
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Beam,
                beam->level_id,
                element.revision(),
                mesh_for_render(beam->mesh, level_elevation(elevations, beam->level_id, 0.0), element),
                beam_mat
            ), &element);
            continue;
        }
        if (const auto* stair = element.stair(); stair != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Stair)) continue;
            std::string path_points;
            for (std::size_t point_index = 0; point_index < stair->path_points.size(); ++point_index) {
                if (point_index != 0) path_points += ';';
                path_points += std::to_string(stair->path_points[point_index].x);
                path_points += ',';
                path_points += std::to_string(stair->path_points[point_index].y);
            }
            const auto* assembly = stair->assembly_id == 0 ? nullptr : document.get_layered_assembly(stair->assembly_id);
            const std::string stair_type_name = assembly != nullptr ? assembly->name : "Monolithic Stair";
            const auto base_elevation = level_elevation(elevations, stair->base_level_id, 0.0);
            auto stair_object = make_object_dto(
                element.id(),
                ApiElementKind::Stair,
                stair->base_level_id,
                element.revision(),
                mesh_for_render(stair->mesh, base_elevation, element),
                material_category_name(ApiElementKind::Stair),
                {
                    {"base_level_id", std::to_string(stair->base_level_id)},
                    {"top_level_id", std::to_string(stair->top_level_id)},
                    {"width_meters", std::to_string(stair->width_meters)},
                    {"total_rise_meters", std::to_string(stair->total_rise_meters)},
                    {"total_run_meters", std::to_string(stair->total_run_meters)},
                    {"riser_count", std::to_string(stair->riser_count)},
                    {"tread_count", std::to_string(stair->tread_count)},
                    {"assembly_id", std::to_string(stair->assembly_id)},
                    {"stair_type_name", stair_type_name},
                    {"layout_kind", std::to_string(static_cast<int>(stair->layout_kind))},
                    {"landing_depth_meters", std::to_string(stair->landing_depth_meters)},
                    {"railing_enabled", stair->railing_enabled ? "true" : "false"},
                    {"path_points", path_points},
                    {"level_locked", "true"},
                }
            );
            stair_object.feature_edges = stair_feature_edges(*stair, assembly, base_elevation);
            append_object(std::move(stair_object), &element);
            continue;
        }
        if (const auto* proxy = element.proxy(); proxy != nullptr) {
            if (!render_scene_stage_includes_kind(stage, ApiElementKind::Proxy)) continue;
            if (is_runtime_hidden_ifc_proxy(element, detail)) continue;
            const auto elevation = level_elevation(elevations, proxy->level_id, 0.0);
            // Small exact IFC detail stays visually faithful. The interactive
            // mesh_for_render path applies the deterministic triangle budget;
            // replacing it with a generic box was cheap but made furniture and
            // fixtures read as a wireframe cage. Only true fallback proxies
            // (with no source mesh) use the selectable envelope.
            auto proxy_mesh = proxy->mesh.vertices.empty() || proxy->mesh.indices.empty()
                ? make_section_box(
                    proxy->position.x - proxy->width_meters * 0.5,
                    proxy->position.x + proxy->width_meters * 0.5,
                    proxy->position.y - proxy->depth_meters * 0.5,
                    proxy->position.y + proxy->depth_meters * 0.5,
                    elevation,
                    elevation + proxy->height_meters,
                    0)
                : mesh_for_render(proxy->mesh, elevation, element);
            append_object(make_object_dto(
                element.id(),
                ApiElementKind::Proxy,
                proxy->level_id,
                element.revision(),
                std::move(proxy_mesh),
                material_category_name(ApiElementKind::Proxy),
                {
                    {"name", std::string(element.name())},
                    {"element_name", std::string(element.name())},
                    {"position_x", std::to_string(proxy->position.x)},
                    {"position_y", std::to_string(proxy->position.y)},
                    {"width_meters", std::to_string(proxy->width_meters)},
                    {"depth_meters", std::to_string(proxy->depth_meters)},
                    {"height_meters", std::to_string(proxy->height_meters)},
                    {"level_locked", "true"},
                    {"ifc_proxy", "true"},
                    // Keep the source entity at the render/cache boundary.
                    // In particular, a CAD import can be a single
                    // IFCBUILDINGELEMENTPROXY that needs part-level touch
                    // targets even though the source has no Door/Window IDs.
                    {"ifc_entity", std::string(ifc_entity_type(element))},
                }
            ), &element);
        }
    }

    for (const auto& [system_id, system] : document.floor_systems()) {
        if (!render_scene_stage_includes_kind(stage, ApiElementKind::FloorSystem)) continue;
        const auto elevation = level_elevation(elevations, system.level_id, 0.0);
        const auto* assembly = system.assembly_id == 0
            ? nullptr
            : document.get_layered_assembly(system.assembly_id);
        auto mesh = make_flat_polygon_mesh(system.boundary_polygon, elevation, 0.02);
        append_object(make_object_dto(
            system_id,
            ApiElementKind::FloorSystem,
            system.level_id,
            system.dirty ? 0 : 1,
            std::move(mesh),
            material_category_name(ApiElementKind::FloorSystem),
            {{"assembly_id", std::to_string(system.assembly_id)},
             {"floor_type", floor_surface_key(document, assembly)},
             {"floor_type_name", assembly == nullptr ? "Generic Floor" : assembly->name},
             {"footprint_points", polygon_points_string(system.boundary_polygon)},
             {"stair_opening_count", std::to_string(system.stair_opening_ids.size())}}
        ));
    }

    for (const auto& [system_id, system] : document.ceiling_systems()) {
        if (!render_scene_stage_includes_kind(stage, ApiElementKind::CeilingSystem)) continue;
        const auto elevation = level_elevation(elevations, system.level_id, 0.0) + system.height_offset_meters;
        auto mesh = make_flat_polygon_mesh(system.boundary_polygon, elevation, 0.02);
        append_object(make_object_dto(
            system_id,
            ApiElementKind::CeilingSystem,
            system.level_id,
            system.dirty ? 0 : 1,
            std::move(mesh),
            material_category_name(ApiElementKind::CeilingSystem),
            {{"assembly_id", std::to_string(system.assembly_id)},
             {"footprint_points", polygon_points_string(system.boundary_polygon)},
             {"stair_opening_count", std::to_string(system.stair_opening_ids.size())}}
        ));
    }

    scene.object_count = scene.objects.size();
    return scene;
}

std::string api_kind_json_name(ApiElementKind kind) {
    return api_kind_name(kind);
}

std::string render_scene_to_json(const RenderSceneDTO& scene) {
    std::ostringstream out;
    out << '{';
    out << "\"scene_version\":" << scene.scene_version << ',';
    out << "\"units\":\"" << escape_json(scene.units) << "\",";
    out << "\"coordinate_system\":\"" << escape_json(scene.coordinate_system) << "\",";
    out << "\"object_count\":" << scene.object_count << ',';
    out << "\"vertex_count\":" << scene.vertex_count << ',';
    out << "\"index_count\":" << scene.index_count << ',';
    out << "\"levels\":[";
    for (std::size_t index = 0; index < scene.levels.size(); ++index) {
        if (index != 0) {
            out << ',';
        }
        const auto& level = scene.levels[index];
        out << "{\"level_id\":" << level.level_id.value
            << ",\"name\":\"" << escape_json(level.name) << "\""
            << ",\"elevation_meters\":" << safe_value(level.elevation_meters)
            << ",\"default_wall_height_meters\":" << safe_value(level.default_wall_height_meters)
            << "}";
    }
    out << "],";
    out << "\"materials\":[";
    for (std::size_t index = 0; index < scene.materials.size(); ++index) {
        if (index != 0) out << ',';
        const auto& material = scene.materials[index];
        out << "{\"id\":" << material.id.value
            << ",\"name\":\"" << escape_json(material.name) << "\""
            << ",\"category\":\"" << static_cast<int>(material.category) << "\""
            << ",\"display_color\":\"" << escape_json(material.display_color) << "\"}";
    }
    out << "],\"wall_types\":[";
    for (std::size_t index = 0; index < scene.wall_types.size(); ++index) {
        if (index != 0) out << ',';
        const auto& wall_type = scene.wall_types[index];
        out << "{\"id\":" << wall_type.id.value
            << ",\"name\":\"" << escape_json(wall_type.name) << "\""
            << ",\"category\":\"" << wall_type_category_name(
                wall_type.category == ApiWallTypeCategory::Interior
                    ? tbe::core::WallTypeCategory::Interior
                    : wall_type.category == ApiWallTypeCategory::Exterior
                        ? tbe::core::WallTypeCategory::Exterior
                        : tbe::core::WallTypeCategory::Generic) << "\""
            << ",\"total_thickness_meters\":" << safe_value(wall_type.total_thickness_meters)
            << ",\"core_start_layer\":" << wall_type.core_start_layer
            << ",\"core_end_layer\":" << wall_type.core_end_layer
            << ",\"layers\":[";
        for (std::size_t layer_index = 0; layer_index < wall_type.layers.size(); ++layer_index) {
            if (layer_index != 0) out << ',';
            const auto& layer = wall_type.layers[layer_index];
            out << "{\"material_id\":" << layer.material_id.value
                << ",\"thickness_meters\":" << safe_value(layer.thickness_meters)
                << ",\"function\":" << static_cast<int>(layer.function)
                << ",\"priority\":" << layer.priority
                << ",\"structural\":" << (layer.structural ? "true" : "false")
                << ",\"side\":" << static_cast<int>(layer.side)
                << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false")
                << "}";
        }
        out << "]}";
    }
    out << "],\"floor_types\":[";
    for (std::size_t index = 0; index < scene.floor_types.size(); ++index) {
        if (index != 0) out << ',';
        const auto& floor_type = scene.floor_types[index];
        out << "{\"id\":" << floor_type.id.value
            << ",\"name\":\"" << escape_json(floor_type.name) << "\""
            << ",\"surface_key\":\"" << escape_json(floor_type.surface_key) << "\""
            << ",\"total_thickness_meters\":" << safe_value(floor_type.total_thickness_meters)
            << ",\"core_start_layer\":" << floor_type.core_start_layer
            << ",\"core_end_layer\":" << floor_type.core_end_layer
            << ",\"layers\":[";
        for (std::size_t layer_index = 0; layer_index < floor_type.layers.size(); ++layer_index) {
            if (layer_index != 0) out << ',';
            const auto& layer = floor_type.layers[layer_index];
            out << "{\"material_id\":" << layer.material_id.value
                << ",\"thickness_meters\":" << safe_value(layer.thickness_meters)
                << ",\"function\":" << static_cast<int>(layer.function)
                << ",\"priority\":" << layer.priority
                << ",\"structural\":" << (layer.structural ? "true" : "false")
                << ",\"side\":" << static_cast<int>(layer.side)
                << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false")
                << "}";
        }
        out << "]}";
    }
    out << "],\"roof_types\":[";
    for (std::size_t index = 0; index < scene.roof_types.size(); ++index) {
        if (index != 0) out << ',';
        const auto& roof_type = scene.roof_types[index];
        out << "{\"id\":" << roof_type.id.value
            << ",\"name\":\"" << escape_json(roof_type.name) << "\""
            << ",\"surface_key\":\"" << escape_json(roof_type.surface_key) << "\""
            << ",\"total_thickness_meters\":" << safe_value(roof_type.total_thickness_meters)
            << ",\"core_start_layer\":" << roof_type.core_start_layer
            << ",\"core_end_layer\":" << roof_type.core_end_layer
            << ",\"layers\":[";
        for (std::size_t layer_index = 0; layer_index < roof_type.layers.size(); ++layer_index) {
            if (layer_index != 0) out << ',';
            const auto& layer = roof_type.layers[layer_index];
            out << "{\"material_id\":" << layer.material_id.value
                << ",\"thickness_meters\":" << safe_value(layer.thickness_meters)
                << ",\"function\":" << static_cast<int>(layer.function)
                << ",\"priority\":" << layer.priority
                << ",\"structural\":" << (layer.structural ? "true" : "false")
                << ",\"side\":" << static_cast<int>(layer.side)
                << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false")
                << "}";
        }
        out << "]}";
    }
    out << "],\"stair_types\":[";
    for (std::size_t index = 0; index < scene.stair_types.size(); ++index) {
        if (index != 0) out << ',';
        const auto& stair_type = scene.stair_types[index];
        out << "{\"id\":" << stair_type.id.value
            << ",\"name\":\"" << escape_json(stair_type.name) << "\""
            << ",\"surface_key\":\"" << escape_json(stair_type.surface_key) << "\""
            << ",\"total_thickness_meters\":" << safe_value(stair_type.total_thickness_meters)
            << ",\"core_start_layer\":" << stair_type.core_start_layer
            << ",\"core_end_layer\":" << stair_type.core_end_layer
            << ",\"layers\":[";
        for (std::size_t layer_index = 0; layer_index < stair_type.layers.size(); ++layer_index) {
            if (layer_index != 0) out << ',';
            const auto& layer = stair_type.layers[layer_index];
            out << "{\"material_id\":" << layer.material_id.value
                << ",\"thickness_meters\":" << safe_value(layer.thickness_meters)
                << ",\"function\":" << static_cast<int>(layer.function)
                << ",\"priority\":" << layer.priority
                << ",\"structural\":" << (layer.structural ? "true" : "false")
                << ",\"side\":" << static_cast<int>(layer.side)
                << ",\"wraps_openings\":" << (layer.wraps_openings ? "true" : "false")
                << ",\"wraps_ends\":" << (layer.wraps_ends ? "true" : "false")
                << "}";
        }
        out << "]}";
    }
    out << "],\"sections\":[";
    for (std::size_t index = 0; index < scene.sections.size(); ++index) {
        if (index != 0) out << ',';
        const auto& section = scene.sections[index];
        out << "{\"name\":\"" << escape_json(section.name) << "\",\"start\":{\"x\":" << safe_value(section.start.x) << ",\"y\":" << safe_value(section.start.y) << "},\"end\":{\"x\":" << safe_value(section.end.x) << ",\"y\":" << safe_value(section.end.y) << "}}";
    }
    out << "],";
    out << "\"objects\":[";
    for (std::size_t object_index = 0; object_index < scene.objects.size(); ++object_index) {
        const auto& object = scene.objects[object_index];
        if (object_index != 0) {
            out << ',';
        }
        out << '{';
        out << "\"element_id\":" << object.element_id.value << ',';
        out << "\"kind\":\"" << api_kind_json_name(object.kind) << "\",";
        out << "\"level_id\":" << object.level_id.value << ',';
        out << "\"selectable\":" << (object.selectable ? "true" : "false") << ',';
        out << "\"visible_by_default\":" << (object.visible_by_default ? "true" : "false") << ',';
        out << "\"revision\":" << object.revision << ',';
        out << "\"material_category\":\"" << escape_json(object.material_category) << "\",";
        if (!object.feature_edges.empty()) {
            out << "\"feature_edges\":[";
            for (std::size_t index = 0; index < object.feature_edges.size(); ++index) {
                if (index != 0) out << ',';
                const auto& edge = object.feature_edges[index];
                const auto role = edge.role == RenderSceneFeatureEdgeRole::OpeningContour
                    ? "opening_contour" : "silhouette";
                out << "{\"role\":\"" << role << "\",\"start\":{\"x\":"
                    << safe_value(edge.start.x) << ",\"y\":" << safe_value(edge.start.y)
                    << ",\"z\":" << safe_value(edge.start.z) << "},\"end\":{\"x\":"
                    << safe_value(edge.end.x) << ",\"y\":" << safe_value(edge.end.y)
                    << ",\"z\":" << safe_value(edge.end.z) << "}}";
            }
            out << "],";
        }
        if (!object.metadata.empty()) {
            out << "\"metadata\":{";
            auto first_metadata = true;
            for (const auto& [key, value] : object.metadata) {
                if (!first_metadata) {
                    out << ',';
                }
                first_metadata = false;
                out << "\"" << escape_json(key) << "\":\"" << escape_json(value) << "\"";
            }
            out << "},";
        }
        out << "\"bounds\":{\"min\":{\"x\":" << safe_value(object.bounds.min.x) << ",\"y\":" << safe_value(object.bounds.min.y) << ",\"z\":" << safe_value(object.bounds.min.z)
            << "},\"max\":{\"x\":" << safe_value(object.bounds.max.x) << ",\"y\":" << safe_value(object.bounds.max.y) << ",\"z\":" << safe_value(object.bounds.max.z) << "}},";
        out << "\"mesh\":{\"positions\":[";
        for (std::size_t index = 0; index < object.mesh.positions.size(); ++index) {
            if (index != 0) {
                out << ',';
            }
            const auto& point = object.mesh.positions[index];
            out << "{\"x\":" << safe_value(point.x) << ",\"y\":" << safe_value(point.y) << ",\"z\":" << safe_value(point.z) << "}";
        }
        out << "],\"indices\":[";
        for (std::size_t index = 0; index < object.mesh.indices.size(); ++index) {
            if (index != 0) {
                out << ',';
            }
            out << object.mesh.indices[index];
        }
        out << ']';
        out << ",\"triangle_material_ids\":[";
        for (std::size_t index = 0; index < object.mesh.triangle_material_ids.size(); ++index) {
            if (index != 0) out << ',';
            out << object.mesh.triangle_material_ids[index];
        }
        out << ']';
        if (object.mesh.normals.has_value()) {
            out << ",\"normals\":[";
            const auto& normals = *object.mesh.normals;
            for (std::size_t index = 0; index < normals.size(); ++index) {
                if (index != 0) {
                    out << ',';
                }
                const auto& normal = normals[index];
                out << "{\"x\":" << safe_value(normal.x) << ",\"y\":" << safe_value(normal.y) << ",\"z\":" << safe_value(normal.z) << "}";
            }
            out << ']';
        }
        out << "}}";
    }
    out << "]}";
    return out.str();
}

ApiElementKind to_api_kind(tbe::core::ElementKind kind) {
    switch (kind) {
    case tbe::core::ElementKind::Level: return ApiElementKind::Level;
    case tbe::core::ElementKind::Wall: return ApiElementKind::Wall;
    case tbe::core::ElementKind::Door: return ApiElementKind::Door;
    case tbe::core::ElementKind::Window: return ApiElementKind::Window;
    case tbe::core::ElementKind::Room: return ApiElementKind::Room;
    case tbe::core::ElementKind::Slab: return ApiElementKind::Slab;
    case tbe::core::ElementKind::Roof: return ApiElementKind::Roof;
    case tbe::core::ElementKind::Column: return ApiElementKind::Column;
    case tbe::core::ElementKind::Beam: return ApiElementKind::Beam;
    case tbe::core::ElementKind::Stair: return ApiElementKind::Stair;
    case tbe::core::ElementKind::Proxy: return ApiElementKind::Proxy;
    }
    return ApiElementKind::Unknown;
}

ApiValidationSeverity to_api_severity(tbe::core::ValidationSeverity severity) {
    return severity == tbe::core::ValidationSeverity::Warning ? ApiValidationSeverity::Warning : ApiValidationSeverity::Error;
}

ApiQuantityType to_api_quantity_type(tbe::core::QuantityType type) {
    switch (type) {
    case tbe::core::QuantityType::Area: return ApiQuantityType::Area;
    case tbe::core::QuantityType::Volume: return ApiQuantityType::Volume;
    case tbe::core::QuantityType::Length: return ApiQuantityType::Length;
    case tbe::core::QuantityType::Count: return ApiQuantityType::Count;
    }
    return ApiQuantityType::Volume;
}

ApiMaterialCategory to_api_material_category(tbe::core::MaterialCategory category) {
    switch (category) {
    case tbe::core::MaterialCategory::Structural: return ApiMaterialCategory::Structural;
    case tbe::core::MaterialCategory::Finish: return ApiMaterialCategory::Finish;
    case tbe::core::MaterialCategory::Insulation: return ApiMaterialCategory::Insulation;
    case tbe::core::MaterialCategory::Glass: return ApiMaterialCategory::Glass;
    case tbe::core::MaterialCategory::Generic: return ApiMaterialCategory::Generic;
    }
    return ApiMaterialCategory::Generic;
}

tbe::core::MaterialCategory to_core_material_category(ApiMaterialCategory category) {
    switch (category) {
    case ApiMaterialCategory::Structural: return tbe::core::MaterialCategory::Structural;
    case ApiMaterialCategory::Finish: return tbe::core::MaterialCategory::Finish;
    case ApiMaterialCategory::Insulation: return tbe::core::MaterialCategory::Insulation;
    case ApiMaterialCategory::Glass: return tbe::core::MaterialCategory::Glass;
    case ApiMaterialCategory::Generic: return tbe::core::MaterialCategory::Generic;
    }
    return tbe::core::MaterialCategory::Generic;
}

ApiWallLayerFunction to_api_layer_function(tbe::core::WallLayerFunction function) {
    switch (function) {
    case tbe::core::WallLayerFunction::Core: return ApiWallLayerFunction::Core;
    case tbe::core::WallLayerFunction::InteriorFinish: return ApiWallLayerFunction::InteriorFinish;
    case tbe::core::WallLayerFunction::ExteriorFinish: return ApiWallLayerFunction::ExteriorFinish;
    case tbe::core::WallLayerFunction::Insulation: return ApiWallLayerFunction::Insulation;
    case tbe::core::WallLayerFunction::AirGap: return ApiWallLayerFunction::AirGap;
    case tbe::core::WallLayerFunction::Generic: return ApiWallLayerFunction::Generic;
    }
    return ApiWallLayerFunction::Generic;
}

tbe::core::WallLayerFunction to_core_layer_function(ApiWallLayerFunction function) {
    switch (function) {
    case ApiWallLayerFunction::Core: return tbe::core::WallLayerFunction::Core;
    case ApiWallLayerFunction::InteriorFinish: return tbe::core::WallLayerFunction::InteriorFinish;
    case ApiWallLayerFunction::ExteriorFinish: return tbe::core::WallLayerFunction::ExteriorFinish;
    case ApiWallLayerFunction::Insulation: return tbe::core::WallLayerFunction::Insulation;
    case ApiWallLayerFunction::AirGap: return tbe::core::WallLayerFunction::AirGap;
    case ApiWallLayerFunction::Generic: return tbe::core::WallLayerFunction::Generic;
    }
    return tbe::core::WallLayerFunction::Generic;
}

ApiWallLayerSide to_api_layer_side(tbe::core::WallLayerSide side) {
    switch (side) {
    case tbe::core::WallLayerSide::Unspecified: return ApiWallLayerSide::Unspecified;
    case tbe::core::WallLayerSide::Exterior: return ApiWallLayerSide::Exterior;
    case tbe::core::WallLayerSide::Interior: return ApiWallLayerSide::Interior;
    }
    return ApiWallLayerSide::Unspecified;
}

tbe::core::WallLayerSide to_core_layer_side(ApiWallLayerSide side) {
    switch (side) {
    case ApiWallLayerSide::Unspecified: return tbe::core::WallLayerSide::Unspecified;
    case ApiWallLayerSide::Exterior: return tbe::core::WallLayerSide::Exterior;
    case ApiWallLayerSide::Interior: return tbe::core::WallLayerSide::Interior;
    }
    return tbe::core::WallLayerSide::Unspecified;
}

std::vector<tbe::core::WallAssemblyLayer> to_core_layers(
    const std::vector<AssemblyLayerDTO>& layers
) {
    std::vector<tbe::core::WallAssemblyLayer> result;
    result.reserve(layers.size());
    for (const auto& layer : layers) {
        result.push_back(tbe::core::WallAssemblyLayer{
            .material_id = layer.material_id.value,
            .thickness_meters = layer.thickness_meters,
            .function = to_core_layer_function(layer.function),
            .priority = layer.priority,
            .structural = layer.structural,
            .side = to_core_layer_side(layer.side),
            .wraps_openings = layer.wraps_openings,
            .wraps_ends = layer.wraps_ends,
        });
    }
    return result;
}

ApiWallTypeCategory to_api_wall_type_category(tbe::core::WallTypeCategory category) {
    switch (category) {
    case tbe::core::WallTypeCategory::Interior: return ApiWallTypeCategory::Interior;
    case tbe::core::WallTypeCategory::Exterior: return ApiWallTypeCategory::Exterior;
    case tbe::core::WallTypeCategory::Generic: return ApiWallTypeCategory::Generic;
    }
    return ApiWallTypeCategory::Generic;
}

tbe::core::WallTypeCategory to_core_wall_type_category(ApiWallTypeCategory category) {
    switch (category) {
    case ApiWallTypeCategory::Interior: return tbe::core::WallTypeCategory::Interior;
    case ApiWallTypeCategory::Exterior: return tbe::core::WallTypeCategory::Exterior;
    case ApiWallTypeCategory::Generic: return tbe::core::WallTypeCategory::Generic;
    }
    return tbe::core::WallTypeCategory::Generic;
}

ApiLayeredAssemblyKind to_api_assembly_kind(tbe::core::LayeredAssemblyKind kind) {
    switch (kind) {
    case tbe::core::LayeredAssemblyKind::Wall: return ApiLayeredAssemblyKind::Wall;
    case tbe::core::LayeredAssemblyKind::Floor: return ApiLayeredAssemblyKind::Floor;
    case tbe::core::LayeredAssemblyKind::Ceiling: return ApiLayeredAssemblyKind::Ceiling;
    case tbe::core::LayeredAssemblyKind::Roof: return ApiLayeredAssemblyKind::Roof;
    case tbe::core::LayeredAssemblyKind::Stair: return ApiLayeredAssemblyKind::Stair;
    }
    return ApiLayeredAssemblyKind::Floor;
}

tbe::core::LayeredAssemblyKind to_core_assembly_kind(ApiLayeredAssemblyKind kind) {
    switch (kind) {
    case ApiLayeredAssemblyKind::Wall: return tbe::core::LayeredAssemblyKind::Wall;
    case ApiLayeredAssemblyKind::Floor: return tbe::core::LayeredAssemblyKind::Floor;
    case ApiLayeredAssemblyKind::Ceiling: return tbe::core::LayeredAssemblyKind::Ceiling;
    case ApiLayeredAssemblyKind::Roof: return tbe::core::LayeredAssemblyKind::Roof;
    case ApiLayeredAssemblyKind::Stair: return tbe::core::LayeredAssemblyKind::Stair;
    }
    return tbe::core::LayeredAssemblyKind::Floor;
}

tbe::core::RoofType to_core_roof_type(ApiRoofType type) {
    switch (type) {
    case ApiRoofType::SimpleGable: return tbe::core::RoofType::SimpleGable;
    case ApiRoofType::AutoFootprint: return tbe::core::RoofType::AutoFootprint;
    case ApiRoofType::Flat: return tbe::core::RoofType::Flat;
    }
    return tbe::core::RoofType::Flat;
}

tbe::core::WallHeightMode to_core_wall_height_mode(ApiWallHeightMode mode) {
    return mode == ApiWallHeightMode::TopLevel ? tbe::core::WallHeightMode::TopLevel : tbe::core::WallHeightMode::Unconnected;
}

tbe::core::ProfileDraftMode to_core_profile_mode(ApiProfileDraftMode mode) {
    switch (mode) {
    case ApiProfileDraftMode::Rectangle: return tbe::core::ProfileDraftMode::Rectangle;
    case ApiProfileDraftMode::PickWalls: return tbe::core::ProfileDraftMode::PickWalls;
    case ApiProfileDraftMode::AutoRoom: return tbe::core::ProfileDraftMode::AutoRoom;
    case ApiProfileDraftMode::Polyline:
    default:
        return tbe::core::ProfileDraftMode::Polyline;
    }
}

tbe::core::ProfileTargetKind to_core_profile_target(ApiProfileTargetKind kind) {
    switch (kind) {
    case ApiProfileTargetKind::FloorBoundary: return tbe::core::ProfileTargetKind::FloorBoundary;
    case ApiProfileTargetKind::CeilingBoundary: return tbe::core::ProfileTargetKind::CeilingBoundary;
    case ApiProfileTargetKind::RoofBoundary: return tbe::core::ProfileTargetKind::RoofBoundary;
    case ApiProfileTargetKind::WallPath:
    default:
        return tbe::core::ProfileTargetKind::WallPath;
    }
}

ValidationIssueDTO to_validation_issue(const tbe::core::ValidationIssue& issue) {
    return ValidationIssueDTO{
        .severity = to_api_severity(issue.severity),
        .element_id = to_id(issue.element_id),
        .message = issue.message,
    };
}

ValidationReportDTO to_validation_report(const tbe::core::ValidationReport& report) {
    ValidationReportDTO dto{
        .issue_count = report.issue_count(),
        .warning_count = report.warning_count(),
        .error_count = report.error_count(),
    };
    dto.issues.reserve(report.issues.size());
    for (const auto& issue : report.issues) {
        dto.issues.push_back(to_validation_issue(issue));
    }
    return dto;
}

ElementSummaryDTO to_element_summary(const Element& element) {
    return ElementSummaryDTO{
        .id = to_id(element.id()),
        .kind = to_api_kind(element.kind()),
        .name = std::string(element.name()),
    };
}

RoomDTO to_room_dto(const Element& element) {
    const auto* room = element.room();
    return RoomDTO{
        .id = to_id(element.id()),
        .level_id = to_id(room == nullptr ? 0 : room->level_id),
        .centerline_boundary_polygon = room == nullptr ? std::vector<Vec2>{} : to_vec2_list(room->centerline_boundary_polygon),
        .interior_boundary_polygon = room == nullptr ? std::vector<Vec2>{} : to_vec2_list(room->interior_boundary_polygon),
        .centerline_area_square_meters = room == nullptr ? 0.0 : room->centerline_area_square_meters,
        .interior_area_square_meters = room == nullptr ? 0.0 : room->interior_area_square_meters,
        .centerline_perimeter_meters = room == nullptr ? 0.0 : room->centerline_perimeter_meters,
        .interior_perimeter_meters = room == nullptr ? 0.0 : room->interior_perimeter_meters,
        .baseboard_length_meters = room == nullptr ? 0.0 : room->baseboard_length_meters,
    };
}

Point2 to_point(Vec2 point) {
    return Point2{.x = point.x, .y = point.y};
}

std::vector<Point2> to_point_list(const std::vector<Vec2>& points) {
    std::vector<Point2> values;
    values.reserve(points.size());
    for (const auto& point : points) {
        values.push_back(to_point(point));
    }
    return values;
}

template <typename T>
ApiResult<T> success_result(T value) {
    ApiResult<T> result;
    result.value = std::move(value);
    return result;
}

ApiVoidResult success_void() {
    return ApiVoidResult{};
}

template <typename T>
ApiResult<T> error_result(ApiStatus status, std::string message) {
    ApiResult<T> result;
    result.status = status;
    result.message = std::move(message);
    return result;
}

ApiVoidResult error_void(ApiStatus status, std::string message) {
    ApiVoidResult result;
    result.status = status;
    result.message = std::move(message);
    return result;
}

FreshnessState dirty_or_stale(FreshnessState state) {
    return has_cached_state(state) ? FreshnessState::Stale : FreshnessState::Dirty;
}

int detect_schema_version_value(std::string_view json) {
    const auto key = std::string_view{"\"schema_version\":"};
    const auto pos = json.find(key);
    if (pos == std::string_view::npos) {
        return 0;
    }
    auto begin = pos + key.size();
    while (begin < json.size() && std::isspace(static_cast<unsigned char>(json[begin]))) {
        ++begin;
    }
    auto end = begin;
    while (end < json.size() && std::isdigit(static_cast<unsigned char>(json[end]))) {
        ++end;
    }
    if (end == begin) {
        return 0;
    }
    return std::stoi(std::string(json.substr(begin, end - begin)));
}

JsonPatchResult ensure_project_schema_version(std::string_view json) {
    JsonPatchResult result{.json = std::string(json)};
    if (detect_schema_version_value(result.json) != 0) {
        return result;
    }
    const auto schema_key = std::string_view{"\"schema\":\"tbe.project.v1\","};
    const auto schema_pos = result.json.find(schema_key);
    if (schema_pos != std::string::npos) {
        result.json.insert(
            schema_pos + schema_key.size(),
            "\"schema_version\":" + std::to_string(tbe::core::TBE_SCHEMA_VERSION) +
                ",\"engine_version\":\"" + std::string(tbe::core::TBE_ENGINE_VERSION) + "\","
        );
        ++result.changes;
        result.messages.push_back("added missing schema_version for legacy project");
    }
    return result;
}

JsonPatchResult patch_missing_opening_level_ids(std::string_view json) {
    JsonPatchResult result{.json = std::string(json)};
    std::size_t search_from = 0;
    while ((search_from = result.json.find("\"door\":{", search_from)) != std::string::npos) {
        const auto object_end = result.json.find('}', search_from);
        if (object_end == std::string::npos) {
            break;
        }
        if (result.json.find("\"level_id\":", search_from) > object_end) {
            result.json.insert(search_from + std::string("\"door\":{").size(), "\"level_id\":0,");
            ++result.changes;
            result.messages.push_back("added missing door level_id placeholder");
            search_from = object_end + std::string("\"level_id\":0,").size();
        } else {
            search_from = object_end;
        }
    }
    search_from = 0;
    while ((search_from = result.json.find("\"window\":{", search_from)) != std::string::npos) {
        const auto object_end = result.json.find('}', search_from);
        if (object_end == std::string::npos) {
            break;
        }
        if (result.json.find("\"level_id\":", search_from) > object_end) {
            result.json.insert(search_from + std::string("\"window\":{").size(), "\"level_id\":0,");
            ++result.changes;
            result.messages.push_back("added missing window level_id placeholder");
            search_from = object_end + std::string("\"level_id\":0,").size();
        } else {
            search_from = object_end;
        }
    }
    return result;
}

MigrationReportDTO migrate_json_to_current(std::string_view input_json, std::string& migrated_json, int from_version, int to_version) {
    migrated_json = std::string(input_json);
    MigrationReportDTO report{
        .from_version = from_version,
        .to_version = to_version,
    };
    if (from_version == to_version) {
        return report;
    }
    if (from_version == 0 && to_version == tbe::core::TBE_SCHEMA_VERSION) {
        auto schema_patch = ensure_project_schema_version(migrated_json);
        migrated_json = std::move(schema_patch.json);
        report.migrated_count += schema_patch.changes;
        report.messages.insert(report.messages.end(), schema_patch.messages.begin(), schema_patch.messages.end());

        auto opening_patch = patch_missing_opening_level_ids(migrated_json);
        migrated_json = std::move(opening_patch.json);
        report.migrated_count += opening_patch.changes;
        report.messages.insert(report.messages.end(), opening_patch.messages.begin(), opening_patch.messages.end());
        return report;
    }
    report.error_count = 1;
    report.messages.push_back("unsupported schema migration path");
    return report;
}

AABB2D expanded_bounds(AABB2D bounds, double amount) {
    return AABB2D{
        .min_x = bounds.min_x - amount,
        .min_y = bounds.min_y - amount,
        .max_x = bounds.max_x + amount,
        .max_y = bounds.max_y + amount,
    };
}

bool bounds_overlap(AABB2D left, AABB2D right) {
    return left.min_x <= right.max_x && left.max_x >= right.min_x &&
        left.min_y <= right.max_y && left.max_y >= right.min_y;
}

double interval_length(double start, double end) {
    return std::max(0.0, end - start);
}

} // namespace

struct EngineSession::Impl {
    explicit Impl(std::string project_name)
        : project(std::move(project_name)) {}

    Project project;
    std::vector<SessionTransaction> undo_stack{};
    std::vector<SessionTransaction> redo_stack{};
    PerformanceProfile performance_profile{PerformanceProfile::Balanced};
    ComputeMode compute_mode{ComputeMode::Normal};
    FreshnessSummaryDTO freshness{};
    std::optional<std::vector<RoomDTO>> cached_rooms{};
    std::optional<std::vector<WallScheduleDTO>> cached_wall_schedule{};
    std::optional<std::vector<OpeningScheduleDTO>> cached_opening_schedule{};
    std::optional<std::vector<RoomScheduleDTO>> cached_room_schedule{};
    std::optional<std::vector<MaterialTakeoffSummaryDTO>> cached_material_takeoff{};
    std::optional<ValidationReportDTO> cached_validation{};
    MigrationReportDTO last_migration_report{};
    RepairReportDTO last_repair_report{};
    std::map<ElementId, LevelSpatialIndex> spatial_index_by_level{};
    std::uint64_t spatial_index_version{0};
    bool spatial_index_dirty{true};
    // Final reports are pure reads after geometry regeneration. The pool
    // scales with the device but preserves one core for UI/OS responsiveness.
    tbe::core::JobSystem final_compute_jobs{recommended_final_compute_workers()};

    [[nodiscard]] Document& document() noexcept {
        return project.active_document();
    }

    [[nodiscard]] const Document& document() const noexcept {
        return project.active_document();
    }

    void clear_caches() {
        cached_rooms.reset();
        cached_wall_schedule.reset();
        cached_opening_schedule.reset();
        cached_room_schedule.reset();
        cached_material_takeoff.reset();
        cached_validation.reset();
    }

    void mark_all_derived_dirty() {
        freshness.room_metrics = dirty_or_stale(freshness.room_metrics);
        freshness.geometry = dirty_or_stale(freshness.geometry);
        freshness.schedules = dirty_or_stale(freshness.schedules);
        freshness.material_takeoff = dirty_or_stale(freshness.material_takeoff);
        freshness.validation_report = dirty_or_stale(freshness.validation_report);
        freshness.exports = dirty_or_stale(freshness.exports);
        spatial_index_dirty = true;
    }
};

EngineSession::EngineSession()
    : EngineSession("API Project") {}

EngineSession::EngineSession(std::string project_name)
    : impl_(std::make_unique<Impl>(std::move(project_name))) {}

EngineSession::~EngineSession() = default;
EngineSession::EngineSession(EngineSession&&) noexcept = default;
EngineSession& EngineSession::operator=(EngineSession&&) noexcept = default;

namespace {

std::vector<RoomDTO> build_room_cache(const Document& document) {
    std::vector<RoomDTO> rooms;
    for (const auto& element : document.elements()) {
        if (element.room() != nullptr) {
            rooms.push_back(to_room_dto(element));
        }
    }
    return rooms;
}

std::vector<WallScheduleDTO> build_wall_schedule_cache(const Document& document) {
    std::vector<WallScheduleDTO> rows;
    for (const auto& row : document.generate_wall_schedule()) {
        rows.push_back(WallScheduleDTO{
            .wall_id = to_id(row.wall_id),
            .level_id = to_id(row.level_id),
            .wall_type_name = row.wall_type_name,
            .length_meters = row.length_meters,
            .thickness_meters = row.thickness_meters,
            .height_meters = row.height_meters,
            .gross_area_square_meters = row.gross_area_square_meters,
            .opening_area_square_meters = row.opening_area_square_meters,
            .net_area_square_meters = row.net_area_square_meters,
            .gross_volume_cubic_meters = row.gross_volume_cubic_meters,
            .net_volume_cubic_meters = row.net_volume_cubic_meters,
            .material_volume_by_id = [&]() {
                std::map<std::uint64_t, double> volumes;
                for (const auto& [material_id, volume] : row.material_volume_by_id) {
                    volumes[material_id] = volume;
                }
                return volumes;
            }(),
            .material_cost_by_id = [&]() {
                std::map<std::uint64_t, double> costs;
                for (const auto& [material_id, cost] : row.material_cost_by_id) {
                    costs[material_id] = cost;
                }
                return costs;
            }(),
        });
    }
    return rows;
}

std::vector<OpeningScheduleDTO> build_opening_schedule_cache(const Document& document) {
    std::vector<OpeningScheduleDTO> rows;
    for (const auto& row : document.generate_opening_schedule()) {
        rows.push_back(OpeningScheduleDTO{
            .element_id = to_id(row.element_id),
            .type = row.type == tbe::core::OpeningKind::Door ? "Door" : "Window",
            .host_wall_id = to_id(row.host_wall_id),
            .width_meters = row.width_meters,
            .height_meters = row.height_meters,
            .area_square_meters = row.area_square_meters,
            .level_id = to_id(row.level_id),
        });
    }
    return rows;
}

std::vector<RoomScheduleDTO> build_room_schedule_cache(const Document& document) {
    std::vector<RoomScheduleDTO> rows;
    for (const auto& row : document.generate_room_schedule()) {
        rows.push_back(RoomScheduleDTO{
            .room_id = to_id(row.room_id),
            .level_id = to_id(row.level_id),
            .centerline_area_square_meters = row.centerline_area_square_meters,
            .interior_area_square_meters = row.interior_area_square_meters,
            .interior_perimeter_meters = row.interior_perimeter_meters,
            .baseboard_length_meters = row.baseboard_length_meters,
            .floor_finish_area_square_meters = row.floor_finish_area_square_meters,
            .ceiling_area_square_meters = row.ceiling_area_square_meters,
            .interior_wall_finish_area_square_meters = row.interior_wall_finish_area_square_meters,
        });
    }
    return rows;
}

std::vector<MaterialTakeoffSummaryDTO> build_material_takeoff_cache(const Document& document) {
    std::vector<MaterialTakeoffSummaryDTO> rows;
    for (const auto& row : document.generate_material_takeoff()) {
        const auto* material = document.get_material(row.material_id);
        rows.push_back(MaterialTakeoffSummaryDTO{
            .material_id = to_id(row.material_id),
            .material_name = row.material_name,
            .quantity_type = to_api_quantity_type(row.quantity_type),
            .quantity = row.quantity,
            .unit = row.unit,
            .unit_cost = material == nullptr ? std::nullopt : material->unit_cost,
            .estimated_cost = row.estimated_cost,
        });
    }
    return rows;
}

DirtySummaryDTO build_dirty_summary(const FreshnessSummaryDTO& freshness) {
    DirtySummaryDTO summary{
        .has_room_metrics_work = is_non_clean(freshness.room_metrics),
        .has_geometry_work = is_non_clean(freshness.geometry),
        .has_schedule_work = is_non_clean(freshness.schedules),
        .has_material_takeoff_work = is_non_clean(freshness.material_takeoff),
        .has_validation_work = is_non_clean(freshness.validation_report),
        .has_export_work = is_non_clean(freshness.exports),
    };
    const auto count_state = [&](FreshnessState state) {
        if (state == FreshnessState::Dirty) {
            ++summary.dirty_categories;
        } else if (state == FreshnessState::Stale) {
            ++summary.stale_categories;
        }
    };
    count_state(freshness.room_metrics);
    count_state(freshness.geometry);
    count_state(freshness.schedules);
    count_state(freshness.material_takeoff);
    count_state(freshness.validation_report);
    count_state(freshness.exports);
    return summary;
}

template <typename SessionImpl>
void rebuild_spatial_index_impl(SessionImpl& impl) {
    impl.spatial_index_by_level.clear();

    const auto append_entry = [&](ElementId level_id, SpatialEntry entry) {
        auto& level_index = impl.spatial_index_by_level[level_id];
        level_index.entries.push_back(std::move(entry));
    };

    for (const auto& element : impl.document().elements()) {
        if (const auto* wall = element.wall()) {
            const auto polygon = wall->arc.has_value()
                ? curved_wall_body_polygon(*wall)
                : wall_body_polygon(wall->axis, wall->thickness_meters);
            append_entry(wall->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = wall->level_id,
                .kind = ApiElementKind::Wall,
                .preferred_hit_kind = HitKind::WallBody,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
                .axis = wall->axis,
                .thickness_meters = wall->thickness_meters,
                .curved_wall = wall->arc.has_value(),
            });
            const auto length_value = line_length(wall->axis);
            const auto direction = length_value <= 1.0e-12 ? Point2{} : Point2{.x = (wall->axis.end.x - wall->axis.start.x) / length_value, .y = (wall->axis.end.y - wall->axis.start.y) / length_value};
            const auto normal = Point2{.x = -direction.y * (wall->thickness_meters / 2.0), .y = direction.x * (wall->thickness_meters / 2.0)};
            for (const auto& opening : wall->openings) {
                const auto center = Point2{
                    .x = wall->axis.start.x + (direction.x * opening.offset_meters),
                    .y = wall->axis.start.y + (direction.y * opening.offset_meters),
                };
                const auto half_width = opening.width_meters / 2.0;
                std::vector<Point2> opening_polygon{
                    Point2{.x = center.x + (direction.x * half_width) + normal.x, .y = center.y + (direction.y * half_width) + normal.y},
                    Point2{.x = center.x - (direction.x * half_width) + normal.x, .y = center.y - (direction.y * half_width) + normal.y},
                    Point2{.x = center.x - (direction.x * half_width) - normal.x, .y = center.y - (direction.y * half_width) - normal.y},
                    Point2{.x = center.x + (direction.x * half_width) - normal.x, .y = center.y + (direction.y * half_width) - normal.y},
                };
                append_entry(wall->level_id, SpatialEntry{
                    .element_id = opening.element_id,
                    .level_id = wall->level_id,
                    .kind = opening.kind == tbe::core::OpeningKind::Door ? ApiElementKind::Door : ApiElementKind::Window,
                    .preferred_hit_kind = HitKind::Opening,
                    .bounds = bounds_from_points(opening_polygon),
                    .polygon = opening_polygon,
                    .axis = wall->axis,
                    .thickness_meters = wall->thickness_meters,
                });
            }
        } else if (const auto* room = element.room()) {
            append_entry(room->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = room->level_id,
                .kind = ApiElementKind::Room,
                .preferred_hit_kind = HitKind::RoomInterior,
                .bounds = bounds_from_points(room->interior_boundary_polygon.empty() ? room->centerline_boundary_polygon : room->interior_boundary_polygon),
                .polygon = room->interior_boundary_polygon.empty() ? room->centerline_boundary_polygon : room->interior_boundary_polygon,
            });
        } else if (const auto* slab = element.slab()) {
            append_entry(slab->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = slab->level_id,
                .kind = ApiElementKind::Slab,
                .preferred_hit_kind = HitKind::Slab,
                .bounds = bounds_from_points(slab->boundary_polygon),
                .polygon = slab->boundary_polygon,
            });
        } else if (const auto* roof = element.roof()) {
            append_entry(roof->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = roof->level_id,
                .kind = ApiElementKind::Roof,
                .preferred_hit_kind = HitKind::Roof,
                .bounds = bounds_from_points(roof->boundary_polygon),
                .polygon = roof->boundary_polygon,
            });
        } else if (const auto* column = element.column()) {
            const auto polygon = std::vector<Point2>{
                Point2{.x = column->position.x - (column->width_meters / 2.0), .y = column->position.y - (column->depth_meters / 2.0)},
                Point2{.x = column->position.x + (column->width_meters / 2.0), .y = column->position.y - (column->depth_meters / 2.0)},
                Point2{.x = column->position.x + (column->width_meters / 2.0), .y = column->position.y + (column->depth_meters / 2.0)},
                Point2{.x = column->position.x - (column->width_meters / 2.0), .y = column->position.y + (column->depth_meters / 2.0)},
            };
            append_entry(column->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = column->level_id,
                .kind = ApiElementKind::Column,
                .preferred_hit_kind = HitKind::Column,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
            });
        } else if (const auto* beam = element.beam()) {
            const auto polygon = wall_body_polygon(Line2{.start = beam->start, .end = beam->end}, beam->width_meters);
            append_entry(beam->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = beam->level_id,
                .kind = ApiElementKind::Beam,
                .preferred_hit_kind = HitKind::Beam,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
                .axis = Line2{.start = beam->start, .end = beam->end},
                .thickness_meters = beam->width_meters,
            });
        } else if (const auto* stair = element.stair()) {
            const auto polygon = stair_plan_polygon(*stair);
            if (!polygon.empty()) {
                append_entry(stair->base_level_id, SpatialEntry{
                    .element_id = element.id(),
                    .level_id = stair->base_level_id,
                    .kind = ApiElementKind::Stair,
                    .preferred_hit_kind = HitKind::Stair,
                    .bounds = bounds_from_points(polygon),
                    .polygon = polygon,
                });
            }
        } else if (const auto* proxy = element.proxy()) {
            const auto polygon = std::vector<Point2>{
                Point2{.x = proxy->position.x - (proxy->width_meters / 2.0), .y = proxy->position.y - (proxy->depth_meters / 2.0)},
                Point2{.x = proxy->position.x + (proxy->width_meters / 2.0), .y = proxy->position.y - (proxy->depth_meters / 2.0)},
                Point2{.x = proxy->position.x + (proxy->width_meters / 2.0), .y = proxy->position.y + (proxy->depth_meters / 2.0)},
                Point2{.x = proxy->position.x - (proxy->width_meters / 2.0), .y = proxy->position.y + (proxy->depth_meters / 2.0)},
            };
            append_entry(proxy->level_id, SpatialEntry{
                .element_id = element.id(),
                .level_id = proxy->level_id,
                .kind = ApiElementKind::Proxy,
                .preferred_hit_kind = HitKind::None,
                .bounds = bounds_from_points(polygon),
                .polygon = polygon,
            });
        }
    }

    for (const auto& [system_id, system] : impl.document().floor_systems()) {
        append_entry(system.level_id, SpatialEntry{
            .element_id = system_id,
            .level_id = system.level_id,
            .kind = ApiElementKind::FloorSystem,
            .preferred_hit_kind = HitKind::FloorSystem,
            .bounds = bounds_from_points(system.boundary_polygon),
            .polygon = system.boundary_polygon,
        });
    }
    for (const auto& [system_id, system] : impl.document().ceiling_systems()) {
        append_entry(system.level_id, SpatialEntry{
            .element_id = system_id,
            .level_id = system.level_id,
            .kind = ApiElementKind::CeilingSystem,
            .preferred_hit_kind = HitKind::CeilingSystem,
            .bounds = bounds_from_points(system.boundary_polygon),
            .polygon = system.boundary_polygon,
        });
    }

    for (auto& [_, level_index] : impl.spatial_index_by_level) {
        for (std::size_t index = 0; index < level_index.entries.size(); ++index) {
            const auto& bounds = level_index.entries[index].bounds;
            const auto min_x = static_cast<int>(std::floor(bounds.min_x / level_index.cell_size_meters));
            const auto max_x = static_cast<int>(std::floor(bounds.max_x / level_index.cell_size_meters));
            const auto min_y = static_cast<int>(std::floor(bounds.min_y / level_index.cell_size_meters));
            const auto max_y = static_cast<int>(std::floor(bounds.max_y / level_index.cell_size_meters));
            for (int gx = min_x; gx <= max_x; ++gx) {
                for (int gy = min_y; gy <= max_y; ++gy) {
                    level_index.buckets[{gx, gy}].push_back(index);
                }
            }
        }
    }

    impl.spatial_index_dirty = false;
    ++impl.spatial_index_version;
}

template <typename SessionImpl>
void ensure_spatial_index(SessionImpl& impl) {
    if (impl.spatial_index_dirty) {
        rebuild_spatial_index_impl(impl);
    }
}

template <typename SessionImpl>
const LevelSpatialIndex* find_level_spatial_index(SessionImpl& impl, ElementId level_id) {
    ensure_spatial_index(impl);
    const auto found = impl.spatial_index_by_level.find(level_id);
    if (found == impl.spatial_index_by_level.end()) {
        return nullptr;
    }
    return &found->second;
}

std::vector<std::size_t> query_level_indices(const LevelSpatialIndex& level_index, AABB2D bounds) {
    std::set<std::size_t> unique_indices;
    const auto min_x = static_cast<int>(std::floor(bounds.min_x / level_index.cell_size_meters));
    const auto max_x = static_cast<int>(std::floor(bounds.max_x / level_index.cell_size_meters));
    const auto min_y = static_cast<int>(std::floor(bounds.min_y / level_index.cell_size_meters));
    const auto max_y = static_cast<int>(std::floor(bounds.max_y / level_index.cell_size_meters));
    for (int gx = min_x; gx <= max_x; ++gx) {
        for (int gy = min_y; gy <= max_y; ++gy) {
            const auto found = level_index.buckets.find({gx, gy});
            if (found == level_index.buckets.end()) {
                continue;
            }
            unique_indices.insert(found->second.begin(), found->second.end());
        }
    }

    std::vector<std::size_t> filtered;
    filtered.reserve(unique_indices.size());
    for (const auto index : unique_indices) {
        if (index < level_index.entries.size() && bounds_overlap(level_index.entries[index].bounds, bounds)) {
            filtered.push_back(index);
        }
    }
    return filtered;
}

std::vector<WallFreeIntervalDTO> compute_wall_free_intervals_for_entry(const Element& wall_element, double requested_width_meters, double clearance_meters) {
    const auto* wall = wall_element.wall();
    if (wall == nullptr) {
        throw std::invalid_argument("element is not a wall");
    }

    const auto wall_length = line_length(wall->axis);
    const auto edge_margin = std::max(0.0, (requested_width_meters / 2.0) + clearance_meters);
    if (wall_length <= (2.0 * edge_margin)) {
        return {};
    }

    std::vector<std::pair<double, double>> blocked;
    blocked.push_back({0.0, edge_margin});
    blocked.push_back({wall_length - edge_margin, wall_length});
    for (const auto& opening : wall->openings) {
        const auto half_width = (opening.width_meters / 2.0) + clearance_meters + (requested_width_meters / 2.0);
        blocked.push_back({
            clamp(opening.offset_meters - half_width, 0.0, wall_length),
            clamp(opening.offset_meters + half_width, 0.0, wall_length),
        });
    }

    std::sort(blocked.begin(), blocked.end(), [](const auto& left, const auto& right) {
        if (std::abs(left.first - right.first) > 1.0e-9) {
            return left.first < right.first;
        }
        return left.second < right.second;
    });

    std::vector<std::pair<double, double>> merged;
    for (const auto& interval : blocked) {
        if (merged.empty() || interval.first > merged.back().second + 1.0e-9) {
            merged.push_back(interval);
            continue;
        }
        merged.back().second = std::max(merged.back().second, interval.second);
    }

    std::vector<WallFreeIntervalDTO> free_intervals;
    double cursor = 0.0;
    for (const auto& interval : merged) {
        if (interval.first > cursor + 1.0e-9) {
            free_intervals.push_back(WallFreeIntervalDTO{
                .start_offset_meters = cursor,
                .end_offset_meters = interval.first,
                .length_meters = interval_length(cursor, interval.first),
            });
        }
        cursor = std::max(cursor, interval.second);
    }
    if (cursor < wall_length - 1.0e-9) {
        free_intervals.push_back(WallFreeIntervalDTO{
            .start_offset_meters = cursor,
            .end_offset_meters = wall_length,
            .length_meters = interval_length(cursor, wall_length),
        });
    }

    free_intervals.erase(std::remove_if(free_intervals.begin(), free_intervals.end(), [](const auto& interval) {
        return interval.length_meters <= 1.0e-9;
    }), free_intervals.end());
    return free_intervals;
}

template <typename SessionImpl>
ApiVoidResult recompute_impl(SessionImpl& impl, ComputeMode mode) {
    try {
        if (mode == ComputeMode::FinalExact) {
            impl.freshness = FreshnessSummaryDTO{
                .room_metrics = FreshnessState::Computing,
                .geometry = FreshnessState::Computing,
                .schedules = FreshnessState::Computing,
                .material_takeoff = FreshnessState::Computing,
                .validation_report = FreshnessState::Computing,
                .exports = FreshnessState::Computing,
            };
            impl.document().recompute_all_rooms();
            // Assemblies remain semantic data. Interactive/final reports do
            // not need a separate mesh for every layer; keep the viewport
            // geometry at the single lightweight envelope level.
            impl.document().regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
            (void)impl.document().dependency_graph();
            const auto& document = impl.document();
            auto rooms_job = impl.final_compute_jobs.submit([&document]() {
                return build_room_cache(document);
            });
            auto wall_schedule_job = impl.final_compute_jobs.submit([&document]() {
                return build_wall_schedule_cache(document);
            });
            auto opening_schedule_job = impl.final_compute_jobs.submit([&document]() {
                return build_opening_schedule_cache(document);
            });
            auto room_schedule_job = impl.final_compute_jobs.submit([&document]() {
                return build_room_schedule_cache(document);
            });
            auto takeoff_job = impl.final_compute_jobs.submit([&document]() {
                return build_material_takeoff_cache(document);
            });
            auto validation_job = impl.final_compute_jobs.submit([&document]() {
                return to_validation_report(document.validate_document());
            });
            impl.cached_rooms = rooms_job.get();
            impl.cached_wall_schedule = wall_schedule_job.get();
            impl.cached_opening_schedule = opening_schedule_job.get();
            impl.cached_room_schedule = room_schedule_job.get();
            impl.cached_material_takeoff = takeoff_job.get();
            impl.cached_validation = validation_job.get();
            impl.freshness = FreshnessSummaryDTO{
                .room_metrics = FreshnessState::Clean,
                .geometry = FreshnessState::Clean,
                .schedules = FreshnessState::Clean,
                .material_takeoff = FreshnessState::Clean,
                .validation_report = FreshnessState::Clean,
                .exports = FreshnessState::Clean,
            };
            rebuild_spatial_index_impl(impl);
            return success_void();
        }

        impl.freshness.geometry = FreshnessState::Computing;
        impl.document().regenerate_dirty_geometry(tbe::core::GeometryDetail::Envelope);
        impl.freshness.geometry = FreshnessState::Clean;

        if (mode == ComputeMode::InteractivePreview) {
            // Room boundaries, schedules and cost takeoff are report data,
            // not viewport data. Leave them dirty/stale until an explicit
            // final/documentation request asks for exact calculations.
            impl.freshness.room_metrics = dirty_or_stale(impl.freshness.room_metrics);
            impl.freshness.schedules = dirty_or_stale(impl.freshness.schedules);
            impl.freshness.material_takeoff = dirty_or_stale(impl.freshness.material_takeoff);
            impl.freshness.validation_report = dirty_or_stale(impl.freshness.validation_report);
        } else {
            impl.freshness.room_metrics = FreshnessState::Computing;
            (void)impl.document().recompute_dirty_rooms();
            impl.cached_rooms = build_room_cache(impl.document());
            impl.freshness.room_metrics = FreshnessState::Clean;
        }
        impl.spatial_index_dirty = true;

        return success_void();
    } catch (const std::exception& error) {
        impl.freshness.room_metrics = FreshnessState::Failed;
        impl.freshness.geometry = FreshnessState::Failed;
        return error_void(status_from_exception(error), error.what());
    }
}

template <typename SessionImpl>
RepairReportDTO repair_project_impl(SessionImpl& impl, RepairOptionsDTO options) {
    RepairReportDTO report;
    auto& document = impl.document();

    std::vector<ElementId> elements_to_delete;
    const auto queue_delete = [&](ElementId element_id, std::string message) {
        if (std::find(elements_to_delete.begin(), elements_to_delete.end(), element_id) == elements_to_delete.end()) {
            elements_to_delete.push_back(element_id);
        }
        ++report.repaired_count;
        report.messages.push_back(std::move(message));
    };
    for (const auto& element : document.elements()) {
        if (const auto* door = element.door()) {
            const auto* host = document.find_ptr(door->host_wall_id);
            if (host == nullptr || host->wall() == nullptr) {
                if (options.remove_orphan_openings) {
                    queue_delete(element.id(), "removed orphan door");
                } else {
                    ++report.warning_count;
                    report.messages.push_back("orphan door left in place");
                }
                continue;
            }
            if (options.fix_opening_levels_from_host) {
                auto* mutable_element = document.find_ptr(element.id());
                auto* mutable_door = mutable_element == nullptr ? nullptr : mutable_element->door();
                if (mutable_door != nullptr && mutable_door->level_id != host->wall()->level_id) {
                    mutable_door->level_id = host->wall()->level_id;
                    mutable_element->touch();
                    ++report.repaired_count;
                    report.messages.push_back("fixed door level_id from host wall");
                }
            }
        } else if (const auto* window = element.window()) {
            const auto* host = document.find_ptr(window->host_wall_id);
            if (host == nullptr || host->wall() == nullptr) {
                if (options.remove_orphan_openings) {
                    queue_delete(element.id(), "removed orphan window");
                } else {
                    ++report.warning_count;
                    report.messages.push_back("orphan window left in place");
                }
                continue;
            }
            if (options.fix_opening_levels_from_host) {
                auto* mutable_element = document.find_ptr(element.id());
                auto* mutable_window = mutable_element == nullptr ? nullptr : mutable_element->window();
                if (mutable_window != nullptr && mutable_window->level_id != host->wall()->level_id) {
                    mutable_window->level_id = host->wall()->level_id;
                    mutable_element->touch();
                    ++report.repaired_count;
                    report.messages.push_back("fixed window level_id from host wall");
                }
            }
        } else if (const auto* wall = element.wall()) {
            auto* mutable_element = document.find_ptr(element.id());
            auto* mutable_wall = mutable_element == nullptr ? nullptr : mutable_element->wall();
            if (mutable_wall != nullptr && !mutable_wall->openings.empty()) {
                std::vector<tbe::core::HostedOpening> filtered;
                filtered.reserve(mutable_wall->openings.size());
                bool removed_orphans = false;
                for (const auto& opening : mutable_wall->openings) {
                    const auto* opening_element = document.find_ptr(opening.element_id);
                    const bool opening_matches_type =
                        (opening.kind == tbe::core::OpeningKind::Door && opening_element != nullptr && opening_element->door() != nullptr) ||
                        (opening.kind == tbe::core::OpeningKind::Window && opening_element != nullptr && opening_element->window() != nullptr);
                    if (!opening_matches_type) {
                        removed_orphans = true;
                        if (options.remove_orphan_openings) {
                            ++report.repaired_count;
                            report.messages.push_back("removed orphan wall opening");
                            continue;
                        }
                        ++report.warning_count;
                        report.messages.push_back("orphan wall opening left in place");
                    }
                    filtered.push_back(opening);
                }
                if (removed_orphans && options.remove_orphan_openings) {
                    mutable_wall->openings = std::move(filtered);
                    mutable_element->touch();
                }
            }
        } else if (const auto* room = element.room()) {
            auto invalid_boundary = false;
            for (const auto boundary_id : room->boundary_wall_ids) {
                const auto* boundary = document.find_ptr(boundary_id);
                if (boundary == nullptr || boundary->wall() == nullptr) {
                    invalid_boundary = true;
                    break;
                }
            }
            if (invalid_boundary && options.remove_invalid_rooms) {
                queue_delete(element.id(), "removed room with invalid boundary walls");
            }
        } else if (const auto* slab = element.slab()) {
            const auto missing_material = slab->material_id != 0 && document.get_material(slab->material_id) == nullptr;
            const auto missing_assembly = slab->assembly_id != 0 && document.get_layered_assembly(slab->assembly_id) == nullptr;
            if (slab->thickness_meters <= 0.0 || slab->boundary_polygon.size() < 3 || slab->area_square_meters <= 0.0 || missing_material || missing_assembly) {
                queue_delete(element.id(), "removed invalid slab");
            }
        } else if (const auto* roof = element.roof()) {
            const auto missing_material = roof->material_id != 0 && document.get_material(roof->material_id) == nullptr;
            const auto missing_assembly = roof->assembly_id != 0 && document.get_layered_assembly(roof->assembly_id) == nullptr;
            if (roof->thickness_meters <= 0.0 || roof->boundary_polygon.size() < 3 || roof->area_square_meters <= 0.0 || missing_material || missing_assembly) {
                queue_delete(element.id(), "removed invalid roof");
            }
        } else if (const auto* column = element.column()) {
            const auto missing_material = column->material_id != 0 && document.get_material(column->material_id) == nullptr;
            if (column->width_meters <= 0.0 || column->depth_meters <= 0.0 || column->height_meters <= 0.0 || missing_material) {
                queue_delete(element.id(), "removed invalid column");
            }
        } else if (const auto* beam = element.beam()) {
            const auto missing_material = beam->material_id != 0 && document.get_material(beam->material_id) == nullptr;
            const auto dx = beam->end.x - beam->start.x;
            const auto dy = beam->end.y - beam->start.y;
            if (beam->width_meters <= 0.0 || beam->height_meters <= 0.0 || std::sqrt((dx * dx) + (dy * dy)) <= 1.0e-9 || missing_material) {
                queue_delete(element.id(), "removed invalid beam");
            }
        } else if (const auto* stair = element.stair()) {
            const auto missing_material = stair->material_id != 0 && document.get_material(stair->material_id) == nullptr;
            const auto invalid_levels = document.find_ptr(stair->base_level_id) == nullptr || document.find_ptr(stair->base_level_id)->level() == nullptr ||
                (stair->top_level_id != 0 && (document.find_ptr(stair->top_level_id) == nullptr || document.find_ptr(stair->top_level_id)->level() == nullptr));
            if (stair->width_meters <= 0.0 || stair->total_rise_meters <= 0.0 || stair->total_run_meters <= 0.0 ||
                stair->riser_count <= 0 || stair->tread_count <= 0 || missing_material || invalid_levels) {
                queue_delete(element.id(), "removed invalid stair");
            }
        }
    }

    for (const auto element_id : elements_to_delete) {
        if (document.find_ptr(element_id) != nullptr) {
            document.delete_element(element_id);
        }
    }

    if (options.remove_duplicate_joins) {
        for (const auto& element : document.elements()) {
            const auto* wall = element.wall();
            if (wall == nullptr) {
                continue;
            }
            auto* mutable_element = document.find_ptr(element.id());
            auto* mutable_wall = mutable_element == nullptr ? nullptr : mutable_element->wall();
            if (mutable_wall == nullptr) {
                continue;
            }
            std::set<std::tuple<ElementId, long long, long long>> seen;
            std::vector<tbe::core::WallJoin> filtered;
            filtered.reserve(mutable_wall->joins.size());
            for (const auto& join : mutable_wall->joins) {
                const auto key = std::make_tuple(
                    join.other_wall_id,
                    static_cast<long long>(std::llround(join.point.x * 1000000.0)),
                    static_cast<long long>(std::llround(join.point.y * 1000000.0))
                );
                if (seen.insert(key).second) {
                    filtered.push_back(join);
                }
            }
            if (filtered.size() != mutable_wall->joins.size()) {
                mutable_wall->joins = std::move(filtered);
                mutable_element->touch();
                ++report.repaired_count;
                report.messages.push_back("removed duplicate wall joins");
            }
        }
    }

    if (options.regenerate_room_metrics) {
        document.recompute_all_rooms();
        ++report.repaired_count;
        report.messages.push_back("recomputed room metrics");
    }
    if (options.regenerate_geometry) {
        document.regenerate_dirty_geometry();
        ++report.repaired_count;
        report.messages.push_back("regenerated dirty geometry");
    }

    (void)document.dependency_graph();
    return report;
}

constexpr std::size_t kMaxUndoTransactions = 30;

template <typename UndoStack>
inline void push_capped_undo_transaction(UndoStack& undo_stack, SessionTransaction transaction) {
    if (undo_stack.size() >= kMaxUndoTransactions) {
        undo_stack.erase(undo_stack.begin());
    }
    undo_stack.push_back(std::move(transaction));
}

template <typename SessionImpl, typename Fn>
ApiVoidResult apply_mutation(SessionImpl& impl, const std::string& name, Fn&& fn) {
    const auto before = impl.project.to_json();
    try {
        fn(impl.document());
        const auto after = impl.project.to_json();
        if (after != before) {
            push_capped_undo_transaction(impl.undo_stack, SessionTransaction{
                .name = name,
                .before_json = before,
                .after_json = after,
            });
            impl.redo_stack.clear();
            impl.mark_all_derived_dirty();
            if (impl.performance_profile == PerformanceProfile::Performance && impl.compute_mode != ComputeMode::InteractivePreview) {
                (void)recompute_impl(impl, ComputeMode::Normal);
            }
        }
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

template <typename SessionImpl, typename T, typename Fn>
ApiResult<T> apply_mutation_with_value(SessionImpl& impl, const std::string& name, T& value, Fn&& fn) {
    const auto before = impl.project.to_json();
    try {
        fn(impl.document(), value);
        const auto after = impl.project.to_json();
        if (after != before) {
            push_capped_undo_transaction(impl.undo_stack, SessionTransaction{
                .name = name,
                .before_json = before,
                .after_json = after,
            });
            impl.redo_stack.clear();
            impl.mark_all_derived_dirty();
            if (impl.performance_profile == PerformanceProfile::Performance && impl.compute_mode != ComputeMode::InteractivePreview) {
                (void)recompute_impl(impl, ComputeMode::Normal);
            }
        }
        return success_result(std::move(value));
    } catch (const std::exception& error) {
        return error_result<T>(status_from_exception(error), error.what());
    }
}

template <typename T, typename Fn>
ApiResult<T> query_result(Fn&& fn) {
    try {
        return success_result(fn());
    } catch (const std::exception& error) {
        return error_result<T>(status_from_exception(error), error.what());
    }
}

ApiVoidResult query_void(const std::function<void()>& fn) {
    try {
        fn();
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

} // namespace

ApiVoidResult EngineSession::new_project(std::string project_name) {
    try {
        impl_->project = Project(std::move(project_name));
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->last_migration_report = MigrationReportDTO{};
        impl_->last_repair_report = RepairReportDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::current_project() const {
    return success_result(std::string(impl_->project.name()));
}

ApiVoidResult EngineSession::clear_project() {
    try {
        const auto current_name = std::string(impl_->project.name());
        impl_->project = Project(current_name.empty() ? "API Project" : current_name);
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->last_migration_report = MigrationReportDTO{};
        impl_->last_repair_report = RepairReportDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::load_project_json(std::string_view json) {
    return load_project_json_with_mode(json, LoadMode::Strict);
}

ApiVoidResult EngineSession::load_project_json_with_mode(std::string_view json, LoadMode mode) {
    try {
        std::string migrated_json;
        const auto detected_version = detect_schema_version_value(json);
        impl_->last_migration_report = migrate_json_to_current(json, migrated_json, detected_version, tbe::core::TBE_SCHEMA_VERSION);
        if (impl_->last_migration_report.error_count > 0) {
            return error_void(ApiStatus::InvalidArgument, impl_->last_migration_report.messages.front());
        }
        impl_->project = Project::from_json(migrated_json);
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->last_repair_report = RepairReportDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        const auto validation = impl_->document().validate_document();
        if (mode == LoadMode::Repair) {
            impl_->last_repair_report = repair_project_impl(*impl_, RepairOptionsDTO{});
            impl_->clear_caches();
            impl_->mark_all_derived_dirty();
            rebuild_spatial_index_impl(*impl_);
            return success_void();
        }
        if (mode == LoadMode::Strict && validation.error_count() > 0) {
            const auto detail = validation.issues.empty()
                ? std::string{"invalid project data"}
                : validation.issues.front().message;
            return error_void(ApiStatus::ValidationError, "strict load rejected invalid project data: " + detail);
        }
        if (mode == LoadMode::Tolerant && (validation.warning_count() > 0 || validation.error_count() > 0)) {
            ApiVoidResult result = success_void();
            result.message = "project loaded in tolerant mode with validation warnings";
            for (const auto& issue : validation.issues) {
                result.validation_issues.push_back(to_validation_issue(issue));
            }
            return result;
        }
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<int> EngineSession::get_schema_version() const {
    return success_result(tbe::core::TBE_SCHEMA_VERSION);
}

ApiResult<int> EngineSession::detect_schema_version_from_json(std::string_view json) const {
    return success_result(detect_schema_version_value(json));
}

ApiResult<std::string> EngineSession::migrate_project_json(std::string_view json, int from_version, int to_version) const {
    std::string migrated_json;
    auto report = migrate_json_to_current(json, migrated_json, from_version, to_version);
    if (report.error_count > 0) {
        return error_result<std::string>(ApiStatus::InvalidArgument, report.messages.empty() ? "migration failed" : report.messages.front());
    }
    return success_result(std::move(migrated_json));
}

ApiResult<MigrationReportDTO> EngineSession::get_last_migration_report() const {
    return success_result(impl_->last_migration_report);
}

ApiResult<RepairReportDTO> EngineSession::get_last_repair_report() const {
    return success_result(impl_->last_repair_report);
}

ApiResult<RepairReportDTO> EngineSession::repair_current_project(RepairOptionsDTO options) {
    impl_->last_repair_report = repair_project_impl(*impl_, options);
    impl_->clear_caches();
    impl_->mark_all_derived_dirty();
    rebuild_spatial_index_impl(*impl_);
    return success_result(impl_->last_repair_report);
}

ApiVoidResult EngineSession::export_project_package(const std::string& path, PackageExportOptionsDTO options) const {
    namespace fs = std::filesystem;
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) {
            return error_void(recompute.status, recompute.message);
        }
        const fs::path root(path);
        fs::create_directories(root / "exports");
        fs::create_directories(root / "debug");
        {
            std::ofstream project_file(root / "project.json");
            project_file << impl_->project.to_json();
        }
        {
            std::ofstream metadata_file(root / "metadata.json");
            metadata_file << "{\"schema_version\":" << tbe::core::TBE_SCHEMA_VERSION
                          << ",\"engine_version\":\"" << tbe::core::TBE_ENGINE_VERSION
                          << "\",\"project_name\":\"" << impl_->project.name() << "\"}";
        }
        if (options.include_floorplan_svg) {
            impl_->document().export_floorplan_svg(root / "exports" / "floorplan.svg");
        }
        if (options.include_walls_obj) {
            impl_->document().export_mesh_obj(root / "exports" / "walls.obj");
        }
        if (options.include_debug_report_json) {
            impl_->document().export_debug_report_json(root / "debug" / "debug_report.json");
        }
        {
            std::ofstream render_scene_file(root / "exports" / "render_scene.json");
            render_scene_file << render_scene_to_json(build_render_scene(impl_->document()));
        }
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::import_project_package(const std::string& path, LoadMode mode) {
    namespace fs = std::filesystem;
    try {
        const fs::path root(path);
        std::ifstream project_file(root / "project.json");
        if (!project_file) {
            return error_void(ApiStatus::NotFound, "project package is missing project.json");
        }
        std::ostringstream buffer;
        buffer << project_file.rdbuf();
        return load_project_json_with_mode(buffer.str(), mode);
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<ElementIdDTO> EngineSession::primary_level_id() const {
    try {
        ElementIdDTO primary_level{};
        for (const auto& element : impl_->document().elements()) {
            if (element.level() != nullptr) {
                primary_level.value = element.id();
                break;
            }
        }
        return success_result(primary_level);
    } catch (const std::exception& error) {
        return error_result<ElementIdDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<RenderSceneDTO> EngineSession::get_render_scene() const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) {
            return error_result<RenderSceneDTO>(recompute.status, recompute.message);
        }
        return success_result(build_render_scene(impl_->document()));
    } catch (const std::exception& error) {
        return error_result<RenderSceneDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json() const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        return success_result(render_scene_to_json(build_render_scene(
            impl_->document(), nullptr, RenderSceneDetail::Interactive)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json_full_primary() const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        return success_result(render_scene_to_json(build_render_scene(
            impl_->document(), nullptr, RenderSceneDetail::Interactive, RenderSceneStage::Primary)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json_primary(
    std::uint64_t active_level_id
) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        const auto& document = impl_->document();
        std::vector<std::pair<double, ElementId>> levels;
        for (const auto& element : document.elements()) {
            if (const auto* level = element.level(); level != nullptr) {
                levels.emplace_back(level->elevation_meters, element.id());
            }
        }
        std::sort(levels.begin(), levels.end());
        const auto active = std::find_if(levels.begin(), levels.end(), [active_level_id](const auto& entry) {
            return entry.second == active_level_id;
        });
        if (active == levels.end()) {
            return error_result<std::string>(ApiStatus::NotFound, "active render level does not exist");
        }
        const auto active_index = static_cast<int>(std::distance(levels.begin(), active));
        std::set<ElementId> visible_levels;
        for (auto index = std::max(0, active_index - 1);
             index <= std::min(static_cast<int>(levels.size()) - 1, active_index + 1);
             ++index) {
            visible_levels.insert(levels[static_cast<std::size_t>(index)].second);
        }
        return success_result(render_scene_to_json(build_render_scene(
            document,
            &visible_levels,
            RenderSceneDetail::Interactive,
            RenderSceneStage::Primary)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json_openings(
    std::uint64_t active_level_id
) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        const auto& document = impl_->document();
        std::vector<std::pair<double, ElementId>> levels;
        for (const auto& element : document.elements()) {
            if (const auto* level = element.level(); level != nullptr) {
                levels.emplace_back(level->elevation_meters, element.id());
            }
        }
        std::sort(levels.begin(), levels.end());
        const auto active = std::find_if(levels.begin(), levels.end(), [active_level_id](const auto& entry) {
            return entry.second == active_level_id;
        });
        if (active == levels.end()) {
            return error_result<std::string>(ApiStatus::NotFound, "active render level does not exist");
        }
        const auto active_index = static_cast<int>(std::distance(levels.begin(), active));
        std::set<ElementId> visible_levels;
        for (auto index = std::max(0, active_index - 1);
             index <= std::min(static_cast<int>(levels.size()) - 1, active_index + 1);
             ++index) {
            visible_levels.insert(levels[static_cast<std::size_t>(index)].second);
        }
        return success_result(render_scene_to_json(build_render_scene(
            document,
            &visible_levels,
            RenderSceneDetail::Interactive,
            RenderSceneStage::Openings)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json_near_level(
    std::uint64_t active_level_id,
    int adjacent_level_count
) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        const auto& document = impl_->document();
        std::vector<std::pair<double, ElementId>> levels;
        for (const auto& element : document.elements()) {
            if (const auto* level = element.level(); level != nullptr) {
                levels.emplace_back(level->elevation_meters, element.id());
            }
        }
        std::sort(levels.begin(), levels.end());
        const auto active = std::find_if(levels.begin(), levels.end(), [active_level_id](const auto& entry) {
            return entry.second == active_level_id;
        });
        if (active == levels.end()) {
            return error_result<std::string>(ApiStatus::NotFound, "active render level does not exist");
        }
        const auto radius = std::max(0, adjacent_level_count);
        const auto active_index = static_cast<int>(std::distance(levels.begin(), active));
        std::set<ElementId> visible_levels;
        for (auto index = std::max(0, active_index - radius);
             index <= std::min(static_cast<int>(levels.size()) - 1, active_index + radius);
             ++index) {
            visible_levels.insert(levels[static_cast<std::size_t>(index)].second);
        }
        return success_result(render_scene_to_json(build_render_scene(
            document, &visible_levels, RenderSceneDetail::Interactive)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_section_scene_json(Vec2 start, Vec2 end) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        return success_result(render_scene_to_json(build_section_scene(impl_->document(), start, end)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::export_render_scene_json(const std::string& path) const {
    namespace fs = std::filesystem;
    try {
        // A render export is a viewport operation.  Do not block it on
        // schedules, material takeoff, or the full validation report; those
        // expensive derived products are generated by their explicit report
        // APIs.  Normal mode still refreshes room-dependent scene data.
        auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
        if (!recompute.ok()) {
            return error_void(recompute.status, recompute.message);
        }
        const fs::path output(path);
        if (!output.parent_path().empty()) {
            fs::create_directories(output.parent_path());
        }
        std::ofstream file(output);
        if (!file) {
            return error_void(ApiStatus::InternalError, "failed to open render scene export path");
        }
        file << render_scene_to_json(build_render_scene(impl_->document()));
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::save_project_json() const {
    // Project JSON is the semantic source of truth. Saving it must not force
    // room discovery, schedules or material-cost takeoff; those are explicit
    // report operations. Geometry is regenerated lazily when a viewport or
    // export asks for it.
    ApiResult<std::string> result = query_result<std::string>([&]() {
        return impl_->project.to_json();
    });
    result.freshness = impl_->freshness.exports;
    if (result.freshness != FreshnessState::Clean) {
        result.message = "project JSON saved; derived report data remains stale";
    }
    return result;
}

ApiResult<std::string> EngineSession::save_project_json_cached(bool allow_stale) const {
    if (!allow_stale) {
        return save_project_json();
    }
    ApiResult<std::string> result = query_result<std::string>([&]() {
        return impl_->project.to_json();
    });
    result.freshness = impl_->freshness.exports;
    if (impl_->freshness.exports != FreshnessState::Clean) {
        result.message = "project JSON may include stale derived metrics";
    }
    return result;
}

ApiResult<std::string> EngineSession::get_engine_version() const {
    return success_result(std::string(kEngineVersion));
}

ApiResult<std::string> EngineSession::get_core_version() const {
    return success_result(std::string(kCoreVersion));
}

ApiResult<std::string> EngineSession::get_api_version() const {
    return success_result(std::string(kApiVersion));
}

ApiVoidResult EngineSession::set_performance_profile(PerformanceProfile profile) {
    impl_->performance_profile = profile;
    return success_void();
}

ApiResult<PerformanceProfile> EngineSession::get_performance_profile() const {
    return success_result(impl_->performance_profile);
}

ApiVoidResult EngineSession::set_compute_mode(ComputeMode mode) {
    impl_->compute_mode = mode;
    return success_void();
}

ApiResult<ComputeMode> EngineSession::get_compute_mode() const {
    return success_result(impl_->compute_mode);
}

ApiResult<ElementIdDTO> EngineSession::create_residential_template(int building_count, int story_count) {
    ElementIdDTO primary_level{};
    try {
        // Build outside the live session first.  A malformed template can
        // therefore never leave the user with a half-created project.
        auto template_project = make_residential_template(building_count, story_count);
        impl_->project = std::move(template_project);
        for (const auto& element : impl_->document().elements()) {
            if (element.level() != nullptr) {
                primary_level.value = element.id();
                break;
            }
        }
        if (primary_level.value == 0) {
            return error_result<ElementIdDTO>(ApiStatus::InternalError, "residential template did not create a level");
        }
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->mark_all_derived_dirty();
        (void)recompute_impl(*impl_, ComputeMode::InteractivePreview);
        rebuild_spatial_index_impl(*impl_);
        return success_result(primary_level);
    } catch (const std::exception& error) {
        return error_result<ElementIdDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<ElementIdDTO> EngineSession::create_showcase_template(int template_kind) {
    ElementIdDTO primary_level{};
    try {
        auto template_project = make_showcase_template(template_kind);
        impl_->project = std::move(template_project);
        for (const auto& element : impl_->document().elements()) {
            if (element.level() != nullptr) {
                primary_level.value = element.id();
                break;
            }
        }
        if (primary_level.value == 0) {
            return error_result<ElementIdDTO>(ApiStatus::InternalError, "showcase template did not create a level");
        }
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->mark_all_derived_dirty();
        (void)recompute_impl(*impl_, ComputeMode::InteractivePreview);
        rebuild_spatial_index_impl(*impl_);
        return success_result(primary_level);
    } catch (const std::exception& error) {
        return error_result<ElementIdDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<DirtySummaryDTO> EngineSession::get_dirty_summary() const {
    return success_result(build_dirty_summary(impl_->freshness));
}

ApiResult<FreshnessSummaryDTO> EngineSession::get_freshness_summary() const {
    return success_result(impl_->freshness);
}

ApiVoidResult EngineSession::recompute_dirty() {
    return recompute_impl(*impl_, impl_->compute_mode);
}

ApiVoidResult EngineSession::recompute_all_final() {
    return recompute_impl(*impl_, ComputeMode::FinalExact);
}

ApiVoidResult EngineSession::rebuild_spatial_index() {
    return query_void([&]() {
        ensure_spatial_index(*impl_);
    });
}

ApiResult<std::uint64_t> EngineSession::spatial_index_version() const {
    ensure_spatial_index(*impl_);
    return success_result(impl_->spatial_index_version);
}

ApiResult<SpatialIndexStatsDTO> EngineSession::spatial_index_stats() const {
    ensure_spatial_index(*impl_);
    std::size_t total_entries = 0;
    std::size_t total_buckets = 0;
    std::size_t total_bucket_occupancy = 0;
    std::size_t max_bucket_occupancy = 0;
    for (const auto& [_, level_index] : impl_->spatial_index_by_level) {
        total_entries += level_index.entries.size();
        total_buckets += level_index.buckets.size();
        for (const auto& [__, indices] : level_index.buckets) {
            total_bucket_occupancy += indices.size();
            max_bucket_occupancy = std::max(max_bucket_occupancy, indices.size());
        }
    }
    return success_result(SpatialIndexStatsDTO{
        .version = impl_->spatial_index_version,
        .element_bounds_count = total_entries,
        .bucket_count = total_buckets,
        .average_bucket_occupancy = total_buckets == 0 ? 0.0 : static_cast<double>(total_bucket_occupancy) / static_cast<double>(total_buckets),
        .max_bucket_occupancy = max_bucket_occupancy,
        .dirty = impl_->spatial_index_dirty,
    });
}

ApiResult<std::vector<ElementSummaryDTO>> EngineSession::query_rect(ElementIdDTO level_id, AABB2D bounds) const {
    ensure_spatial_index(*impl_);
    const auto* level_index = find_level_spatial_index(*impl_, level_id.value);
    if (level_index == nullptr) {
        return error_result<std::vector<ElementSummaryDTO>>(ApiStatus::NotFound, "level spatial index not found");
    }

    std::vector<ElementSummaryDTO> result;
    for (const auto entry_index : query_level_indices(*level_index, bounds)) {
        const auto& entry = level_index->entries.at(entry_index);
        const auto* element = impl_->document().find_ptr(entry.element_id);
        result.push_back(ElementSummaryDTO{
            .id = to_id(entry.element_id),
            .kind = entry.kind,
            .name = element == nullptr ? std::string{} : std::string(element->name()),
        });
    }
    return success_result(std::move(result));
}

ApiResult<ElementIdDTO> EngineSession::create_level(std::string name, double elevation_meters, double default_wall_height_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_level", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_level(std::move(name), elevation_meters, default_wall_height_meters));
    });
}

ApiVoidResult EngineSession::update_level(
    std::uint64_t level_id,
    std::optional<std::string> name,
    std::optional<double> elevation_meters,
    std::optional<double> default_wall_height_meters
) {
    return apply_mutation(*impl_, "update_level", [&](Document& document) {
        document.update_level(level_id, std::move(name), elevation_meters, default_wall_height_meters);
    });
}

ApiVoidResult EngineSession::move_level_elevation(std::uint64_t level_id, double elevation_meters) {
    return apply_mutation(*impl_, "move_level_elevation", [&](Document& document) {
        document.move_level_elevation(level_id, elevation_meters);
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::copy_elements_to_levels(
    const std::vector<ElementIdDTO>& element_ids,
    const std::vector<ElementIdDTO>& target_level_ids
) {
    std::vector<ElementIdDTO> out_ids;
    return apply_mutation_with_value(*impl_, "copy_elements_to_levels", out_ids, [&](Document& document, std::vector<ElementIdDTO>& out) {
        std::vector<ElementId> raw_elem_ids;
        raw_elem_ids.reserve(element_ids.size());
        for (const auto id : element_ids) raw_elem_ids.push_back(id.value);

        std::vector<ElementId> raw_target_ids;
        raw_target_ids.reserve(target_level_ids.size());
        for (const auto id : target_level_ids) raw_target_ids.push_back(id.value);

        const auto created = document.copy_elements_to_levels(raw_elem_ids, raw_target_ids);
        out.reserve(created.size());
        for (const auto id : created) out.push_back(to_id(id));
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::copy_level_elements(
    ElementIdDTO source_level_id,
    const std::vector<ElementIdDTO>& target_level_ids
) {
    std::vector<ElementIdDTO> out_ids;
    return apply_mutation_with_value(*impl_, "copy_level_elements", out_ids, [&](Document& document, std::vector<ElementIdDTO>& out) {
        std::vector<ElementId> raw_target_ids;
        raw_target_ids.reserve(target_level_ids.size());
        for (const auto id : target_level_ids) raw_target_ids.push_back(id.value);

        const auto created = document.copy_level_elements(source_level_id.value, raw_target_ids);
        out.reserve(created.size());
        for (const auto id : created) out.push_back(to_id(id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_wall(
    std::string name,
    Vec2 start,
    Vec2 end,
    double thickness_meters,
    double height_meters,
    std::uint64_t level_id,
    std::uint64_t wall_type_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_wall", created, [&](Document& document, ElementIdDTO& out) {
        if (wall_type_id == 0) {
            wall_type_id = tbe::core::find_default_project_catalog(document).basic_wall_type;
        }
        out = to_id(document.create_wall(
            std::move(name),
            Line2{.start = to_point(start), .end = to_point(end)},
            thickness_meters,
            height_meters,
            level_id,
            0,
            wall_type_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_curved_wall(
    std::string name,
    Vec2 start,
    Vec2 end,
    Vec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians,
    double thickness_meters,
    double height_meters,
    std::uint64_t level_id,
    std::uint64_t wall_type_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_curved_wall", created, [&](Document& document, ElementIdDTO& out) {
        if (wall_type_id == 0) {
            wall_type_id = tbe::core::find_default_project_catalog(document).basic_wall_type;
        }
        out = to_id(document.create_curved_wall(
            std::move(name),
            Line2{.start = to_point(start), .end = to_point(end)},
            tbe::core::WallArcData{
                .center = to_point(center),
                .radius_meters = radius_meters,
                .start_angle_radians = start_angle_radians,
                .sweep_radians = sweep_radians,
            },
            thickness_meters,
            height_meters,
            level_id,
            0,
            wall_type_id));
    });
}

ApiVoidResult EngineSession::set_wall_type(std::uint64_t wall_id, std::uint64_t wall_type_id) {
    return apply_mutation(*impl_, "set_wall_type", [&](Document& document) {
        document.set_wall_type(wall_id, wall_type_id);
    });
}

ApiResult<ElementIdDTO> EngineSession::create_wall_type(
    ApiWallTypeCategory category,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_wall_type", created, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        auto wall_type_id = document.create_wall_type(std::move(name), std::move(core_layers), to_core_wall_type_category(category));
        if (core_start_layer >= 0 || core_end_layer >= 0) {
            auto wall_type = *document.get_wall_type(wall_type_id);
            wall_type.core_start_layer = core_start_layer;
            wall_type.core_end_layer = core_end_layer;
            document.update_wall_type(std::move(wall_type));
        }
        out = to_id(wall_type_id);
    });
}

ApiResult<ElementIdDTO> EngineSession::upsert_wall_type_for_wall(
    std::uint64_t wall_id,
    ApiWallTypeCategory category,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO selected{};
    return apply_mutation_with_value(*impl_, "upsert_wall_type_for_wall", selected, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        const auto wall_type_id = document.upsert_wall_type_for_wall(
            wall_id,
            std::move(name),
            std::move(core_layers),
            to_core_wall_type_category(category),
            core_start_layer,
            core_end_layer);
        out = to_id(wall_type_id);
    });
}

ApiVoidResult EngineSession::update_wall_type(WallTypeDTO wall_type) {
    return apply_mutation(*impl_, "update_wall_type", [&](Document& document) {
        tbe::core::WallTypeData core_type{
            .wall_type_id = wall_type.id.value,
            .name = std::move(wall_type.name),
            .category = to_core_wall_type_category(wall_type.category),
            .core_start_layer = wall_type.core_start_layer,
            .core_end_layer = wall_type.core_end_layer,
        };
        core_type.layers = to_core_layers(wall_type.layers);
        document.update_wall_type(std::move(core_type));
    });
}

ApiResult<std::vector<WallTypeDTO>> EngineSession::list_wall_types() const {
    return query_result<std::vector<WallTypeDTO>>([&]() {
        std::vector<WallTypeDTO> rows;
        for (const auto& [wall_type_id, wall_type] : impl_->document().wall_types()) {
        WallTypeDTO row{
                .id = to_id(wall_type_id),
                .name = wall_type.name,
                .category = to_api_wall_type_category(wall_type.category),
                .total_thickness_meters = std::accumulate(wall_type.layers.begin(), wall_type.layers.end(), 0.0, [](double total, const auto& layer) { return total + layer.thickness_meters; }),
                .core_start_layer = wall_type.core_start_layer,
                .core_end_layer = wall_type.core_end_layer,
            };
            for (const auto& layer : wall_type.layers) {
                row.layers.push_back(AssemblyLayerDTO{
                    .material_id = to_id(layer.material_id),
                    .thickness_meters = layer.thickness_meters,
                    .function = to_api_layer_function(layer.function),
                    .priority = layer.priority,
                    .structural = layer.structural,
                    .side = to_api_layer_side(layer.side),
                    .wraps_openings = layer.wraps_openings,
                    .wraps_ends = layer.wraps_ends,
                });
            }
            rows.push_back(std::move(row));
        }
        return rows;
    });
}

ApiVoidResult EngineSession::set_wall_level_constraints(
    std::uint64_t wall_id,
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    double base_offset_meters,
    double top_offset_meters,
    ApiWallHeightMode height_mode
) {
    return apply_mutation(*impl_, "set_wall_level_constraints", [&](Document& document) {
        document.set_wall_level_constraints(
            wall_id,
            base_level_id,
            top_level_id,
            base_offset_meters,
            top_offset_meters,
            to_core_wall_height_mode(height_mode)
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_door(std::string name, std::uint64_t host_wall_id, double offset_meters, double width_meters, double height_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_door", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_door(std::move(name), host_wall_id, offset_meters, width_meters, height_meters));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_window(
    std::string name,
    std::uint64_t host_wall_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_window", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_window(std::move(name), host_wall_id, offset_meters, width_meters, height_meters, sill_height_meters));
    });
}

ApiVoidResult EngineSession::set_opening_level_lock(std::uint64_t opening_id, bool locked) {
    return apply_mutation(*impl_, "set_opening_level_lock", [&](Document& document) {
        document.set_opening_level_lock(opening_id, locked);
    });
}

ApiVoidResult EngineSession::set_opening_level(std::uint64_t opening_id, std::uint64_t level_id) {
    return apply_mutation(*impl_, "set_opening_level", [&](Document& document) {
        document.set_opening_level(opening_id, level_id);
    });
}

ApiVoidResult EngineSession::set_opening_level_constraint(
    std::uint64_t opening_id,
    std::uint64_t level_id,
    double level_offset_meters
) {
    return apply_mutation(*impl_, "set_opening_level_constraint", [&](Document& document) {
        document.set_opening_level_constraint(opening_id, level_id, level_offset_meters);
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::create_elements_from_profile(ProfileDraftDTO draft) {
    std::vector<ElementIdDTO> created;
    return apply_mutation_with_value(*impl_, "create_elements_from_profile", created, [&](Document& document, std::vector<ElementIdDTO>& out) {
        tbe::core::ProfileDraft core_draft{
            .mode = to_core_profile_mode(draft.mode),
            .target_kind = to_core_profile_target(draft.target_kind),
            .level_id = draft.level_id.value,
            .closed = draft.closed,
            .thickness_meters = draft.thickness_meters,
            .height_meters = draft.height_meters,
            .vertical_offset_meters = draft.vertical_offset_meters,
            .material_id = draft.material_id.value,
            .assembly_id = draft.assembly_id.value,
            .roof_type = to_core_roof_type(draft.roof_type),
        };
        core_draft.points.reserve(draft.points.size());
        for (const auto& point : draft.points) {
            core_draft.points.push_back(to_point(point));
        }
        core_draft.picked_wall_ids.reserve(draft.picked_wall_ids.size());
        for (const auto& wall_id : draft.picked_wall_ids) {
            core_draft.picked_wall_ids.push_back(wall_id.value);
        }
        for (const auto id : document.create_elements_from_profile(core_draft)) {
            out.push_back(to_id(id));
        }
    });
}

ApiResult<std::vector<RoomDTO>> EngineSession::detect_rooms() {
    std::vector<RoomDTO> rooms;
    auto result = apply_mutation_with_value(*impl_, "detect_rooms", rooms, [&](Document& document, std::vector<RoomDTO>& out) {
        const auto room_ids = document.detect_rooms();
        out.reserve(room_ids.size());
        for (const auto room_id : room_ids) {
            const auto* element = document.find_ptr(room_id);
            if (element != nullptr && element->room() != nullptr) {
                out.push_back(to_room_dto(*element));
            }
        }
    });
    if (result.ok() && result.value.has_value()) {
        impl_->cached_rooms = *result.value;
        impl_->freshness.room_metrics = FreshnessState::Clean;
        impl_->freshness.geometry = dirty_or_stale(impl_->freshness.geometry);
        impl_->freshness.schedules = dirty_or_stale(impl_->freshness.schedules);
        result.freshness = FreshnessState::Clean;
    }
    return result;
}

ApiVoidResult EngineSession::auto_join_walls() {
    return apply_mutation(*impl_, "auto_join_walls", [&](Document& document) {
        document.auto_join_walls();
    });
}

ApiVoidResult EngineSession::set_wall_axis(std::uint64_t wall_id, Vec2 start, Vec2 end) {
    return apply_mutation(*impl_, "set_wall_axis", [&](Document& document) {
        document.set_wall_axis_with_joins(wall_id, Line2{.start = to_point(start), .end = to_point(end)});
    });
}

ApiVoidResult EngineSession::set_wall_join_allowed(std::uint64_t wall_id, bool start_allowed, bool end_allowed) {
    return apply_mutation(*impl_, "set_wall_join_allowed", [&](Document& document) {
        document.set_wall_join_allowed(wall_id, start_allowed, end_allowed);
    });
}

ApiVoidResult EngineSession::flip_wall(std::uint64_t wall_id) {
    return apply_mutation(*impl_, "flip_wall", [&](Document& document) {
        document.flip_wall(wall_id);
    });
}

ApiVoidResult EngineSession::set_curved_wall_geometry(
    std::uint64_t wall_id,
    Vec2 start,
    Vec2 end,
    Vec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians
) {
    return apply_mutation(*impl_, "set_curved_wall_geometry", [&](Document& document) {
        document.set_curved_wall_geometry(
            wall_id,
            Line2{.start = to_point(start), .end = to_point(end)},
            tbe::core::WallArcData{
                .center = to_point(center),
                .radius_meters = radius_meters,
                .start_angle_radians = start_angle_radians,
                .sweep_radians = sweep_radians,
            }
        );
    });
}

ApiVoidResult EngineSession::trim_extend_walls(
    std::uint64_t first_wall_id,
    bool first_uses_start,
    std::uint64_t second_wall_id,
    bool second_uses_start
) {
    return apply_mutation(*impl_, "trim_extend_walls", [&](Document& document) {
        document.trim_extend_walls(
            first_wall_id,
            first_uses_start,
            second_wall_id,
            second_uses_start
        );
    });
}

ApiVoidResult EngineSession::update_wall_properties(std::uint64_t wall_id, double thickness_meters, double height_meters, std::uint64_t wall_type_id) {
    return apply_mutation(*impl_, "update_wall_properties", [&](Document& document) {
        document.set_wall_properties(wall_id, thickness_meters, height_meters, wall_type_id);
    });
}

ApiVoidResult EngineSession::set_element_assembly(std::uint64_t element_id, std::uint64_t assembly_id) {
    return apply_mutation(*impl_, "set_element_assembly", [&](Document& document) {
        document.set_element_assembly(element_id, assembly_id);
    });
}

ApiVoidResult EngineSession::apply_material_to_element(std::uint64_t element_id, std::uint64_t material_id) {
    return apply_mutation(*impl_, "apply_material_to_element", [&](Document& document) {
        document.set_element_material(element_id, material_id);
    });
}

ApiVoidResult EngineSession::set_element_family_reference(
    std::uint64_t element_id,
    std::string family_asset_id,
    std::string family_name,
    std::string family_type_id,
    std::string family_type_name,
    std::string family_category,
    std::string family_asset_path,
    std::string family_parameter_definitions_json,
    std::string family_parameter_values_json,
    std::string family_plan_svg
) {
    return apply_mutation(*impl_, "set_element_family_reference", [&](Document& document) {
        document.set_element_family_reference(
            element_id,
            std::move(family_asset_id),
            std::move(family_name),
            std::move(family_type_id),
            std::move(family_type_name),
            std::move(family_category),
            std::move(family_asset_path),
            std::move(family_parameter_definitions_json),
            std::move(family_parameter_values_json),
            std::move(family_plan_svg)
        );
    });
}

ApiVoidResult EngineSession::move_element(std::uint64_t element_id, double delta_x, double delta_y) {
    return apply_mutation(*impl_, "move_element", [&](Document& document) {
        document.move_element(element_id, {.x = delta_x, .y = delta_y});
    });
}

ApiVoidResult EngineSession::rotate_element(std::uint64_t element_id, double angle_radians, double center_x, double center_y) {
    return apply_mutation(*impl_, "rotate_element", [&](Document& document) {
        document.rotate_element(element_id, angle_radians, {.x = center_x, .y = center_y});
    });
}

ApiVoidResult EngineSession::update_family_instance(
    std::uint64_t element_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::vector<Vec3> vertices,
    std::vector<std::uint32_t> indices
) {
    return apply_mutation(*impl_, "update_family_instance", [&](Document& document) {
        MeshBuffer mesh{};
        mesh.vertices.reserve(vertices.size());
        for (const auto& vertex : vertices) {
            mesh.vertices.push_back(Point3{.x = vertex.x, .y = vertex.y, .z = vertex.z});
        }
        mesh.indices = std::move(indices);
        document.update_family_instance(
            element_id,
            to_point(position),
            width_meters,
            depth_meters,
            height_meters,
            std::move(mesh)
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_material(
    std::string name,
    ApiMaterialCategory category,
    std::optional<double> density_kg_per_m3,
    std::optional<double> unit_cost,
    std::string display_color
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_material", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_material(
            std::move(name),
            to_core_material_category(category),
            density_kg_per_m3,
            unit_cost,
            {},
            std::move(display_color)
        ));
    });
}

ApiVoidResult EngineSession::update_material(MaterialDTO material) {
    return apply_mutation(*impl_, "update_material", [&](Document& document) {
        document.update_material(tbe::core::MaterialDefinition{
            .material_id = material.id.value,
            .name = std::move(material.name),
            .category = to_core_material_category(material.category),
            .density_kg_per_m3 = material.density_kg_per_m3,
            .unit_cost = material.unit_cost,
            .display_color = std::move(material.display_color),
        });
    });
}

ApiResult<std::vector<MaterialDTO>> EngineSession::list_materials() const {
    return query_result<std::vector<MaterialDTO>>([&]() {
        std::vector<MaterialDTO> rows;
        for (const auto& [material_id, material] : impl_->document().materials()) {
            rows.push_back(MaterialDTO{
                .id = to_id(material_id),
                .name = material.name,
                .category = to_api_material_category(material.category),
                .density_kg_per_m3 = material.density_kg_per_m3,
                .unit_cost = material.unit_cost,
                .display_color = material.display_color,
            });
        }
        return rows;
    });
}

ApiResult<ElementIdDTO> EngineSession::create_layered_assembly(
    ApiLayeredAssemblyKind kind,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_layered_assembly", created, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        auto assembly_id = document.create_layered_assembly(to_core_assembly_kind(kind), std::move(name), std::move(core_layers));
        if (core_start_layer >= 0 || core_end_layer >= 0) {
            auto assembly = *document.get_layered_assembly(assembly_id);
            assembly.core_start_layer = core_start_layer;
            assembly.core_end_layer = core_end_layer;
            document.update_layered_assembly(std::move(assembly));
        }
        out = to_id(assembly_id);
    });
}

ApiVoidResult EngineSession::update_layered_assembly(LayeredAssemblyDTO assembly) {
    return apply_mutation(*impl_, "update_layered_assembly", [&](Document& document) {
        tbe::core::LayeredAssemblyData core_assembly{
            .assembly_id = assembly.id.value,
            .kind = to_core_assembly_kind(assembly.kind),
            .name = std::move(assembly.name),
        };
        core_assembly.layers = to_core_layers(assembly.layers);
        core_assembly.core_start_layer = assembly.core_start_layer;
        core_assembly.core_end_layer = assembly.core_end_layer;
        document.update_layered_assembly(std::move(core_assembly));
    });
}

ApiResult<std::vector<LayeredAssemblyDTO>> EngineSession::list_layered_assemblies() const {
    return query_result<std::vector<LayeredAssemblyDTO>>([&]() {
        std::vector<LayeredAssemblyDTO> rows;
        for (const auto& [assembly_id, assembly] : impl_->document().layered_assemblies()) {
            LayeredAssemblyDTO row{
                .id = to_id(assembly_id),
                .kind = to_api_assembly_kind(assembly.kind),
                .name = assembly.name,
                .core_start_layer = assembly.core_start_layer,
                .core_end_layer = assembly.core_end_layer,
            };
            for (const auto& layer : assembly.layers) {
                row.layers.push_back(AssemblyLayerDTO{
                    .material_id = to_id(layer.material_id),
                    .thickness_meters = layer.thickness_meters,
                    .function = to_api_layer_function(layer.function),
                    .priority = layer.priority,
                    .structural = layer.structural,
                    .side = to_api_layer_side(layer.side),
                    .wraps_openings = layer.wraps_openings,
                    .wraps_ends = layer.wraps_ends,
                });
            }
            rows.push_back(std::move(row));
        }
        return rows;
    });
}

ApiVoidResult EngineSession::update_roof_properties(
    std::uint64_t roof_id, ApiRoofType roof_type,
    std::optional<double> slope_degrees, std::optional<double> overhang_meters
) {
    return apply_mutation(*impl_, "update_roof_properties", [&](Document& document) {
        document.update_roof_properties(roof_id, to_core_roof_type(roof_type), slope_degrees, overhang_meters);
    });
}

ApiVoidResult EngineSession::set_roof_level(std::uint64_t roof_id, std::uint64_t level_id) {
    return apply_mutation(*impl_, "set_roof_level", [&](Document& document) {
        document.set_roof_level(roof_id, level_id);
    });
}

ApiVoidResult EngineSession::set_structural_wall_cut(std::uint64_t wall_id, std::uint64_t cutter_id, bool enabled, double clearance_meters) {
    return apply_mutation(*impl_, "set_structural_wall_cut", [&](Document& document) {
        document.set_structural_wall_cut(wall_id, cutter_id, enabled, clearance_meters);
    });
}

ApiVoidResult EngineSession::set_beam_column_join(std::uint64_t beam_id, std::uint64_t column_id, bool enabled) {
    return apply_mutation(*impl_, "set_beam_column_join", [&](Document& document) {
        document.set_beam_column_join(beam_id, column_id, enabled);
    });
}

ApiResult<ElementIdDTO> EngineSession::split_wall(std::uint64_t wall_id, double offset_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "split_wall", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.split_wall(wall_id, offset_meters));
    });
}

ApiVoidResult EngineSession::delete_element(std::uint64_t element_id) {
    return apply_mutation(*impl_, "delete_element", [&](Document& document) {
        document.delete_element(element_id);
    });
}

ApiVoidResult EngineSession::move_hosted_opening(std::uint64_t opening_id, double offset_meters) {
    return apply_mutation(*impl_, "move_hosted_opening", [&](Document& document) {
        document.move_hosted_opening(opening_id, offset_meters);
    });
}

ApiVoidResult EngineSession::resize_door(std::uint64_t door_id, double width_meters, double height_meters) {
    return apply_mutation(*impl_, "resize_door", [&](Document& document) {
        document.resize_door(door_id, width_meters, height_meters);
    });
}

ApiVoidResult EngineSession::resize_window(std::uint64_t window_id, double width_meters, double height_meters, double sill_height_meters) {
    return apply_mutation(*impl_, "resize_window", [&](Document& document) {
        document.resize_window(window_id, width_meters, height_meters, sill_height_meters);
    });
}

ApiVoidResult EngineSession::update_hosted_opening(
    std::uint64_t opening_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    return apply_mutation(*impl_, "update_hosted_opening", [&](Document& document) {
        document.update_hosted_opening(
            opening_id,
            offset_meters,
            width_meters,
            height_meters,
            sill_height_meters
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_floor_system_for_room(std::uint64_t room_id, std::uint64_t assembly_id) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_floor_system_for_room", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_floor_system_for_room(room_id, assembly_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_ceiling_system_for_room(std::uint64_t room_id, std::uint64_t assembly_id, double height_offset_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_ceiling_system_for_room", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_ceiling_system_for_room(room_id, assembly_id, height_offset_meters));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_roof(
    std::uint64_t level_id,
    std::vector<Vec2> boundary_polygon,
    ApiRoofType roof_type,
    double thickness_meters,
    std::uint64_t material_id,
    std::uint64_t assembly_id,
    std::optional<double> slope_degrees,
    std::optional<double> overhang_meters
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_roof", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_roof(
            level_id,
            to_point_list(boundary_polygon),
            to_core_roof_type(roof_type),
            thickness_meters,
            material_id,
            assembly_id,
            slope_degrees,
            overhang_meters
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_column(
    std::uint64_t level_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::uint64_t material_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_column", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_column(level_id, to_point(position), width_meters, depth_meters, height_meters, material_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_proxy(
    std::string name,
    std::uint64_t level_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::vector<Vec3> vertices,
    std::vector<std::uint32_t> indices
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_proxy", created, [&](Document& document, ElementIdDTO& out) {
        if (vertices.empty() || indices.empty() || indices.size() % 3 != 0) {
            throw std::invalid_argument("family proxy mesh must contain triangles");
        }
        for (const auto index : indices) {
            if (index >= vertices.size()) {
                throw std::invalid_argument("family proxy mesh index is out of range");
            }
        }
        MeshBuffer mesh{};
        mesh.vertices.reserve(vertices.size());
        for (const auto& vertex : vertices) {
            mesh.vertices.push_back(Point3{.x = vertex.x, .y = vertex.y, .z = vertex.z});
        }
        mesh.indices = std::move(indices);
        out = to_id(document.create_proxy(
            std::move(name),
            level_id,
            to_point(position),
            width_meters,
            depth_meters,
            height_meters,
            std::move(mesh)
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_beam(
    std::uint64_t level_id,
    Vec2 start,
    Vec2 end,
    double width_meters,
    double height_meters,
    std::uint64_t material_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_beam", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_beam(level_id, to_point(start), to_point(end), width_meters, height_meters, material_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_stair(
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    Vec2 start,
    Vec2 direction,
    double width_meters,
    double total_rise_meters,
    double total_run_meters,
    int riser_count,
    int tread_count,
    std::uint64_t material_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_stair", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_stair(
            base_level_id,
            top_level_id,
            to_point(start),
            to_point(direction),
            width_meters,
            total_rise_meters,
            total_run_meters,
            riser_count,
            tread_count,
            material_id
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_stair_layout(
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    const std::vector<Vec2>& path_points,
    double width_meters,
    double total_rise_meters,
    int riser_count,
    int tread_count,
    double landing_depth_meters,
    int layout_kind,
    bool railing_enabled,
    std::uint64_t material_id
) {
    if (layout_kind < 0 || layout_kind > 2) {
        return error_result<ElementIdDTO>(ApiStatus::InvalidArgument, "stair layout kind is invalid");
    }
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_stair_layout", created, [&](Document& document, ElementIdDTO& out) {
        std::vector<tbe::core::Point2> points;
        points.reserve(path_points.size());
        for (const auto& point : path_points) {
            points.push_back(to_point(point));
        }
        out = to_id(document.create_stair_layout(
            base_level_id,
            top_level_id,
            std::move(points),
            width_meters,
            total_rise_meters,
            riser_count,
            tread_count,
            landing_depth_meters,
            static_cast<tbe::core::StairLayoutKind>(layout_kind),
            railing_enabled,
            material_id
        ));
    });
}

ApiVoidResult EngineSession::update_stair_layout(
    std::uint64_t stair_id,
    const std::vector<Vec2>& path_points,
    double width_meters,
    double landing_depth_meters,
    int layout_kind,
    bool railing_enabled
) {
    if (layout_kind < 0 || layout_kind > 2) {
        return error_void(ApiStatus::InvalidArgument, "stair layout kind is invalid");
    }
    return apply_mutation(*impl_, "update_stair_layout", [&](Document& document) {
        std::vector<tbe::core::Point2> points;
        points.reserve(path_points.size());
        for (const auto& point : path_points) {
            points.push_back(to_point(point));
        }
        document.update_stair_layout(
            stair_id,
            std::move(points),
            width_meters,
            landing_depth_meters,
            static_cast<tbe::core::StairLayoutKind>(layout_kind),
            railing_enabled
        );
    });
}

ApiVoidResult EngineSession::undo() {
    if (impl_->undo_stack.empty()) {
        return error_void(ApiStatus::NotFound, "no API undo transaction available");
    }
    try {
        auto transaction = impl_->undo_stack.back();
        impl_->undo_stack.pop_back();
        impl_->project = Project::from_json(transaction.before_json);
        impl_->redo_stack.push_back(std::move(transaction));
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::export_ifc(const std::string& path) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) return error_void(recompute.status, recompute.message);
        tbe::core::IfcExchangeReport report;
        tbe::core::export_ifc(impl_->document(), path, &report);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::import_ifc(const std::string& path, LoadMode mode) {
    try {
        tbe::core::IfcExchangeReport report;
        auto imported = tbe::core::import_ifc(path, std::filesystem::path(path).stem().string(), &report);
        if (report.imported_elements == 0 && !report.warnings.empty()) {
            return error_void(ApiStatus::InvalidArgument, report.warnings.front());
        }
        const auto before = impl_->project.to_json();
        impl_->project = Project(std::string(imported.name()));
        impl_->project.active_document() = std::move(imported);
        // IFC import returns a raw Document, so it bypasses Project's normal
        // constructor bootstrap. Re-enter the same catalog/migration
        // boundary used by new projects and JSON loads before exposing the
        // imported document to the session or Flutter.
        impl_->project.active_document().normalize_wall_type_sources();
        (void)tbe::core::ensure_default_project_catalog(impl_->project.active_document());
        impl_->clear_caches();
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        if (mode == LoadMode::Repair) {
            (void)repair_project_impl(*impl_, RepairOptionsDTO{});
        }
        impl_->undo_stack.clear();
        impl_->undo_stack.push_back(SessionTransaction{"Import IFC", before, impl_->project.to_json()});
        impl_->redo_stack.clear();
        auto result = success_void();
        for (const auto& warning : report.warnings) result.message += warning + " ";
        return result;
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<BimCacheStatsDTO> EngineSession::compile_bim_cache(
    const std::string& source_ifc_path,
    const std::string& cache_path
) const {
    namespace fs = std::filesystem;
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<BimCacheStatsDTO>(recompute.status, recompute.message);
        }
        // The cache deliberately compiles the interactive runtime scene. Exact
        // authoring geometry remains in the Document/source IFC; this artifact
        // is only the chunked representation used to draw and pick quickly.
        auto compiled = runtime_cache::compile(
            build_render_scene(impl_->document(), nullptr, RenderSceneDetail::Interactive),
            runtime_cache::source_signature(source_ifc_path)
        );
        runtime_cache::write_file(cache_path, compiled);
        return success_result(runtime_cache::stats_for(
            compiled,
            static_cast<std::size_t>(fs::file_size(cache_path)),
            true
        ));
    } catch (const std::exception& error) {
        return error_result<BimCacheStatsDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<BimCacheStatsDTO> EngineSession::inspect_bim_cache(
    const std::string& source_ifc_path,
    const std::string& cache_path
) const {
    namespace fs = std::filesystem;
    try {
        const auto cached = runtime_cache::read_file(cache_path, source_ifc_path);
        return success_result(runtime_cache::stats_for(
            cached,
            static_cast<std::size_t>(fs::file_size(cache_path)),
            true
        ));
    } catch (const std::exception& error) {
        return error_result<BimCacheStatsDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<UnitSettingsDTO> EngineSession::get_unit_settings() const {
    const auto& settings = impl_->document().unit_settings();
    return success_result(UnitSettingsDTO{
        .system = std::string(tbe::core::unit_system_to_string(settings.system)),
        .length = std::string(tbe::core::length_unit_to_string(settings.length)),
        .angle = settings.angle,
    });
}

ApiVoidResult EngineSession::set_unit_settings(UnitSettingsDTO settings) {
    return apply_mutation(*impl_, "Set project units", [&](Document& document) {
        document.set_unit_settings(UnitSettings{
            .system = tbe::core::string_to_unit_system(settings.system),
            .length = tbe::core::string_to_length_unit(settings.length),
            .angle = std::move(settings.angle),
        });
    });
}

ApiResult<HistorySummaryDTO> EngineSession::get_history_summary() const {
    return query_result<HistorySummaryDTO>([&]() {
        return HistorySummaryDTO{
            .undo_count = impl_->undo_stack.size(),
            .redo_count = impl_->redo_stack.size(),
        };
    });
}

ApiVoidResult EngineSession::redo() {
    if (impl_->redo_stack.empty()) {
        return error_void(ApiStatus::NotFound, "no API redo transaction available");
    }
    try {
        auto transaction = impl_->redo_stack.back();
        impl_->redo_stack.pop_back();
        impl_->project = Project::from_json(transaction.after_json);
        push_capped_undo_transaction(impl_->undo_stack, std::move(transaction));
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<std::vector<ElementSummaryDTO>> EngineSession::list_elements() const {
    return query_result<std::vector<ElementSummaryDTO>>([&]() {
        std::vector<ElementSummaryDTO> rows;
        rows.reserve(impl_->document().elements().size());
        for (const auto& element : impl_->document().elements()) {
            rows.push_back(to_element_summary(element));
        }
        return rows;
    });
}

ApiResult<ElementSummaryDTO> EngineSession::get_element_summary(std::uint64_t element_id) const {
    return query_result<ElementSummaryDTO>([&]() {
        const auto* element = impl_->document().find_ptr(element_id);
        if (element == nullptr) {
            throw std::invalid_argument("element does not exist");
        }
        return to_element_summary(*element);
    });
}

ApiResult<WallDTO> EngineSession::get_wall(std::uint64_t wall_id) const {
    return query_result<WallDTO>([&]() {
        const auto* element = impl_->document().find_ptr(wall_id);
        if (element == nullptr || element->wall() == nullptr) {
            throw std::invalid_argument("wall does not exist");
        }
        const auto* wall = element->wall();
        return WallDTO{
            .id = to_id(element->id()),
            .name = std::string(element->name()),
            .level_id = to_id(wall->level_id),
            .start = to_vec2(wall->axis.start),
            .end = to_vec2(wall->axis.end),
            .thickness_meters = wall->thickness_meters,
            .height_meters = wall->height_meters,
        };
    });
}

ApiResult<std::vector<RoomDTO>> EngineSession::get_rooms() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<RoomDTO>>(recompute.status, recompute.message);
    }
    ApiResult<std::vector<RoomDTO>> result = success_result(impl_->cached_rooms.value_or(build_room_cache(impl_->document())));
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<RoomDTO>> EngineSession::get_cached_rooms() const {
    ApiResult<std::vector<RoomDTO>> result;
    result.freshness = impl_->freshness.room_metrics;
    if (impl_->cached_rooms.has_value()) {
        result.value = *impl_->cached_rooms;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached room data available";
    return result;
}

ApiResult<std::vector<WallScheduleDTO>> EngineSession::get_wall_schedule() const {
    return const_cast<EngineSession*>(this)->generate_wall_schedule();
}

ApiResult<std::vector<SlabScheduleDTO>> EngineSession::get_slab_schedule() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<SlabScheduleDTO>>(recompute.status, recompute.message);
    }
    std::vector<SlabScheduleDTO> rows;
    for (const auto& row : impl_->document().generate_slab_schedule()) {
        SlabScheduleDTO dto{
            .slab_id = to_id(row.slab_id),
            .level_id = to_id(row.level_id),
            .area_square_meters = row.area_square_meters,
            .thickness_meters = row.thickness_meters,
            .volume_cubic_meters = row.volume_cubic_meters,
            .material_or_assembly_name = row.material_or_assembly_name,
        };
        for (const auto& [material_id, volume] : row.material_volume_by_id) {
            dto.material_volume_by_id[material_id] = volume;
        }
        for (const auto& [material_id, cost] : row.material_cost_by_id) {
            dto.material_cost_by_id[material_id] = cost;
        }
        rows.push_back(std::move(dto));
    }
    return success_result(std::move(rows));
}

ApiResult<std::vector<WallScheduleDTO>> EngineSession::get_cached_wall_schedule() const {
    ApiResult<std::vector<WallScheduleDTO>> result;
    result.freshness = impl_->freshness.schedules;
    if (impl_->cached_wall_schedule.has_value()) {
        result.value = *impl_->cached_wall_schedule;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached wall schedule available";
    return result;
}

ApiResult<std::vector<OpeningScheduleDTO>> EngineSession::get_opening_schedule() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<OpeningScheduleDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_opening_schedule = build_opening_schedule_cache(impl_->document());
    ApiResult<std::vector<OpeningScheduleDTO>> result = success_result(*impl_->cached_opening_schedule);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<RoomScheduleDTO>> EngineSession::get_room_schedule() const {
    return const_cast<EngineSession*>(this)->generate_room_schedule();
}

ApiResult<std::vector<RoomScheduleDTO>> EngineSession::get_cached_room_schedule() const {
    ApiResult<std::vector<RoomScheduleDTO>> result;
    result.freshness = impl_->freshness.schedules;
    if (impl_->cached_room_schedule.has_value()) {
        result.value = *impl_->cached_room_schedule;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached room schedule available";
    return result;
}

ApiResult<std::vector<MaterialTakeoffSummaryDTO>> EngineSession::get_material_takeoff_summary() const {
    return const_cast<EngineSession*>(this)->generate_material_takeoff_summary();
}

ApiResult<std::vector<MaterialTakeoffSummaryDTO>> EngineSession::get_cached_material_takeoff_summary() const {
    ApiResult<std::vector<MaterialTakeoffSummaryDTO>> result;
    result.freshness = impl_->freshness.material_takeoff;
    if (impl_->cached_material_takeoff.has_value()) {
        result.value = *impl_->cached_material_takeoff;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached material takeoff available";
    return result;
}

ApiResult<ValidationReportDTO> EngineSession::get_validation_report() const {
    return const_cast<EngineSession*>(this)->generate_validation_report();
}

ApiResult<ValidationReportDTO> EngineSession::get_cached_validation_report() const {
    ApiResult<ValidationReportDTO> result;
    result.freshness = impl_->freshness.validation_report;
    if (impl_->cached_validation.has_value()) {
        result.value = *impl_->cached_validation;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached validation report available";
    return result;
}

ApiResult<DependencyGraphSummaryDTO> EngineSession::get_dependency_graph_summary() const {
    return query_result<DependencyGraphSummaryDTO>([&]() {
        const auto& graph = impl_->document().dependency_graph();
        return DependencyGraphSummaryDTO{
            .version = impl_->document().dependency_graph_version(),
            .rooms_by_wall_entries = graph.rooms_by_wall.size(),
            .openings_by_wall_entries = graph.openings_by_wall.size(),
            .connected_walls_entries = graph.connected_walls_by_wall.size(),
            .geometry_dependency_entries = graph.geometry_by_element.size(),
        };
    });
}

ApiResult<ScheduleSummaryDTO> EngineSession::generate_schedules() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
    if (!recompute.ok()) {
        return error_result<ScheduleSummaryDTO>(recompute.status, recompute.message);
    }
    ApiResult<ScheduleSummaryDTO> result = success_result(ScheduleSummaryDTO{
        .wall_rows = impl_->document().generate_wall_schedule().size(),
        .opening_rows = impl_->document().generate_opening_schedule().size(),
        .room_rows = impl_->document().generate_room_schedule().size(),
        .slab_rows = impl_->document().generate_slab_schedule().size(),
        .roof_rows = impl_->document().generate_roof_schedule().size(),
        .column_rows = impl_->document().generate_column_schedule().size(),
        .beam_rows = impl_->document().generate_beam_schedule().size(),
        .stair_rows = impl_->document().generate_stair_schedule().size(),
        .floor_rows = impl_->document().generate_floor_finish_schedule().size(),
        .ceiling_rows = impl_->document().generate_ceiling_schedule().size(),
        .material_takeoff_rows = impl_->document().generate_material_takeoff().size(),
    });
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<HitTestCandidateDTO>> EngineSession::hit_test_point(HitTestPoint query) const {
    ensure_spatial_index(*impl_);
    return query_result<std::vector<HitTestCandidateDTO>>([&]() {
        std::vector<HitTestCandidateDTO> candidates;
        const auto* level_index = find_level_spatial_index(*impl_, query.level_id.value);
        if (level_index == nullptr) {
            return candidates;
        }
        const auto point = to_point(query.point);
        const auto query_bounds = AABB2D{
            .min_x = point.x - query.tolerance_meters,
            .min_y = point.y - query.tolerance_meters,
            .max_x = point.x + query.tolerance_meters,
            .max_y = point.y + query.tolerance_meters,
        };
        for (const auto entry_index : query_level_indices(*level_index, query_bounds)) {
            const auto& entry = level_index->entries[entry_index];

            auto push_candidate = [&](HitKind hit_kind, double distance_meters) {
                candidates.push_back(HitTestCandidateDTO{
                    .element_id = to_id(entry.element_id),
                    .element_kind = entry.kind,
                    .hit_kind = hit_kind,
                    .distance_meters = distance_meters,
                    .priority = hit_priority(hit_kind),
                });
            };

            switch (entry.kind) {
            case ApiElementKind::Wall: {
                const auto axis_distance = distance_point_to_segment(point, entry.axis);
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::WallBody, axis_distance);
                }
                // The endpoint chord is not a visible axis for a curved
                // wall. Accepting it here makes the empty area inside an arc
                // selectable even after its body footprint is corrected.
                if (!entry.curved_wall && axis_distance <= query.tolerance_meters) {
                    push_candidate(HitKind::WallAxis, axis_distance);
                }
                break;
            }
            case ApiElementKind::Door:
            case ApiElementKind::Window:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Opening, 0.0);
                }
                break;
            case ApiElementKind::Room:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::RoomInterior, 0.0);
                }
                break;
            case ApiElementKind::Slab:
            case ApiElementKind::FloorSystem:
            case ApiElementKind::CeilingSystem:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(entry.preferred_hit_kind, 0.0);
                }
                break;
            case ApiElementKind::Roof:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Roof, 0.0);
                }
                break;
            case ApiElementKind::Column:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Column, 0.0);
                }
                break;
            case ApiElementKind::Beam: {
                const auto beam_distance = distance_point_to_segment(point, entry.axis);
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Beam, beam_distance);
                }
                break;
            }
            case ApiElementKind::Stair:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::Stair, 0.0);
                }
                break;
            case ApiElementKind::Proxy:
                if (!entry.polygon.empty() && point_in_polygon(point, entry.polygon)) {
                    push_candidate(HitKind::None, 0.0);
                }
                break;
            default:
                break;
            }
        }

        std::sort(candidates.begin(), candidates.end(), [](const auto& left, const auto& right) {
            if (left.priority != right.priority) {
                return left.priority < right.priority;
            }
            if (std::abs(left.distance_meters - right.distance_meters) > 1.0e-9) {
                return left.distance_meters < right.distance_meters;
            }
            return left.element_id.value < right.element_id.value;
        });
        return candidates;
    });
}

ApiResult<std::vector<SnapCandidateDTO>> EngineSession::get_snap_candidates(ElementIdDTO level_id, Vec2 point, double tolerance_meters, bool include_grid_snap) const {
    return get_snap_candidates(level_id, point, tolerance_meters, SnapOptionsDTO{.enable_grid = include_grid_snap});
}

ApiResult<std::vector<SnapCandidateDTO>> EngineSession::get_snap_candidates(ElementIdDTO level_id, Vec2 point, double tolerance_meters, SnapOptionsDTO options) const {
    ensure_spatial_index(*impl_);
    return query_result<std::vector<SnapCandidateDTO>>([&]() {
        std::vector<SnapCandidateDTO> candidates;
        const auto* level_index = find_level_spatial_index(*impl_, level_id.value);
        if (level_index == nullptr) {
            return candidates;
        }
        const auto query_point = to_point(point);
        const auto query_bounds = AABB2D{
            .min_x = query_point.x - tolerance_meters,
            .min_y = query_point.y - tolerance_meters,
            .max_x = query_point.x + tolerance_meters,
            .max_y = query_point.y + tolerance_meters,
        };
        auto push_snap = [&](Point2 candidate_point, SnapType type, std::optional<ElementId> source) {
            const auto dist = distance(query_point, candidate_point);
            if (dist > tolerance_meters && type != SnapType::Grid) {
                return;
            }
            candidates.push_back(SnapCandidateDTO{
                .point = to_vec2(candidate_point),
                .type = type,
                .source_element_id = source.has_value() ? std::optional<ElementIdDTO>{to_id(*source)} : std::nullopt,
                .distance_meters = dist,
                .priority = snap_priority(type),
            });
        };

        for (const auto entry_index : query_level_indices(*level_index, expanded_bounds(query_bounds, tolerance_meters))) {
            const auto& entry = level_index->entries[entry_index];
            if (entry.kind == ApiElementKind::Wall || entry.kind == ApiElementKind::Beam) {
                if (options.enable_endpoints) {
                    push_snap(entry.axis.start, SnapType::Endpoint, entry.element_id);
                    push_snap(entry.axis.end, SnapType::Endpoint, entry.element_id);
                }
                if (options.enable_midpoints) {
                    push_snap(Point2{
                        .x = (entry.axis.start.x + entry.axis.end.x) / 2.0,
                        .y = (entry.axis.start.y + entry.axis.end.y) / 2.0,
                    }, SnapType::Midpoint, entry.element_id);
                }
                Point2 projected{};
                const auto axis_distance = distance_point_to_segment(query_point, entry.axis, nullptr, &projected);
                if (axis_distance <= tolerance_meters) {
                    if (options.enable_orthogonal_projection) {
                        push_snap(projected, SnapType::OrthogonalProjection, entry.element_id);
                    }
                    if (options.enable_wall_axis) {
                        push_snap(projected, SnapType::WallAxis, entry.element_id);
                    }
                }
            }
            if (options.enable_room_corners &&
                (entry.kind == ApiElementKind::Room || entry.kind == ApiElementKind::Slab || entry.kind == ApiElementKind::FloorSystem ||
                    entry.kind == ApiElementKind::CeilingSystem || entry.kind == ApiElementKind::Roof || entry.kind == ApiElementKind::Stair) &&
                !entry.polygon.empty()) {
                for (const auto& polygon_point : entry.polygon) {
                    push_snap(polygon_point, SnapType::RoomCorner, entry.element_id);
                }
            }
        }

        if (options.enable_intersections) {
            for (const auto& first : level_index->entries) {
            if (!(first.kind == ApiElementKind::Wall || first.kind == ApiElementKind::Beam)) {
                continue;
            }
                for (const auto& second : level_index->entries) {
                if (first.element_id >= second.element_id || !(second.kind == ApiElementKind::Wall || second.kind == ApiElementKind::Beam)) {
                    continue;
                }
                const auto denominator = ((first.axis.start.x - first.axis.end.x) * (second.axis.start.y - second.axis.end.y)) -
                    ((first.axis.start.y - first.axis.end.y) * (second.axis.start.x - second.axis.end.x));
                if (near_zero(denominator)) {
                    continue;
                }
                const auto x1 = first.axis.start.x;
                const auto y1 = first.axis.start.y;
                const auto x2 = first.axis.end.x;
                const auto y2 = first.axis.end.y;
                const auto x3 = second.axis.start.x;
                const auto y3 = second.axis.start.y;
                const auto x4 = second.axis.end.x;
                const auto y4 = second.axis.end.y;
                const auto px = (((x1 * y2) - (y1 * x2)) * (x3 - x4) - (x1 - x2) * ((x3 * y4) - (y3 * x4))) / denominator;
                const auto py = (((x1 * y2) - (y1 * x2)) * (y3 - y4) - (y1 - y2) * ((x3 * y4) - (y3 * x4))) / denominator;
                push_snap(Point2{.x = px, .y = py}, SnapType::WallIntersection, first.element_id);
            }
        }
        }

        if (options.enable_grid) {
            const auto grid_size = options.grid_size_meters > 1.0e-9 ? options.grid_size_meters : 1.0;
            push_snap(Point2{
                .x = std::round(query_point.x / grid_size) * grid_size,
                .y = std::round(query_point.y / grid_size) * grid_size,
            }, SnapType::Grid, std::nullopt);
        }

        std::sort(candidates.begin(), candidates.end(), [](const auto& left, const auto& right) {
            if (left.priority != right.priority) {
                return left.priority < right.priority;
            }
            if (std::abs(left.distance_meters - right.distance_meters) > 1.0e-9) {
                return left.distance_meters < right.distance_meters;
            }
            return left.source_element_id.value_or(ElementIdDTO{}).value < right.source_element_id.value_or(ElementIdDTO{}).value;
        });
        return candidates;
    });
}

ApiResult<SnapCandidateDTO> EngineSession::best_snap(ElementIdDTO level_id, Vec2 point, double tolerance_meters, bool include_grid_snap) const {
    return best_snap(level_id, point, tolerance_meters, SnapOptionsDTO{.enable_grid = include_grid_snap});
}

ApiResult<SnapCandidateDTO> EngineSession::best_snap(ElementIdDTO level_id, Vec2 point, double tolerance_meters, SnapOptionsDTO options) const {
    const auto candidates = get_snap_candidates(level_id, point, tolerance_meters, options);
    if (!candidates.ok()) {
        return error_result<SnapCandidateDTO>(candidates.status, candidates.message);
    }
    if (!candidates.value.has_value() || candidates.value->empty()) {
        return error_result<SnapCandidateDTO>(ApiStatus::NotFound, "no snap candidate available");
    }
    auto result = success_result(candidates.value->front());
    result.freshness = candidates.freshness;
    return result;
}

ApiResult<std::vector<WallFreeIntervalDTO>> EngineSession::compute_wall_free_intervals(std::uint64_t wall_id, double requested_width_meters, double clearance_meters) const {
    return query_result<std::vector<WallFreeIntervalDTO>>([&]() {
        const auto* wall_element = impl_->document().find_ptr(wall_id);
        if (wall_element == nullptr) {
            throw std::invalid_argument("wall does not exist");
        }
        return compute_wall_free_intervals_for_entry(*wall_element, requested_width_meters, clearance_meters);
    });
}

ApiResult<WallHostPlacementDTO> EngineSession::find_wall_host_at_point(
    ElementIdDTO level_id,
    Vec2 point,
    double tolerance_meters,
    double requested_width_meters,
    double clearance_meters
) const {
    ensure_spatial_index(*impl_);
    return query_result<WallHostPlacementDTO>([&]() {
        const auto query_point = to_point(point);
        const auto* level_index = find_level_spatial_index(*impl_, level_id.value);
        if (level_index == nullptr) {
            throw std::invalid_argument("level has no spatial entries");
        }

        const SpatialEntry* best_wall = nullptr;
        double best_distance = tolerance_meters;
        double best_param = 0.0;
        const auto query_bounds = AABB2D{
            .min_x = query_point.x - tolerance_meters,
            .min_y = query_point.y - tolerance_meters,
            .max_x = query_point.x + tolerance_meters,
            .max_y = query_point.y + tolerance_meters,
        };
        for (const auto entry_index : query_level_indices(*level_index, expanded_bounds(query_bounds, tolerance_meters))) {
            const auto& entry = level_index->entries[entry_index];
            if (entry.kind != ApiElementKind::Wall) {
                continue;
            }
            double param = 0.0;
            const auto axis_distance = distance_point_to_segment(query_point, entry.axis, &param, nullptr);
            if (axis_distance <= best_distance) {
                best_distance = axis_distance;
                best_param = param;
                best_wall = &entry;
            }
        }
        if (best_wall == nullptr) {
            throw std::invalid_argument("no wall host found at point");
        }

        const auto* wall_element = impl_->document().find_ptr(best_wall->element_id);
        const auto* wall = wall_element == nullptr ? nullptr : wall_element->wall();
        if (wall == nullptr) {
            throw std::invalid_argument("wall host entry is invalid");
        }

        const auto length_value = line_length(best_wall->axis);
        const auto requested_offset = best_param * length_value;
        const auto direction = length_value <= 1.0e-12 ? Point2{} : Point2{.x = (best_wall->axis.end.x - best_wall->axis.start.x) / length_value, .y = (best_wall->axis.end.y - best_wall->axis.start.y) / length_value};
        const auto cross = ((query_point.x - best_wall->axis.start.x) * direction.y) - ((query_point.y - best_wall->axis.start.y) * direction.x);
        const auto free_intervals = compute_wall_free_intervals_for_entry(*wall_element, requested_width_meters, clearance_meters);
        WallHostPlacementDTO result{
            .wall_id = to_id(best_wall->element_id),
            .requested_offset_meters = requested_offset,
            .wall_local_offset_meters = requested_offset,
            .adjusted_valid_offset_meters = requested_offset,
            .side = cross >= 0.0 ? "left" : "right",
            .valid = false,
            .free_intervals = free_intervals,
        };

        for (const auto& interval : free_intervals) {
            if (requested_offset >= interval.start_offset_meters - 1.0e-9 && requested_offset <= interval.end_offset_meters + 1.0e-9) {
                result.valid = true;
                result.adjusted_valid_offset_meters = clamp(requested_offset, interval.start_offset_meters, interval.end_offset_meters);
                break;
            }
        }

        if (!result.valid && !free_intervals.empty()) {
            double best_adjusted = free_intervals.front().start_offset_meters;
            double best_delta = std::abs(best_adjusted - requested_offset);
            for (const auto& interval : free_intervals) {
                const auto candidate = clamp(requested_offset, interval.start_offset_meters, interval.end_offset_meters);
                const auto delta = std::abs(candidate - requested_offset);
                if (delta < best_delta) {
                    best_delta = delta;
                    best_adjusted = candidate;
                }
            }
            result.adjusted_valid_offset_meters = best_adjusted;
            result.warnings.push_back("requested offset adjusted to nearest valid interval");
        }

        for (const auto& opening : wall->openings) {
            if (std::abs(opening.offset_meters - requested_offset) <= std::max(tolerance_meters, clearance_meters)) {
                result.warnings.push_back("near existing opening");
            }
        }
        if (free_intervals.empty()) {
            result.warnings.push_back("no valid wall placement interval available");
        }
        return result;
    });
}

ApiResult<std::vector<WallScheduleDTO>> EngineSession::generate_wall_schedule() {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<WallScheduleDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_wall_schedule = build_wall_schedule_cache(impl_->document());
    impl_->freshness.schedules = FreshnessState::Clean;
    ApiResult<std::vector<WallScheduleDTO>> result = success_result(*impl_->cached_wall_schedule);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<RoomScheduleDTO>> EngineSession::generate_room_schedule() {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<RoomScheduleDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_room_schedule = build_room_schedule_cache(impl_->document());
    impl_->freshness.schedules = FreshnessState::Clean;
    ApiResult<std::vector<RoomScheduleDTO>> result = success_result(*impl_->cached_room_schedule);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<MaterialTakeoffSummaryDTO>> EngineSession::generate_material_takeoff_summary() {
    auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
    if (!recompute.ok()) {
        return error_result<std::vector<MaterialTakeoffSummaryDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_material_takeoff = build_material_takeoff_cache(impl_->document());
    impl_->freshness.material_takeoff = FreshnessState::Clean;
    ApiResult<std::vector<MaterialTakeoffSummaryDTO>> result = success_result(*impl_->cached_material_takeoff);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<ValidationReportDTO> EngineSession::generate_validation_report() {
    auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
    if (!recompute.ok()) {
        return error_result<ValidationReportDTO>(recompute.status, recompute.message);
    }
    impl_->cached_validation = to_validation_report(impl_->document().validate_document());
    impl_->freshness.validation_report = FreshnessState::Clean;
    ApiResult<ValidationReportDTO> result = success_result(*impl_->cached_validation);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiVoidResult EngineSession::export_svg(const std::string& path) const {
    return const_cast<EngineSession*>(this)->export_svg_cached(path, false);
}

ApiVoidResult EngineSession::export_svg_cached(const std::string& path, bool allow_stale) const {
    if (!allow_stale) {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) {
            return recompute;
        }
    }
    auto result = query_void([&]() {
        impl_->document().export_floorplan_svg(path);
    });
    result.freshness = allow_stale ? impl_->freshness.exports : FreshnessState::Clean;
    if (result.ok()) {
        impl_->freshness.exports = FreshnessState::Clean;
    }
    return result;
}

ApiVoidResult EngineSession::export_obj(const std::string& path) const {
    return const_cast<EngineSession*>(this)->export_obj_cached(path, false);
}

ApiVoidResult EngineSession::export_obj_cached(const std::string& path, bool allow_stale) const {
    if (!allow_stale) {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) {
            return recompute;
        }
    }
    auto result = query_void([&]() {
        impl_->document().export_mesh_obj(path);
    });
    result.freshness = allow_stale ? impl_->freshness.exports : FreshnessState::Clean;
    if (result.ok()) {
        impl_->freshness.exports = FreshnessState::Clean;
    }
    return result;
}

ApiResult<std::unique_ptr<EngineSession>> create_session(std::string project_name) {
    try {
        return success_result(std::make_unique<EngineSession>(std::move(project_name)));
    } catch (const std::exception& error) {
        return error_result<std::unique_ptr<EngineSession>>(status_from_exception(error), error.what());
    }
}

} // namespace tbe::api
