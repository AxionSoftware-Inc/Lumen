#include "DocumentInternal.hpp"

namespace tbe::core {

namespace detail {

std::optional<std::vector<Point2>> offset_roof_boundary(const std::vector<Point2>& input_polygon, double offset) {
    const auto polygon = simplify_polygon(input_polygon);
    if (polygon.size() < 3) {
        return std::nullopt;
    }
    if (std::abs(offset) <= epsilon) {
        return polygon;
    }
    const auto ccw = polygon_signed_area(polygon) > 0.0;
    std::vector<Line2> shifted;
    shifted.reserve(polygon.size());
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        const auto start = polygon[index];
        const auto end = polygon[(index + 1) % polygon.size()];
        const auto direction = unit_direction(Line2{.start = start, .end = end});
        const auto outward = ccw
            ? Point2{.x = direction.y, .y = -direction.x}
            : Point2{.x = -direction.y, .y = direction.x};
        const auto shift = scale(outward, offset);
        shifted.push_back(Line2{.start = add(start, shift), .end = add(end, shift)});
    }

    std::vector<Point2> result;
    result.reserve(polygon.size());
    for (std::size_t index = 0; index < shifted.size(); ++index) {
        const auto& previous = shifted[(index + shifted.size() - 1) % shifted.size()];
        const auto& current = shifted[index];
        const auto first_direction = subtract(previous.end, previous.start);
        const auto second_direction = subtract(current.end, current.start);
        const auto denominator = (first_direction.x * second_direction.y) - (first_direction.y * second_direction.x);
        if (std::abs(denominator) <= epsilon) {
            return std::nullopt;
        }
        const auto delta = subtract(current.start, previous.start);
        const auto t = ((delta.x * second_direction.y) - (delta.y * second_direction.x)) / denominator;
        result.push_back(add(previous.start, scale(first_direction, t)));
    }
    if (result.size() < 3 || polygon_has_self_intersection(result) ||
        polygon_signed_area(result) * polygon_signed_area(polygon) <= epsilon) {
        return std::nullopt;
    }
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        const auto original = subtract(polygon[(index + 1) % polygon.size()], polygon[index]);
        const auto shifted_edge = subtract(result[(index + 1) % result.size()], result[index]);
        if ((original.x * shifted_edge.x) + (original.y * shifted_edge.y) <= epsilon) {
            return std::nullopt;
        }
    }
    return result;
}

std::vector<Point2> resolve_roof_boundary(const RoofData& roof) {
    if (roof.overhang_meters.has_value() && *roof.overhang_meters > epsilon) {
        const auto offset_poly = offset_roof_boundary(roof.boundary_polygon, *roof.overhang_meters);
        if (offset_poly.has_value() && offset_poly->size() >= 3) {
            return *offset_poly;
        }
    }
    return roof.boundary_polygon;
}

MeshBuffer build_gable_roof_mesh(const RoofData& roof, double thickness);
MeshBuffer build_auto_footprint_roof_mesh(const RoofData& roof, double thickness);

MeshBuffer build_layered_roof_mesh(
    const RoofData& roof,
    const LayeredAssemblyData& assembly
) {
    MeshBuffer mesh;
    auto layer_offset = 0.0;
    for (const auto& layer : assembly.layers) {
        RoofData layer_roof = roof;
        layer_roof.thickness_meters = layer.thickness_meters;
        const auto layer_mesh = layer_roof.roof_type == RoofType::Flat
            ? extrude_polygon_mesh(resolve_roof_boundary(layer_roof), layer.thickness_meters, 0.0)
            : layer_roof.roof_type == RoofType::SimpleGable
                ? build_gable_roof_mesh(layer_roof, layer.thickness_meters)
                : build_auto_footprint_roof_mesh(layer_roof, layer.thickness_meters);
        append_mesh_with_material(mesh, layer_mesh, layer_offset, layer.material_id);
        layer_offset += layer.thickness_meters;
    }
    return mesh;
}

std::vector<std::array<std::size_t, 3>> triangulate_roof_boundary(std::vector<Point2> polygon) {
    if (polygon_signed_area(polygon) < 0.0) {
        std::reverse(polygon.begin(), polygon.end());
    }
    std::vector<std::size_t> remaining(polygon.size());
    std::iota(remaining.begin(), remaining.end(), 0);
    std::vector<std::array<std::size_t, 3>> triangles;
    const auto point_in_triangle = [](Point2 point, Point2 a, Point2 b, Point2 c) {
        const auto ab = (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x);
        const auto bc = (c.x - b.x) * (point.y - b.y) - (c.y - b.y) * (point.x - b.x);
        const auto ca = (a.x - c.x) * (point.y - c.y) - (a.y - c.y) * (point.x - c.x);
        return ab >= -epsilon && bc >= -epsilon && ca >= -epsilon;
    };
    while (remaining.size() > 3) {
        bool clipped = false;
        for (std::size_t index = 0; index < remaining.size(); ++index) {
            const auto previous = remaining[(index + remaining.size() - 1) % remaining.size()];
            const auto current = remaining[index];
            const auto next = remaining[(index + 1) % remaining.size()];
            const auto& a = polygon[previous];
            const auto& b = polygon[current];
            const auto& c = polygon[next];
            const auto cross_value = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
            if (cross_value <= epsilon) {
                continue;
            }
            const auto contains_other = std::any_of(remaining.begin(), remaining.end(), [&](std::size_t candidate) {
                return candidate != previous && candidate != current && candidate != next &&
                    point_in_triangle(polygon[candidate], a, b, c);
            });
            if (contains_other) {
                continue;
            }
            triangles.push_back({previous, current, next});
            remaining.erase(remaining.begin() + static_cast<std::ptrdiff_t>(index));
            clipped = true;
            break;
        }
        if (!clipped) {
            return {};
        }
    }
    if (remaining.size() == 3) {
        triangles.push_back({remaining[0], remaining[1], remaining[2]});
    }
    return triangles;
}

std::optional<std::pair<std::vector<Point2>, double>> build_roof_plateau(
    const std::vector<Point2>& boundary
) {
    auto shortest_edge = std::numeric_limits<double>::max();
    for (std::size_t index = 0; index < boundary.size(); ++index) {
        shortest_edge = std::min(shortest_edge, length(Line2{
            .start = boundary[index], .end = boundary[(index + 1) % boundary.size()]
        }));
    }
    if (!std::isfinite(shortest_edge) || shortest_edge <= epsilon) {
        return std::nullopt;
    }

    // Move every eave inwards together.  The largest simple inset is the
    // first straight-skeleton event; stopping just before it creates a small
    // ridge/valley plateau and works for convex, L, U and irregular simple
    // footprints without ever fanning triangles through a concave notch.
    auto low = 0.0;
    auto high = shortest_edge;
    for (int iteration = 0; iteration < 40; ++iteration) {
        const auto candidate_distance = (low + high) * 0.5;
        const auto candidate = offset_roof_boundary(boundary, -candidate_distance);
        if (candidate.has_value() && std::abs(polygon_signed_area(*candidate)) > epsilon) {
            low = candidate_distance;
        } else {
            high = candidate_distance;
        }
    }
    if (low <= epsilon) {
        return std::nullopt;
    }
    const auto plateau_distance = low * 0.94;
    const auto plateau = offset_roof_boundary(boundary, -plateau_distance);
    if (!plateau.has_value()) {
        return std::nullopt;
    }
    return std::make_pair(*plateau, plateau_distance);
}

MeshBuffer build_auto_footprint_roof_mesh(const RoofData& roof, double thickness) {
    if (roof.boundary_polygon.size() < 3 || !roof.slope_degrees.has_value()) {
        return {};
    }

    const auto boundary = offset_roof_boundary(roof.boundary_polygon, roof.overhang_meters.value_or(0.0))
        .value_or(roof.boundary_polygon);
    const auto plateau = build_roof_plateau(boundary);
    if (!plateau.has_value()) {
        return {};
    }
    const auto& eaves = boundary;
    const auto& ridge = plateau->first;
    const auto eave_triangles = triangulate_roof_boundary(eaves);
    const auto ridge_triangles = triangulate_roof_boundary(ridge);
    if (eave_triangles.empty() || ridge_triangles.empty() || eaves.size() != ridge.size()) {
        return {};
    }
    const auto rise = plateau->second * std::tan(*roof.slope_degrees * 3.14159265358979323846 / 180.0);
    if (rise <= epsilon) {
        return {};
    }

    MeshBuffer mesh;
    const auto count = static_cast<std::uint32_t>(eaves.size());
    mesh.vertices.reserve((count * 3) + ridge_triangles.size() * 3);
    // Bottom eaves, top eaves and the raised, footprint-derived ridge loop.
    for (const auto& point : eaves) mesh.vertices.push_back({point.x, point.y, 0.0});
    for (const auto& point : eaves) mesh.vertices.push_back({point.x, point.y, thickness});
    for (const auto& point : ridge) mesh.vertices.push_back({point.x, point.y, thickness + rise});
    const auto top_eave = count;
    const auto ridge_base = count * 2;

    for (const auto& triangle : eave_triangles) {
        mesh.indices.insert(mesh.indices.end(), {
            static_cast<std::uint32_t>(triangle[0]),
            static_cast<std::uint32_t>(triangle[2]),
            static_cast<std::uint32_t>(triangle[1]),
        });
    }
    for (std::uint32_t index = 0; index < count; ++index) {
        const auto next = (index + 1) % count;
        // Fascia at the eave.
        mesh.indices.insert(mesh.indices.end(), {
            index, next, top_eave + next,
            index, top_eave + next, top_eave + index,
        });
        // One true slope face per footprint edge.  The inner edge is a
        // parallel offset, so its rise/distance is exactly tan(slope).
        mesh.indices.insert(mesh.indices.end(), {
            top_eave + index, top_eave + next, ridge_base + next,
            top_eave + index, ridge_base + next, ridge_base + index,
        });
    }
    for (const auto& triangle : ridge_triangles) {
        mesh.indices.insert(mesh.indices.end(), {
            ridge_base + static_cast<std::uint32_t>(triangle[0]),
            ridge_base + static_cast<std::uint32_t>(triangle[1]),
            ridge_base + static_cast<std::uint32_t>(triangle[2]),
        });
    }
    return mesh;
}

double triangle_area(Point3 first, Point3 second, Point3 third) {
    const auto ab = Point3{.x = second.x - first.x, .y = second.y - first.y, .z = second.z - first.z};
    const auto ac = Point3{.x = third.x - first.x, .y = third.y - first.y, .z = third.z - first.z};
    const Point3 cross_product{
        .x = (ab.y * ac.z) - (ab.z * ac.y),
        .y = (ab.z * ac.x) - (ab.x * ac.z),
        .z = (ab.x * ac.y) - (ab.y * ac.x),
    };
    return 0.5 * std::sqrt(
        (cross_product.x * cross_product.x) +
        (cross_product.y * cross_product.y) +
        (cross_product.z * cross_product.z)
    );
}

double auto_roof_surface_area(const RoofData& roof, double thickness) {
    const auto mesh = build_auto_footprint_roof_mesh(roof, thickness);
    auto area = 0.0;
    for (std::size_t index = 0; index + 2 < mesh.indices.size(); index += 3) {
        const auto& first = mesh.vertices[mesh.indices[index]];
        const auto& second = mesh.vertices[mesh.indices[index + 1]];
        const auto& third = mesh.vertices[mesh.indices[index + 2]];
        if (first.z >= thickness - epsilon && second.z >= thickness - epsilon && third.z >= thickness - epsilon) {
            area += triangle_area(first, second, third);
        }
    }
    return area;
}

MeshBuffer build_gable_roof_mesh(const RoofData& roof, double thickness) {
    if (!valid_gable_profile(roof.boundary_polygon) || !roof.slope_degrees.has_value()) return {};
    double min_x = roof.boundary_polygon.front().x, max_x = min_x, min_y = roof.boundary_polygon.front().y, max_y = min_y;
    for (const auto& point : roof.boundary_polygon) {
        min_x = std::min(min_x, point.x); max_x = std::max(max_x, point.x);
        min_y = std::min(min_y, point.y); max_y = std::max(max_y, point.y);
    }
    const auto overhang = roof.overhang_meters.value_or(0.0);
    if (overhang > epsilon) {
        min_x -= overhang;
        max_x += overhang;
        min_y -= overhang;
        max_y += overhang;
    }
    const auto dx = max_x - min_x, dy = max_y - min_y;
    const auto rise = std::min(dx, dy) * 0.5 * std::tan(*roof.slope_degrees * 3.14159265358979323846 / 180.0);
    if (rise <= epsilon) return {};
    MeshBuffer mesh;
    if (dx >= dy) {
        mesh.vertices = {{min_x,min_y,0},{max_x,min_y,0},{max_x,max_y,0},{min_x,max_y,0},{min_x,min_y,thickness},{max_x,min_y,thickness},{max_x,max_y,thickness},{min_x,max_y,thickness},{min_x,(min_y+max_y)*0.5,thickness+rise},{max_x,(min_y+max_y)*0.5,thickness+rise}};
        mesh.indices = {0,2,1,0,3,2,0,1,5,0,5,4,3,7,6,3,6,2,0,4,8,0,8,3,3,8,7,1,2,9,1,9,5,2,6,9,4,5,9,4,9,8,7,8,9,7,9,6};
    } else {
        mesh.vertices = {{min_x,min_y,0},{max_x,min_y,0},{max_x,max_y,0},{min_x,max_y,0},{min_x,min_y,thickness},{max_x,min_y,thickness},{max_x,max_y,thickness},{min_x,max_y,thickness},{(min_x+max_x)*0.5,min_y,thickness+rise},{(min_x+max_x)*0.5,max_y,thickness+rise}};
        mesh.indices = {0,2,1,0,3,2,0,1,5,0,5,4,3,7,6,3,6,2,0,4,8,0,8,1,1,8,5,3,2,9,3,9,7,2,6,9,4,7,9,4,9,8,5,8,9,5,9,6};
    }
    return mesh;
}


double roof_plan_area(const RoofData& roof) {
    return polygon_area(resolve_roof_boundary(roof));
}

double roof_surface_area(const RoofData& roof) {
    const auto plan_area = roof_plan_area(roof);
    if (roof.roof_type == RoofType::AutoFootprint && roof.slope_degrees.has_value()) {
        const auto surface = auto_roof_surface_area(roof, roof.thickness_meters);
        if (surface > epsilon) {
            return surface;
        }
    }
    if (roof.roof_type == RoofType::SimpleGable && roof.slope_degrees.has_value()) {
        const auto radians = (*roof.slope_degrees) * 3.14159265358979323846 / 180.0;
        const auto cosine = std::cos(radians);
        if (std::abs(cosine) > epsilon) {
            return plan_area / cosine;
        }
    }
    return plan_area;
}


} // namespace detail

using namespace detail;

void Document::update_roof_properties(ElementId roof_id, RoofType roof_type, std::optional<double> slope_degrees, std::optional<double> overhang_meters) {
    auto* element = find_ptr(roof_id);
    auto* roof = element == nullptr ? nullptr : element->roof();
    if (roof == nullptr) throw std::invalid_argument("roof does not exist");
    if (overhang_meters.has_value() && *overhang_meters < 0.0) throw std::invalid_argument("roof overhang cannot be negative");

    if (roof_type == RoofType::SimpleGable) {
        if (!valid_gable_profile(roof->boundary_polygon)) {
            roof_type = RoofType::AutoFootprint;
        }
    }
    if (roof_type == RoofType::SimpleGable || roof_type == RoofType::AutoFootprint) {
        if (!slope_degrees.has_value() || *slope_degrees <= 0.0 || *slope_degrees >= 75.0) {
            slope_degrees = 25.0;
        }
    }
    if (roof_type == RoofType::AutoFootprint && polygon_has_self_intersection(roof->boundary_polygon)) {
        roof_type = RoofType::Flat;
        slope_degrees = std::nullopt;
    }

    roof->roof_type = roof_type;
    roof->slope_degrees = slope_degrees;
    roof->overhang_meters = overhang_meters;
    roof->generated_geometry_dirty = true;
    element->touch();
}

void Document::set_roof_level(ElementId roof_id, ElementId level_id) {
    (void)require_level(level_id);
    auto* element = find_ptr(roof_id);
    auto* roof = element == nullptr ? nullptr : element->roof();
    if (roof == nullptr) throw std::invalid_argument("roof does not exist");
    if (roof->level_id == level_id) return;
    roof->level_id = level_id;
    roof->generated_geometry_dirty = true;
    element->touch();
    invalidate_dependency_graph_cache();
}


ElementId Document::create_roof(
    ElementId level_id,
    std::vector<Point2> boundary_polygon,
    RoofType roof_type,
    double thickness_meters,
    ElementId material_id,
    ElementId assembly_id,
    std::optional<double> slope_degrees,
    std::optional<double> overhang_meters,
    std::vector<ElementId> source_wall_ids
) {
    (void)require_level(level_id);
    if (boundary_polygon.size() < 3 || thickness_meters <= 0.0) {
        throw std::invalid_argument("roof boundary and thickness must be valid");
    }
    if (material_id != 0 && get_material(material_id) == nullptr) {
        throw std::invalid_argument("roof material does not exist");
    }
    if (assembly_id != 0 && get_layered_assembly(assembly_id) == nullptr) {
        throw std::invalid_argument("roof assembly does not exist");
    }
    if (assembly_id != 0 && get_layered_assembly(assembly_id)->kind != LayeredAssemblyKind::Roof) {
        throw std::invalid_argument("roof assembly kind must be Roof");
    }
    if (roof_type == RoofType::SimpleGable) {
        if (!valid_gable_profile(boundary_polygon)) {
            roof_type = RoofType::AutoFootprint;
        }
    }
    if (roof_type == RoofType::SimpleGable || roof_type == RoofType::AutoFootprint) {
        if (!slope_degrees.has_value() || *slope_degrees <= 0.0 || *slope_degrees >= 75.0) {
            slope_degrees = 25.0;
        }
    }
    if (roof_type == RoofType::AutoFootprint && polygon_has_self_intersection(boundary_polygon)) {
        roof_type = RoofType::Flat;
        slope_degrees = std::nullopt;
    }

    const auto id = allocate_id();
    const auto resolved_thickness = assembly_id != 0 ? layered_assembly_total_thickness(*get_layered_assembly(assembly_id)) : thickness_meters;
    const RoofData area_roof{.boundary_polygon = boundary_polygon, .roof_type = roof_type, .thickness_meters = resolved_thickness, .slope_degrees = slope_degrees, .overhang_meters = overhang_meters};
    const auto area = roof_type == RoofType::Flat ? roof_plan_area(area_roof) : roof_surface_area(area_roof);
    auto mesh = roof_type == RoofType::Flat
        ? extrude_polygon_mesh(resolve_roof_boundary(area_roof), resolved_thickness, 0.0)
        : roof_type == RoofType::SimpleGable
            ? build_gable_roof_mesh(area_roof, resolved_thickness)
            : build_auto_footprint_roof_mesh(area_roof, resolved_thickness);
    if (mesh.indices.empty()) {
        mesh = extrude_polygon_mesh(resolve_roof_boundary(area_roof), resolved_thickness, 0.0);
    }
    RoofData roof_data{
        .level_id = level_id,
        .boundary_polygon = std::move(boundary_polygon),
        .source_wall_ids = std::move(source_wall_ids),
        .roof_type = roof_type,
        .thickness_meters = resolved_thickness,
        .slope_degrees = slope_degrees,
        .overhang_meters = overhang_meters,
        .material_id = material_id,
        .assembly_id = assembly_id,
        .generated_geometry_dirty = false,
        .mesh = std::move(mesh),
        .area_square_meters = area,
        .volume_cubic_meters = area * resolved_thickness,
    };
    roof_data.envelope_geometry.dirty = false;
    roof_data.envelope_geometry.assembly_revision = cache_assembly_revision(
        assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id)
    );
    elements_.emplace_back(id, ElementKind::Roof, "Roof", std::move(roof_data));
    index_element(id);
    invalidate_dependency_graph_cache();
    return id;
}


double Document::resolved_roof_surface_area(const RoofData& roof) const {
    return roof_surface_area(roof);
}


} // namespace tbe::core
