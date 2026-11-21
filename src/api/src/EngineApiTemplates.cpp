#include "EngineApiTemplates.hpp"
#include "tbe/api/EngineApi.hpp"
#include "BuiltinFamilyMeshes.hpp"

#include "tbe/core/Document.hpp"
#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"
#include "tbe/core/Units.hpp"

#include <algorithm>
#include <cmath>
#include <iomanip>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#ifdef __ANDROID__
#include <android/log.h>
#define LOG_BENCH(...) __android_log_print(ANDROID_LOG_INFO, "TBE_BENCH", __VA_ARGS__)
#else
#define LOG_BENCH(...)
#endif

namespace tbe::api {

using tbe::core::Document;
using tbe::core::ElementId;
using tbe::core::Line2;
using tbe::core::MeshBuffer;
using tbe::core::Point2;
using tbe::core::Project;

namespace {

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

} // namespace

namespace detail {

tbe::core::Project make_residential_template(int building_count, int story_count) {
    return ::tbe::api::make_residential_template(building_count, story_count);
}

tbe::core::Project make_showcase_template(int template_kind) {
    return ::tbe::api::make_showcase_template(template_kind);
}

} // namespace detail
} // namespace tbe::api
