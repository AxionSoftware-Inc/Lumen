#define _USE_MATH_DEFINES
#include "tbe/core/Document.hpp"
#include "DocumentInternal.hpp"

#include <cmath>
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
#include <stdexcept>
#include <string>
#include <utility>

namespace tbe::core {
using namespace detail;

void Document::move_element(ElementId element_id, Point2 delta) {
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y)) {
        throw std::invalid_argument("element move delta must be finite");
    }
    auto* element = find_ptr(element_id);
    if (element == nullptr) throw std::invalid_argument("element does not exist");
    if (auto* column = element->column()) {
        column->position.x += delta.x;
        column->position.y += delta.y;
        column->mesh = detail::extrude_column_mesh(column->position, column->width_meters, column->depth_meters, column->height_meters);
        if (column->material_id != 0 && !column->mesh.indices.empty()) {
            column->mesh.triangle_material_ids.assign(column->mesh.indices.size() / 3, column->material_id);
        }
        column->generated_geometry_dirty = false;
        element->touch();
        auto_join_structural_elements();
        regenerate_dirty_geometry(GeometryDetail::Envelope);
        return;
    }
    if (auto* beam = element->beam()) {
        beam->start.x += delta.x;
        beam->start.y += delta.y;
        beam->end.x += delta.x;
        beam->end.y += delta.y;
        beam->mesh = detail::extrude_beam_mesh(
            beam->start,
            beam->end,
            beam->width_meters,
            beam->height_meters,
            beam->elevation_offset_meters,
            beam->start_cutback_meters,
            beam->end_cutback_meters,
            beam->vertical_justification
        );
        if (beam->material_id != 0 && !beam->mesh.indices.empty()) {
            beam->mesh.triangle_material_ids.assign(beam->mesh.indices.size() / 3, beam->material_id);
        }
        beam->generated_geometry_dirty = false;
        element->touch();
        auto_join_structural_elements();
        regenerate_dirty_geometry(GeometryDetail::Envelope);
        return;
    }
    if (auto* wall = element->wall()) {
        wall->axis.start.x += delta.x;
        wall->axis.start.y += delta.y;
        wall->axis.end.x += delta.x;
        wall->axis.end.y += delta.y;
        mark_wall_dirty(*element);
        element->touch();
        auto_join_walls();
        auto_join_structural_elements();
        regenerate_dirty_geometry(GeometryDetail::Envelope);
        return;
    }
    if (auto* proxy = element->proxy()) {
        proxy->position.x += delta.x;
        proxy->position.y += delta.y;
        for (auto& vertex : proxy->mesh.vertices) {
            vertex.x += delta.x;
            vertex.y += delta.y;
        }
        element->touch();
        const auto it = element->metadata().find("family_category");
        if (it != element->metadata().end() && (it->second.value == "column" || it->second.value == "structural")) {
            auto_join_structural_elements();
        }
        return;
    }
    if (auto* stair = element->stair()) {
        stair->start.x += delta.x;
        stair->start.y += delta.y;
        for (auto& pt : stair->path_points) {
            pt.x += delta.x;
            pt.y += delta.y;
        }
        stair->generated_geometry_dirty = true;
        stair->envelope_geometry.dirty = true;
        stair->layered_geometry.dirty = true;
        element->touch();
        invalidate_dependency_graph_cache();
        return;
    }
    throw std::invalid_argument("element kind is not movable by plane translation");
}

void Document::rotate_element(ElementId element_id, double angle_radians, Point2 center) {
    if (!std::isfinite(angle_radians) || !std::isfinite(center.x) || !std::isfinite(center.y)) {
        throw std::invalid_argument("element rotate parameters must be finite");
    }
    auto* element = find_ptr(element_id);
    if (element == nullptr) throw std::invalid_argument("element does not exist");

    const double cos_a = std::cos(angle_radians);
    const double sin_a = std::sin(angle_radians);

    if (auto* column = element->column()) {
        const double rx = column->position.x - center.x;
        const double ry = column->position.y - center.y;
        column->position.x = center.x + rx * cos_a - ry * sin_a;
        column->position.y = center.y + rx * sin_a + ry * cos_a;
        const double half_pi = M_PI / 2.0;
        const double angle_mod_pi = std::fmod(std::abs(angle_radians), M_PI);
        if (std::abs(angle_mod_pi - half_pi) < 0.1) {
            std::swap(column->width_meters, column->depth_meters);
        }
        column->mesh = detail::extrude_column_mesh(column->position, column->width_meters, column->depth_meters, column->height_meters);
        if (column->material_id != 0 && !column->mesh.indices.empty()) {
            column->mesh.triangle_material_ids.assign(column->mesh.indices.size() / 3, column->material_id);
        }
        column->generated_geometry_dirty = false;
        element->touch();
        auto_join_structural_elements();
        regenerate_dirty_geometry(GeometryDetail::Envelope);
        return;
    }
    if (auto* beam = element->beam()) {
        const double sx = beam->start.x - center.x;
        const double sy = beam->start.y - center.y;
        beam->start.x = center.x + sx * cos_a - sy * sin_a;
        beam->start.y = center.y + sx * sin_a + sy * cos_a;

        const double ex = beam->end.x - center.x;
        const double ey = beam->end.y - center.y;
        beam->end.x = center.x + ex * cos_a - ey * sin_a;
        beam->end.y = center.y + ex * sin_a + ey * cos_a;

        beam->length_meters = length(Line2{.start = beam->start, .end = beam->end});
        beam->volume_cubic_meters = beam->length_meters * beam->width_meters * beam->height_meters;
        beam->mesh = detail::extrude_beam_mesh(
            beam->start,
            beam->end,
            beam->width_meters,
            beam->height_meters,
            beam->elevation_offset_meters,
            beam->start_cutback_meters,
            beam->end_cutback_meters,
            beam->vertical_justification
        );
        if (beam->material_id != 0 && !beam->mesh.indices.empty()) {
            beam->mesh.triangle_material_ids.assign(beam->mesh.indices.size() / 3, beam->material_id);
        }
        beam->generated_geometry_dirty = false;
        element->touch();
        auto_join_structural_elements();
        regenerate_dirty_geometry(GeometryDetail::Envelope);
        return;
    }
    if (auto* wall = element->wall()) {
        const double sx = wall->axis.start.x - center.x;
        const double sy = wall->axis.start.y - center.y;
        wall->axis.start.x = center.x + sx * cos_a - sy * sin_a;
        wall->axis.start.y = center.y + sx * sin_a + sy * cos_a;

        const double ex = wall->axis.end.x - center.x;
        const double ey = wall->axis.end.y - center.y;
        wall->axis.end.x = center.x + ex * cos_a - ey * sin_a;
        wall->axis.end.y = center.y + ex * sin_a + ey * cos_a;

        mark_wall_dirty(*element);
        element->touch();
        auto_join_walls();
        auto_join_structural_elements();
        regenerate_dirty_geometry(GeometryDetail::Envelope);
        return;
    }
    if (auto* proxy = element->proxy()) {
        const double rx = proxy->position.x - center.x;
        const double ry = proxy->position.y - center.y;
        proxy->position.x = center.x + rx * cos_a - ry * sin_a;
        proxy->position.y = center.y + rx * sin_a + ry * cos_a;
        for (auto& vertex : proxy->mesh.vertices) {
            const double vx = vertex.x - center.x;
            const double vy = vertex.y - center.y;
            vertex.x = center.x + vx * cos_a - vy * sin_a;
            vertex.y = center.y + vx * sin_a + vy * cos_a;
        }
        const double half_pi = M_PI / 2.0;
        const double angle_mod_pi = std::fmod(std::abs(angle_radians), M_PI);
        if (std::abs(angle_mod_pi - half_pi) < 0.1) {
            std::swap(proxy->width_meters, proxy->depth_meters);
        }
        double current_rot = 0.0;
        const auto it = element->metadata().find("rotation_radians");
        if (it != element->metadata().end()) {
            try { current_rot = std::stod(it->second.value); } catch (...) {}
        }
        current_rot += angle_radians;
        while (current_rot >= 2.0 * M_PI) current_rot -= 2.0 * M_PI;
        while (current_rot < 0.0) current_rot += 2.0 * M_PI;
        element->metadata()["rotation_radians"] = MetadataValue{.value = std::to_string(current_rot)};
        element->metadata()["rotation_degrees"] = MetadataValue{.value = std::to_string(current_rot * 180.0 / M_PI)};
        element->touch();
        const auto cat_it = element->metadata().find("family_category");
        if (cat_it != element->metadata().end() && (cat_it->second.value == "column" || cat_it->second.value == "structural")) {
            auto_join_structural_elements();
        }
        return;
    }
    if (auto* stair = element->stair()) {
        const double sx = stair->start.x - center.x;
        const double sy = stair->start.y - center.y;
        stair->start.x = center.x + sx * cos_a - sy * sin_a;
        stair->start.y = center.y + sx * sin_a + sy * cos_a;
        for (auto& pt : stair->path_points) {
            const double px = pt.x - center.x;
            const double py = pt.y - center.y;
            pt.x = center.x + px * cos_a - py * sin_a;
            pt.y = center.y + px * sin_a + py * cos_a;
        }
        const double dx = stair->direction.x;
        const double dy = stair->direction.y;
        stair->direction.x = dx * cos_a - dy * sin_a;
        stair->direction.y = dx * sin_a + dy * cos_a;
        stair->generated_geometry_dirty = true;
        stair->envelope_geometry.dirty = true;
        stair->layered_geometry.dirty = true;
        element->touch();
        invalidate_dependency_graph_cache();
        return;
    }
    throw std::invalid_argument("element kind is not rotatable");
}

} // namespace tbe::core
