#include "tbe/core/IfcExchange.hpp"
#include "IfcLegacyGeometry.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <limits>
#include <map>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string_view>
#include <unordered_set>
#include <unordered_map>
#include <utility>
#include <vector>

namespace tbe::core {

namespace {

std::string hex_decode(std::string_view value) {
    if ((value.size() % 2) != 0) throw std::invalid_argument("invalid IFC semantic sidecar encoding");
    std::string output;
    output.reserve(value.size() / 2);
    for (std::size_t index = 0; index < value.size(); index += 2) {
        unsigned int byte{};
        std::istringstream input{std::string(value.substr(index, 2))};
        input >> std::hex >> byte;
        if (input.fail()) throw std::invalid_argument("invalid IFC semantic sidecar byte");
        output.push_back(static_cast<char>(byte));
    }
    return output;
}


void mark_exact_ifc_geometry(Element& element);

bool assign_exact_mesh(Element& element, const MeshBuffer& global_mesh, double level_elevation) {
    if (global_mesh.vertices.empty() || global_mesh.indices.empty()) return false;
    const auto local_mesh = mesh_relative_to_level(global_mesh, level_elevation);
    switch (element.kind()) {
    case ElementKind::Wall:
        element.wall()->geometry.mesh = local_mesh;
        element.wall()->geometry.dirty = false;
        break;
    case ElementKind::Door:
        element.door()->mesh = local_mesh;
        break;
    case ElementKind::Window:
        element.window()->mesh = local_mesh;
        break;
    case ElementKind::Slab:
        element.slab()->mesh = local_mesh;
        element.slab()->generated_geometry_dirty = false;
        break;
    case ElementKind::Roof:
        element.roof()->mesh = local_mesh;
        element.roof()->generated_geometry_dirty = false;
        break;
    case ElementKind::Column:
        element.column()->mesh = local_mesh;
        element.column()->generated_geometry_dirty = false;
        break;
    case ElementKind::Beam:
        element.beam()->mesh = local_mesh;
        element.beam()->generated_geometry_dirty = false;
        break;
    case ElementKind::Stair:
        element.stair()->mesh = local_mesh;
        element.stair()->generated_geometry_dirty = false;
        break;
    case ElementKind::Level:
    case ElementKind::Room:
    case ElementKind::Proxy:
        return false;
    }
    mark_exact_ifc_geometry(element);
    return true;
}

Point2 placement_point(
    int placement_id,
    const std::unordered_map<int, StepEntity>& entities,
    std::map<int, Point2>& cache,
    std::vector<int>& recursion_guard
) {
    if (const auto found = cache.find(placement_id); found != cache.end()) return found->second;
    if (std::find(recursion_guard.begin(), recursion_guard.end(), placement_id) != recursion_guard.end()) return {};
    const auto found = entities.find(placement_id);
    if (found == entities.end()) return {};
    recursion_guard.push_back(placement_id);
    Point2 result{};
    if (found->second.type == "IFCLOCALPLACEMENT" && found->second.arguments.size() > 1) {
        if (const auto parent = step_reference(found->second.arguments[0]); parent.has_value()) {
            result = placement_point(*parent, entities, cache, recursion_guard);
        }
        if (const auto relative = step_reference(found->second.arguments[1]); relative.has_value()) {
            const auto point = placement_point(*relative, entities, cache, recursion_guard);
            result.x += point.x;
            result.y += point.y;
        }
    } else if (found->second.type == "IFCAXIS2PLACEMENT3D" && !found->second.arguments.empty()) {
        if (const auto point = step_reference(found->second.arguments[0]); point.has_value()) {
            result = placement_point(*point, entities, cache, recursion_guard);
        }
    } else if (found->second.type == "IFCCARTESIANPOINT" && !found->second.arguments.empty()) {
        const auto values = found->second.arguments.front();
        if (values.size() > 2 && values.front() == '(' && values.back() == ')') {
            const auto coordinates = split_step_arguments(std::string_view(values).substr(1, values.size() - 2));
            if (coordinates.size() > 1) {
                result.x = step_number(coordinates[0]).value_or(0.0);
                result.y = step_number(coordinates[1]).value_or(0.0);
            }
        }
    }
    recursion_guard.pop_back();
    cache[placement_id] = result;
    return result;
}

Point2 product_location(
    const StepEntity& entity,
    const std::unordered_map<int, StepEntity>& entities,
    std::map<int, Point2>& cache,
    double length_scale
) {
    if (entity.arguments.size() <= 5) return {};
    const auto placement = step_reference(entity.arguments[5]);
    if (!placement.has_value()) return {};
    std::vector<int> guard;
    const auto point = placement_point(*placement, entities, cache, guard);
    return {.x = point.x * length_scale, .y = point.y * length_scale};
}

std::string product_name(const StepEntity& entity) {
    if (entity.arguments.size() > 2) {
        const auto name = step_string(entity.arguments[2]);
        if (!name.empty()) return name;
    }
    return entity.type + " " + std::to_string(entity.id);
}

void set_ifc_metadata(Element& element, const StepEntity& source, std::string warning = {}) {
    if (!source.arguments.empty()) {
        element.metadata()["ifc_guid"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = step_string(source.arguments.front()),
        };
    }
    element.metadata()["ifc_entity"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = source.type,
    };
    if (!warning.empty()) {
        element.metadata()["ifc_import_note"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(warning),
        };
    }
}

void mark_exact_ifc_geometry(Element& element) {
    element.metadata()["ifc_exact_geometry"] = MetadataValue{
        .kind = MetadataValueKind::Boolean,
        .value = "true",
    };
}

struct ProxyProfile {
    double width_meters{};
    double depth_meters{};
    double height_meters{};
};

std::optional<ProxyProfile> proxy_profile_for(std::string_view type) {
    // These are physical IFC products commonly emitted by architectural,
    // structural and MEP exporters. They are only used when the source has no
    // representation that the native tessellator can decode; preserve their
    // location and identity instead of silently dropping them.
    if (type == "IFCFURNISHINGELEMENT" || type == "IFCFURNITURE") return ProxyProfile{1.2, 0.8, 1.0};
    if (type == "IFCRAILING") return ProxyProfile{2.0, 0.08, 1.0};
    if (type == "IFCPLATE" || type == "IFCFOOTING") return ProxyProfile{2.0, 2.0, 0.20};
    if (type == "IFCMEMBER") return ProxyProfile{2.0, 0.20, 0.20};
    if (type == "IFCPILE") return ProxyProfile{0.40, 0.40, 3.0};
    if (type == "IFCCURTAINWALL") return ProxyProfile{4.0, 0.15, 3.0};
    if (type == "IFCRAMP") return ProxyProfile{3.0, 1.0, 0.80};
    if (type == "IFCCHIMNEY") return ProxyProfile{1.0, 1.0, 2.0};
    if (type == "IFCBUILDINGELEMENTPROXY") return ProxyProfile{1.0, 1.0, 1.0};
    if (type == "IFCFLOWSEGMENT") return ProxyProfile{2.0, 0.25, 0.25};
    if (type == "IFCFLOWFITTING") return ProxyProfile{0.50, 0.50, 0.50};
    if (type == "IFCFLOWTERMINAL") return ProxyProfile{0.50, 0.50, 0.80};
    if (type == "IFCDISTRIBUTIONELEMENT") return ProxyProfile{0.80, 0.80, 1.0};
    if (type == "IFCENERGYCONVERSIONDEVICE") return ProxyProfile{1.0, 1.0, 1.0};
    if (type == "IFCELECTRICAPPLIANCE") return ProxyProfile{0.60, 0.60, 0.80};
    if (type == "IFCMOTORCONNECTION") return ProxyProfile{0.40, 0.40, 0.40};
    if (type == "IFCFASTENER" || type == "IFCMECHANICALFASTENER") return ProxyProfile{0.15, 0.15, 0.15};
    if (type == "IFCDISCRETEACCESSORY") return ProxyProfile{0.40, 0.40, 0.40};
    if (type == "IFCGEOGRAPHICELEMENT") return ProxyProfile{4.0, 4.0, 0.50};
    if (type == "IFCVEHICLE") return ProxyProfile{2.0, 4.0, 1.50};
    if (type.rfind("IFC", 0) == 0 &&
        type.rfind("IFCREL", 0) != 0 &&
        type != "IFCSPACE" && type != "IFCANNOTATION" &&
        type != "IFCOPENINGELEMENT" && type != "IFCVOIDINGFEATURE" &&
        type != "IFCBUILDINGSTOREY" && type != "IFCBUILDING" &&
        type != "IFCSITE" && type != "IFCPROJECT" &&
        type.find("TYPE") == std::string::npos &&
        type.find("MATERIAL") == std::string::npos &&
        type.find("PROPERTY") == std::string::npos &&
        type.find("QUANTITY") == std::string::npos &&
        type.find("STYLE") == std::string::npos) {
        return ProxyProfile{1.0, 1.0, 1.0};
    }
    return std::nullopt;
}

} // namespace

Document import_ifc(const std::filesystem::path& path, std::string document_name, IfcExchangeReport* report) {
    std::ifstream file(path, std::ios::binary);
    if (!file) throw std::runtime_error("unable to open IFC import path");
    std::ostringstream buffer;
    buffer << file.rdbuf();
    const auto contents = buffer.str();
    constexpr std::string_view marker = "/* TBE_DOCUMENT_JSON_HEX ";
    const auto begin = contents.find(marker);
    if (begin != std::string::npos) {
        const auto value_begin = begin + marker.size();
        const auto value_end = contents.find(" */", value_begin);
        if (value_end == std::string::npos) throw std::invalid_argument("truncated IFC semantic sidecar");
        auto document = Document::from_json(hex_decode(std::string_view(contents).substr(value_begin, value_end - value_begin)));
        if (report != nullptr) report->imported_elements = document.elements().size();
        return document;
    }

    const auto entities = parse_step_entities(contents);
    std::unordered_map<int, StepEntity> by_id;
    for (const auto& entity : entities) by_id.emplace(entity.id, entity);
    Document document(std::move(document_name));
    // Third-party files can contain hundreds of walls with incomplete
    // placement/connection data. Rebuilding automatic joins for every
    // approximated fallback wall is both unnecessary and quadratic; the
    // imported geometry is regenerated once by the render-scene query.
    document.set_automatic_wall_join_enabled(false);
    const auto length_scale = length_scale_from_units(entities);
    std::map<int, ElementId> levels;
    std::map<int, Point2> placement_point_cache;
    std::map<int, IfcTransform> placement_transform_cache;
    std::map<int, MeshBuffer> exact_mesh_cache;
    std::unordered_set<int> fallback_level_entities;
    bool used_approximation = false;
    const auto supported_type = [](std::string_view type) {
        return type == "IFCBUILDINGSTOREY" || type == "IFCLEVEL" ||
            type == "IFCWALL" || type == "IFCWALLSTANDARDCASE" ||
            type == "IFCDOOR" || type == "IFCWINDOW" || type == "IFCSLAB" ||
            type == "IFCROOF" || type == "IFCCOLUMN" || type == "IFCBEAM" ||
            type == "IFCSTAIR" || type == "IFCSTAIRFLIGHT";
    };
    const auto has_supported_entity = std::any_of(entities.begin(), entities.end(), [&](const auto& entity) {
        return supported_type(entity.type) || (entity.arguments.size() >= 7 && proxy_profile_for(entity.type).has_value());
    });
    if (!has_supported_entity) {
        if (report != nullptr) {
            report->warnings.push_back("IFC STEP data did not contain supported semantic entities.");
        }
        return document;
    }

    const auto storey_elevation = [&](const StepEntity& entity) {
        if (entity.arguments.size() > 5) {
            if (const auto placement_id = step_reference(entity.arguments[5]); placement_id.has_value()) {
                std::vector<int> guard;
                const auto placement = axis_placement_transform(
                    *placement_id, by_id, placement_transform_cache, guard);
                if (std::isfinite(placement.origin.z)) {
                    return placement.origin.z * length_scale;
                }
            }
        }
        // IFC2x3 exporters sometimes omit ObjectPlacement and only populate
        // the optional Elevation attribute at the end of the storey entity.
        return last_step_number(entity).value_or(0.0) * length_scale;
    };
    std::map<int, double> level_elevation_by_ifc_id;
    for (const auto& entity : entities) {
        if (entity.type != "IFCBUILDINGSTOREY" && entity.type != "IFCLEVEL") continue;
        const auto elevation = storey_elevation(entity);
        ElementId level_id{};
        for (const auto& [existing_ifc_id, existing_elevation] : level_elevation_by_ifc_id) {
            if (std::abs(existing_elevation - elevation) <= 1.0e-6) {
                level_id = levels.at(existing_ifc_id);
                if (report != nullptr) {
                    report->warnings.push_back(
                        "Merged IFC storey " + std::to_string(entity.id) +
                        " into the existing level because both storeys have the same elevation.");
                }
                break;
            }
        }
        if (level_id == 0) {
            level_id = document.create_level(product_name(entity), elevation, 3.0);
            level_elevation_by_ifc_id[entity.id] = elevation;
            if (auto* created = document.find_ptr(level_id); created != nullptr) set_ifc_metadata(*created, entity);
        }
        levels[entity.id] = level_id;
    }
    if (levels.empty()) {
        const auto level_id = document.create_level("Level 1", 0.0, 3.0);
        levels[-1] = level_id;
    }
    auto default_level = levels.begin()->second;
    const auto level_elevation_for = [&](ElementId level_id) {
        const auto* level_element = document.find_ptr(level_id);
        return level_element != nullptr && level_element->level() != nullptr
            ? level_element->level()->elevation_meters
            : 0.0;
    };
    for (const auto& [_, level_id] : levels) {
        if (level_elevation_for(level_id) < level_elevation_for(default_level)) {
            default_level = level_id;
        }
    }
    const auto exact_mesh_for = [&](const StepEntity& entity) {
        return product_mesh(entity, by_id, length_scale, placement_transform_cache, exact_mesh_cache);
    };

    // Resolve an IFC product to its actual building storey. Most exporters
    // use IFCRELCONTAINEDINSPATIALSTRUCTURE directly, while some place
    // products inside an IFCSPACE or another decomposition below the storey.
    // Following both relation families keeps the semantic level assignment
    // correct without changing the imported world-space geometry.
    std::unordered_map<int, int> spatial_parent_by_child;
    std::unordered_map<int, int> aggregate_parent_by_child;
    for (const auto& relation : entities) {
        if (relation.type == "IFCRELCONTAINEDINSPATIALSTRUCTURE" && relation.arguments.size() > 5) {
            const auto parent = step_reference(relation.arguments[5]);
            if (!parent.has_value()) continue;
            for (const auto child : references_in(relation.arguments[4])) {
                spatial_parent_by_child[child] = *parent;
            }
        } else if ((relation.type == "IFCRELAGGREGATES" ||
                    relation.type == "IFCRELDECOMPOSES" ||
                    relation.type == "IFCRELNESTS") &&
            relation.arguments.size() > 5) {
            const auto parent = step_reference(relation.arguments[4]);
            if (!parent.has_value()) continue;
            for (const auto child : references_in(relation.arguments[5])) {
                aggregate_parent_by_child[child] = *parent;
            }
        }
    }
    const auto ifc_storey_for = [&](const StepEntity& entity) -> std::optional<int> {
        auto current = entity.id;
        std::unordered_set<int> visited;
        for (std::size_t depth = 0; depth < 64 && visited.insert(current).second; ++depth) {
            if (levels.find(current) != levels.end()) return current;
            if (const auto contained = spatial_parent_by_child.find(current);
                contained != spatial_parent_by_child.end()) {
                current = contained->second;
                continue;
            }
            if (const auto aggregate = aggregate_parent_by_child.find(current);
                aggregate != aggregate_parent_by_child.end()) {
                current = aggregate->second;
                continue;
            }
            break;
        }
        return std::nullopt;
    };
    const auto level_for = [&](const StepEntity& entity) {
        if (const auto storey_id = ifc_storey_for(entity); storey_id.has_value()) {
            return levels.at(*storey_id);
        }
        if (entity.type != "IFCBUILDINGSTOREY" && entity.type != "IFCLEVEL") {
            fallback_level_entities.insert(entity.id);
        }
        return default_level;
    };

    struct ImportedWall {
        ElementId id{};
        Line2 axis{};
        ElementId level_id{};
    };
    std::vector<ImportedWall> imported_walls;
    for (const auto& entity : entities) {
        if (entity.type != "IFCWALL" && entity.type != "IFCWALLSTANDARDCASE") continue;
        const auto origin = product_location(entity, by_id, placement_point_cache, length_scale);
        const auto wall_id = document.create_wall(product_name(entity),
            Line2{.start = origin, .end = {.x = origin.x + 4.0, .y = origin.y}},
            0.2, 3.0, level_for(entity));
        if (auto* created = document.find_ptr(wall_id); created != nullptr) {
            const auto exact_mesh = exact_mesh_for(entity);
            if (!exact_mesh.vertices.empty() && !exact_mesh.indices.empty()) {
                created->wall()->geometry.mesh = mesh_relative_to_level(exact_mesh, level_elevation_for(level_for(entity)));
                created->wall()->geometry.dirty = false;
                set_ifc_metadata(*created, entity, "Exact IFC BREP mesh imported.");
                mark_exact_ifc_geometry(*created);
            } else {
                set_ifc_metadata(*created, entity,
                    "Third-party IFC geometry was imported through the semantic fallback; default wall dimensions were used.");
            }
        }
        imported_walls.push_back(ImportedWall{
            .id = wall_id,
            .axis = Line2{.start = origin, .end = {.x = origin.x + 4.0, .y = origin.y}},
            .level_id = level_for(entity),
        });
        used_approximation = true;
    }
    std::size_t skipped_openings = 0;
    std::map<std::string, std::size_t> proxy_counts;
    std::map<std::string, std::size_t> proxy_exact_counts;
    std::map<std::string, std::size_t> proxy_fallback_counts;
    std::map<std::string, std::size_t> skipped_non_renderable_counts;
    for (const auto& entity : entities) {
        if (entity.type != "IFCDOOR" && entity.type != "IFCWINDOW") continue;
        const auto origin = product_location(entity, by_id, placement_point_cache, length_scale);
        if (imported_walls.empty()) {
            ++skipped_openings;
            continue;
        }

        const auto opening_level_id = level_for(entity);
        std::vector<std::pair<double, std::size_t>> candidates;
        candidates.reserve(imported_walls.size());
        for (std::size_t index = 0; index < imported_walls.size(); ++index) {
            const auto& axis = imported_walls[index].axis;
            const auto dx = axis.end.x - axis.start.x;
            const auto dy = axis.end.y - axis.start.y;
            const auto length_squared = dx * dx + dy * dy;
            const auto projection = length_squared <= 0.0
                ? 0.0
                : ((origin.x - axis.start.x) * dx + (origin.y - axis.start.y) * dy) / length_squared;
            const auto clamped = std::clamp(projection, 0.0, 1.0);
            const auto closest_x = axis.start.x + dx * clamped;
            const auto closest_y = axis.start.y + dy * clamped;
            const auto distance_x = origin.x - closest_x;
            const auto distance_y = origin.y - closest_y;
            if (imported_walls[index].level_id != opening_level_id) continue;
            candidates.emplace_back(distance_x * distance_x + distance_y * distance_y, index);
        }
        if (candidates.empty()) {
            // A few exporters omit the opening's containment relation even
            // though the host wall is correctly contained. Keep the opening
            // import usable in that case, but prefer the same-level host
            // whenever the source provides enough information.
            for (std::size_t index = 0; index < imported_walls.size(); ++index) {
                const auto& axis = imported_walls[index].axis;
                const auto dx = axis.end.x - axis.start.x;
                const auto dy = axis.end.y - axis.start.y;
                const auto length_squared = dx * dx + dy * dy;
                const auto projection = length_squared <= 0.0
                    ? 0.0
                    : ((origin.x - axis.start.x) * dx + (origin.y - axis.start.y) * dy) / length_squared;
                const auto clamped = std::clamp(projection, 0.0, 1.0);
                const auto closest_x = axis.start.x + dx * clamped;
                const auto closest_y = axis.start.y + dy * clamped;
                const auto distance_x = origin.x - closest_x;
                const auto distance_y = origin.y - closest_y;
                candidates.emplace_back(distance_x * distance_x + distance_y * distance_y, index);
            }
        }
        std::sort(candidates.begin(), candidates.end());

        const auto is_door = entity.type == "IFCDOOR";
        const auto opening_width = is_door ? 0.9 : 1.2;
        const auto opening_height = is_door ? 2.1 : 1.2;
        const auto sill_height = is_door ? 0.0 : 1.0;
        bool imported_opening = false;
        for (const auto& [distance, candidate_index] : candidates) {
            (void)distance;
            const auto& host = imported_walls[candidate_index];
            const auto dx = host.axis.end.x - host.axis.start.x;
            const auto dy = host.axis.end.y - host.axis.start.y;
            const auto host_length = std::sqrt(dx * dx + dy * dy);
            if (host_length <= 0.0) continue;
            const auto projected = ((origin.x - host.axis.start.x) * dx +
                (origin.y - host.axis.start.y) * dy) / host_length;
            const auto offset = std::clamp(
                projected,
                opening_width * 0.5,
                host_length - opening_width * 0.5);
            try {
                const auto id = is_door
                    ? document.create_door(product_name(entity), host.id, offset, opening_width, opening_height)
                    : document.create_window(product_name(entity), host.id, offset, opening_width, opening_height, sill_height);
                if (auto* created = document.find_ptr(id); created != nullptr) {
                    const auto exact_mesh = exact_mesh_for(entity);
                    if (!exact_mesh.vertices.empty() && !exact_mesh.indices.empty()) {
                        if (auto* door = created->door(); door != nullptr) {
                            door->mesh = mesh_relative_to_level(exact_mesh, level_elevation_for(door->level_id));
                        } else if (auto* window = created->window(); window != nullptr) {
                            window->mesh = mesh_relative_to_level(exact_mesh, level_elevation_for(window->level_id));
                        }
                        set_ifc_metadata(*created, entity, "Exact IFC BREP mesh imported.");
                        mark_exact_ifc_geometry(*created);
                    } else {
                        set_ifc_metadata(*created, entity,
                            "Opening host was inferred from the nearest imported wall; source profile was approximated.");
                    }
                }
                imported_opening = true;
                break;
            } catch (const std::invalid_argument&) {
                // Another source opening may already occupy this fallback
                // slot. Try the next nearest wall instead of aborting the
                // complete third-party import.
            }
        }
        if (!imported_opening) ++skipped_openings;
    }
    for (const auto& entity : entities) {
        const auto origin = product_location(entity, by_id, placement_point_cache, length_scale);
        const auto level_id = level_for(entity);
        if (entity.type == "IFCSLAB") {
            const auto id = document.create_slab(level_id, {{origin.x, origin.y}, {origin.x + 4.0, origin.y},
                {origin.x + 4.0, origin.y + 4.0}, {origin.x, origin.y + 4.0}}, 0.2);
            if (auto* created = document.find_ptr(id); created != nullptr) {
                const auto exact_mesh = exact_mesh_for(entity);
                if (assign_exact_mesh(*created, exact_mesh, level_elevation_for(level_id))) {
                    set_ifc_metadata(*created, entity, "Exact IFC BREP mesh imported.");
                } else {
                    set_ifc_metadata(*created, entity,
                        "Slab profile was approximated because no supported swept profile was found.");
                    used_approximation = true;
                }
            }
        } else if (entity.type == "IFCROOF") {
            const auto id = document.create_roof(level_id, {{origin.x, origin.y}, {origin.x + 4.0, origin.y},
                {origin.x + 4.0, origin.y + 4.0}, {origin.x, origin.y + 4.0}}, RoofType::Flat, 0.2);
            if (auto* created = document.find_ptr(id); created != nullptr) {
                const auto exact_mesh = exact_mesh_for(entity);
                if (assign_exact_mesh(*created, exact_mesh, level_elevation_for(level_id))) {
                    set_ifc_metadata(*created, entity, "Exact IFC BREP mesh imported.");
                } else {
                    set_ifc_metadata(*created, entity,
                        "Roof profile was approximated because no supported swept profile was found.");
                    used_approximation = true;
                }
            }
        } else if (entity.type == "IFCCOLUMN") {
            const auto id = document.create_column(level_id, origin, 0.3, 0.3, 3.0, 0);
            if (auto* created = document.find_ptr(id); created != nullptr) {
                const auto exact_mesh = exact_mesh_for(entity);
                if (assign_exact_mesh(*created, exact_mesh, level_elevation_for(level_id))) {
                    set_ifc_metadata(*created, entity, "Exact IFC BREP mesh imported.");
                } else {
                    set_ifc_metadata(*created, entity,
                        "Column profile was approximated because no supported swept profile was found.");
                    used_approximation = true;
                }
            }
        } else if (entity.type == "IFCBEAM") {
            const auto id = document.create_beam(level_id, origin, {.x = origin.x + 4.0, .y = origin.y}, 0.25, 0.35, 0);
            if (auto* created = document.find_ptr(id); created != nullptr) {
                const auto exact_mesh = exact_mesh_for(entity);
                if (assign_exact_mesh(*created, exact_mesh, level_elevation_for(level_id))) {
                    set_ifc_metadata(*created, entity, "Exact IFC BREP mesh imported.");
                } else {
                    set_ifc_metadata(*created, entity,
                        "Beam profile was approximated because no supported swept profile was found.");
                    used_approximation = true;
                }
            }
        } else if (entity.type == "IFCSTAIR" || entity.type == "IFCSTAIRFLIGHT") {
            const auto id = document.create_stair(level_id, level_id, origin, {.x = 1.0, .y = 0.0},
                1.0, 3.0, 4.0, 12, 12, 0);
            if (auto* created = document.find_ptr(id); created != nullptr) {
                const auto exact_mesh = exact_mesh_for(entity);
                if (assign_exact_mesh(*created, exact_mesh, level_elevation_for(level_id))) {
                    set_ifc_metadata(*created, entity, "Exact IFC BREP mesh imported.");
                } else {
                    set_ifc_metadata(*created, entity,
                        "Stair profile was approximated because no supported swept profile was found.");
                    used_approximation = true;
                }
            }
        }
    }
    for (const auto& entity : entities) {
        if (entity.arguments.size() < 7) continue;
        if (entity.type == "IFCWALL" || entity.type == "IFCWALLSTANDARDCASE" ||
            entity.type == "IFCDOOR" || entity.type == "IFCWINDOW" ||
            entity.type == "IFCSLAB" || entity.type == "IFCROOF" ||
            entity.type == "IFCCOLUMN" || entity.type == "IFCBEAM" ||
            entity.type == "IFCSTAIR" || entity.type == "IFCSTAIRFLIGHT") {
            continue;
        }
        const auto profile = proxy_profile_for(entity.type);
        const auto exact_mesh = exact_mesh_for(entity);
        const auto exact_bounds = mesh_bounds(exact_mesh);
        const auto has_exact_mesh = !exact_mesh.vertices.empty() && !exact_mesh.indices.empty() && exact_bounds.valid;
        if (!profile.has_value() && !has_exact_mesh) {
            if (entity.type == "IFCSPACE" || entity.type == "IFCANNOTATION") {
                ++skipped_non_renderable_counts[entity.type];
            }
            continue;
        }
        const auto origin = product_location(entity, by_id, placement_point_cache, length_scale);
        const auto level_id = level_for(entity);
        const auto proxy_position = has_exact_mesh
            ? Point2{
                .x = (exact_bounds.minimum.x + exact_bounds.maximum.x) * 0.5,
                .y = (exact_bounds.minimum.y + exact_bounds.maximum.y) * 0.5,
            }
            : origin;
        const auto width = has_exact_mesh
            ? std::max(0.01, exact_bounds.maximum.x - exact_bounds.minimum.x)
            : profile->width_meters;
        const auto depth = has_exact_mesh
            ? std::max(0.01, exact_bounds.maximum.y - exact_bounds.minimum.y)
            : profile->depth_meters;
        const auto height = has_exact_mesh
            ? std::max(0.01, exact_bounds.maximum.z - exact_bounds.minimum.z)
            : profile->height_meters;
        const auto id = document.create_proxy(
            product_name(entity),
            level_id,
            proxy_position,
            width,
            depth,
            height
        );
        if (auto* created = document.find_ptr(id); created != nullptr) {
            if (has_exact_mesh) {
                created->proxy()->mesh = mesh_relative_to_level(exact_mesh, level_elevation_for(level_id));
                set_ifc_metadata(*created, entity, "Exact IFC BREP mesh imported.");
                mark_exact_ifc_geometry(*created);
            } else {
                set_ifc_metadata(*created, entity,
                    "Exact IFC profile was not available in the lightweight reader; a selectable envelope was created.");
                used_approximation = true;
            }
        }
        ++proxy_counts[entity.type];
        if (has_exact_mesh) {
            ++proxy_exact_counts[entity.type];
        } else {
            ++proxy_fallback_counts[entity.type];
        }
    }
    if (report != nullptr) {
        report->imported_elements = document.elements().size();
        if (skipped_openings != 0) {
            report->warnings.push_back("Skipped " + std::to_string(skipped_openings) +
                " overlapping or unhosted third-party openings in the lightweight fallback.");
        }
        if (!fallback_level_entities.empty()) {
            report->warnings.push_back(
                "Used the lowest level as fallback for " +
                std::to_string(fallback_level_entities.size()) +
                " IFC products without a resolvable storey containment relation.");
        }
        if (!proxy_fallback_counts.empty()) {
            std::ostringstream proxy_warning;
            proxy_warning << "Imported unsupported physical IFC products as lightweight envelopes: ";
            bool first = true;
            for (const auto& [type, count] : proxy_fallback_counts) {
                if (!first) proxy_warning << ", ";
                first = false;
                proxy_warning << type << " (" << count << ")";
            }
            report->warnings.push_back(proxy_warning.str());
        }
        if (!proxy_exact_counts.empty()) {
            std::ostringstream exact_warning;
            exact_warning << "Imported exact IFC mesh for physical products: ";
            bool first = true;
            for (const auto& [type, count] : proxy_exact_counts) {
                if (!first) exact_warning << ", ";
                first = false;
                exact_warning << type << " (" << count << ")";
            }
            report->warnings.push_back(exact_warning.str());
        }
        if (!skipped_non_renderable_counts.empty()) {
            std::ostringstream skipped_warning;
            skipped_warning << "Skipped non-renderable IFC semantic entities: ";
            bool first = true;
            for (const auto& [type, count] : skipped_non_renderable_counts) {
                if (!first) skipped_warning << ", ";
                first = false;
                skipped_warning << type << " (" << count << ")";
            }
            skipped_warning << ". These require room/annotation-specific views rather than 3D product geometry.";
            report->warnings.push_back(skipped_warning.str());
        }
        if (used_approximation) {
            report->warnings.push_back(
                "Third-party IFC imported with semantic fallback. Some profiles and containment relations were approximated; review marked elements before editing.");
        } else if (report->imported_elements == 1 && entities.empty()) {
            report->warnings.push_back("IFC file did not contain supported semantic entities.");
        }
    }
    if (document.elements().size() == 1 && entities.empty()) {
        if (report != nullptr) report->warnings.push_back("IFC STEP data could not be parsed.");
    }
    return document;
}

} // namespace tbe::core
