#include "tbe/core/Document.hpp"
#include "DocumentInternal.hpp"

#include "tbe/core/GeometryService.hpp"
#include "tbe/core/PolygonTriangulation.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <fstream>
#include <limits>
#include <numbers>
#include <numeric>
#include <set>
#include <sstream>
#include <stdexcept>
#include <utility>
#ifdef __ANDROID__
#include <android/log.h>
#define LOG_BENCH(...) __android_log_print(ANDROID_LOG_INFO, "TBE_BENCH", __VA_ARGS__)
#else
#define LOG_BENCH(...)
#endif

namespace tbe::core {
using namespace detail;

namespace {


std::map<double, ElementId> build_level_elevation_index(const std::vector<Element>& elements) {
    std::map<double, ElementId> index;
    for (const auto& element : elements) {
        const auto* level = element.level();
        if (level == nullptr) {
            continue;
        }
        const auto next = index.lower_bound(level->elevation_meters);
        const auto conflicts = [&](const auto iterator) {
            return iterator != index.end() &&
                std::abs(iterator->first - level->elevation_meters) <= epsilon;
        };
        if (conflicts(next) || (next != index.begin() && conflicts(std::prev(next)))) {
            throw std::invalid_argument("level elevations must be unique");
        }
        index.emplace(level->elevation_meters, element.id());
    }
    return index;
}








} // namespace

Document::Document(std::string name)
    : name_(std::move(name)) {
    if (name_.empty()) {
        throw std::invalid_argument("document name must not be empty");
    }
}

std::string_view Document::name() const noexcept {
    return name_;
}

const UnitSettings& Document::unit_settings() const noexcept {
    return unit_settings_;
}

void Document::set_unit_settings(UnitSettings settings) {
    unit_settings_ = std::move(settings);
}

void Document::rename(std::string name) {
    if (name.empty()) {
        throw std::invalid_argument("document name must not be empty");
    }

    name_ = std::move(name);
}



void Document::set_element_family_reference(
    ElementId element_id,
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
    auto* element = find_ptr(element_id);
    if (element == nullptr) {
        throw std::invalid_argument("element does not exist");
    }
    if (family_asset_id.empty() || family_name.empty() || family_type_id.empty() ||
        family_type_name.empty() || family_category.empty()) {
        throw std::invalid_argument("family reference fields are required");
    }
    const auto is_structural_family = (family_category == "column" || family_category == "structural");

    auto& metadata = element->metadata();
    metadata["family_asset_id"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_asset_id),
    };
    metadata["family_name"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_name),
    };
    metadata["family_type_id"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_type_id),
    };
    metadata["family_type_name"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_type_name),
    };
    metadata["family_category"] = MetadataValue{
        .kind = MetadataValueKind::Text,
        .value = std::move(family_category),
    };
    if (!family_asset_path.empty()) {
        metadata["family_asset_path"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(family_asset_path),
        };
    } else {
        metadata.erase("family_asset_path");
    }
    if (!family_parameter_definitions_json.empty()) {
        metadata["family_parameter_definitions_json"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(family_parameter_definitions_json),
        };
    } else {
        metadata.erase("family_parameter_definitions_json");
    }
    if (!family_parameter_values_json.empty()) {
        metadata["family_parameter_values_json"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(family_parameter_values_json),
        };
    } else {
        metadata.erase("family_parameter_values_json");
    }
    if (!family_plan_svg.empty()) {
        metadata["family_plan_svg"] = MetadataValue{
            .kind = MetadataValueKind::Text,
            .value = std::move(family_plan_svg),
        };
    } else {
        metadata.erase("family_plan_svg");
    }
    element->touch();
    if (is_structural_family) {
        auto_join_structural_elements();
    }
}



void Document::update_family_instance(
    ElementId element_id,
    Point2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    MeshBuffer mesh
) {
    if (!std::isfinite(position.x) || !std::isfinite(position.y) ||
        !std::isfinite(width_meters) || !std::isfinite(depth_meters) ||
        !std::isfinite(height_meters) || width_meters <= 0.0 ||
        depth_meters <= 0.0 || height_meters <= 0.0) {
        throw std::invalid_argument("family instance geometry is invalid");
    }
    auto* element = find_ptr(element_id);
    if (element == nullptr) throw std::invalid_argument("element does not exist");
    if (auto* column = element->column()) {
        column->position = position;
        column->width_meters = width_meters;
        column->depth_meters = depth_meters;
        column->height_meters = height_meters;
        column->generated_geometry_dirty = true;
        element->touch();
        return;
    }
    if (auto* proxy = element->proxy()) {
        if (mesh.vertices.empty() || mesh.indices.empty() || mesh.indices.size() % 3 != 0) {
            throw std::invalid_argument("family proxy mesh must contain triangles");
        }
        for (const auto index : mesh.indices) {
            if (index >= mesh.vertices.size()) {
                throw std::invalid_argument("family proxy mesh index is out of range");
            }
        }
        proxy->position = position;
        proxy->width_meters = width_meters;
        proxy->depth_meters = depth_meters;
        proxy->height_meters = height_meters;
        proxy->mesh = std::move(mesh);
        element->touch();
        return;
    }
    throw std::invalid_argument("element kind is not a reusable family instance");
}





ElementId Document::create_slab(
    ElementId level_id,
    std::vector<Point2> boundary_polygon,
    double thickness_meters,
    ElementId material_id,
    ElementId assembly_id,
    double elevation_offset_meters
) {
    (void)require_level(level_id);
    if (boundary_polygon.size() < 3 || thickness_meters <= 0.0) {
        throw std::invalid_argument("slab boundary and thickness must be valid");
    }
    if (material_id != 0 && get_material(material_id) == nullptr) {
        throw std::invalid_argument("slab material does not exist");
    }
    const auto* slab_assembly = assembly_id == 0 ? nullptr : get_layered_assembly(assembly_id);
    if (assembly_id != 0 && slab_assembly == nullptr) {
        throw std::invalid_argument("slab assembly does not exist");
    }
    if (slab_assembly != nullptr && slab_assembly->kind != LayeredAssemblyKind::Floor) {
        throw std::invalid_argument("slab assembly kind must be Floor");
    }
    const auto resolved_thickness = slab_assembly == nullptr
        ? thickness_meters
        : layered_assembly_total_thickness(*slab_assembly);

    const auto id = allocate_id();
    auto area = detail::polygon_area(boundary_polygon);
    // Creation is an interactive operation. Keep the initial mesh at the
    // envelope level and defer the compound build until a detail consumer
    // explicitly asks for it.
    auto mesh = extrude_polygon_mesh(boundary_polygon, resolved_thickness, elevation_offset_meters);
    const auto envelope_material_id = slab_assembly != nullptr && !slab_assembly->layers.empty()
        ? slab_assembly->layers.front().material_id
        : material_id;
    assign_cache_material(mesh, envelope_material_id);
    SlabData slab{
        .level_id = level_id,
        .boundary_polygon = std::move(boundary_polygon),
        .thickness_meters = resolved_thickness,
        .material_id = material_id,
        .assembly_id = assembly_id,
        .elevation_offset_meters = elevation_offset_meters,
        .generated_geometry_dirty = false,
        .mesh = std::move(mesh),
        .area_square_meters = area,
        .volume_cubic_meters = area * resolved_thickness,
    };
    slab.envelope_geometry.dirty = false;
    slab.envelope_geometry.assembly_revision = cache_assembly_revision(slab_assembly);
    slab.envelope_geometry.mesh = slab.mesh;
    elements_.emplace_back(id, ElementKind::Slab, "Slab", std::move(slab));
    index_element(id);
    auto_join_structural_elements();
    invalidate_dependency_graph_cache();
    return id;
}




ElementId Document::create_proxy(
    std::string name,
    ElementId level_id,
    Point2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    MeshBuffer mesh
) {
    if (name.empty()) {
        throw std::invalid_argument("proxy name must not be empty");
    }
    (void)require_level(level_id);
    if (width_meters <= 0.0 || depth_meters <= 0.0 || height_meters <= 0.0) {
        throw std::invalid_argument("proxy dimensions must be positive");
    }
    const auto id = allocate_id();
    elements_.emplace_back(id, ElementKind::Proxy, std::move(name), ProxyData{
        .level_id = level_id,
        .position = position,
        .width_meters = width_meters,
        .depth_meters = depth_meters,
        .height_meters = height_meters,
        .mesh = std::move(mesh),
    });
    index_element(id);
    invalidate_dependency_graph_cache();
    return id;
}



void Document::delete_element(ElementId element_id) {
    auto* element = find_ptr(element_id);
    if (element == nullptr) {
        throw std::invalid_argument("element does not exist");
    }
    const auto is_level = element->level() != nullptr;

    if (const auto* wall = element->wall()) {
        std::vector<ElementId> hosted_ids;
        for (const auto& opening : wall->openings) {
            // Doors and windows are owned by their host wall. Structural
            // voids are only derived cut relations: their column/beam cutter
            // remains an independent semantic element and must survive when
            // the wall is deleted.
            if (opening.kind == OpeningKind::Door || opening.kind == OpeningKind::Window) {
                hosted_ids.push_back(opening.element_id);
            }
        }
        for (const auto hosted_id : hosted_ids) {
            remove_element(hosted_id);
        }
        remove_element(element_id);
        if (automatic_wall_join_enabled_) {
            auto_join_walls();
            detect_rooms();
        }
        invalidate_dependency_graph_cache();
        return;
    }

    if (const auto* door = element->door()) {
        remove_hosted_opening(door->host_wall_id, element_id);
        remove_element(element_id);
        if (automatic_wall_join_enabled_) {
            detect_rooms();
        }
        invalidate_dependency_graph_cache();
        return;
    }

    if (const auto* window = element->window()) {
        remove_hosted_opening(window->host_wall_id, element_id);
        remove_element(element_id);
        if (automatic_wall_join_enabled_) {
            detect_rooms();
        }
        invalidate_dependency_graph_cache();
        return;
    }

    const auto is_structural = element->column() != nullptr || element->beam() != nullptr;
    remove_element(element_id);
    if (is_structural && automatic_wall_join_enabled_) {
        // Structural cuts and joins are derived, never owned by the deleted
        // element. Re-resolve immediately so no wall retains a stale void.
        auto_join_structural_elements();
    }
    if (is_level && automatic_wall_join_enabled_) {
        detect_rooms();
    }
    invalidate_dependency_graph_cache();
}




const std::vector<HostRelation>& Document::host_relations() const noexcept {
    return host_relations_;
}




double Document::resolved_wall_base_elevation(const WallData& wall) const {
    return level_elevation(wall.base_level_id != 0 ? wall.base_level_id : wall.level_id) + wall.base_offset_meters;
}

double Document::resolved_wall_height(const WallData& wall) const {
    if (wall.height_mode == WallHeightMode::TopLevel && wall.top_level_id != 0) {
        const auto top = level_elevation(wall.top_level_id) + wall.top_offset_meters;
        return std::max(0.01, top - resolved_wall_base_elevation(wall));
    }
    return std::max(0.01, wall.height_meters);
}



void Document::set_wall_level_constraints(
    ElementId wall_id,
    ElementId base_level_id,
    ElementId top_level_id,
    double base_offset_meters,
    double top_offset_meters,
    WallHeightMode height_mode
) {
    auto& wall_element = require_wall(wall_id);
    auto* wall = wall_element.wall();
    if (base_level_id != 0) {
        (void)require_level(base_level_id);
    }
    if (top_level_id != 0) {
        (void)require_level(top_level_id);
    }
    if (height_mode == WallHeightMode::TopLevel && top_level_id == 0) {
        throw std::invalid_argument("top level constraint requires top_level_id");
    }
    if (!std::isfinite(base_offset_meters) || !std::isfinite(top_offset_meters)) {
        throw std::invalid_argument("wall level offsets must be finite");
    }
    if (height_mode == WallHeightMode::TopLevel) {
        const auto base = level_elevation(base_level_id) + base_offset_meters;
        const auto top = level_elevation(top_level_id) + top_offset_meters;
        if (!std::isfinite(base) || !std::isfinite(top) || top <= base + epsilon) {
            throw std::invalid_argument("wall top level must be above base level");
        }
    }
    wall->base_level_id = base_level_id;
    wall->level_id = base_level_id;
    wall->top_level_id = top_level_id;
    wall->base_offset_meters = base_offset_meters;
    wall->top_offset_meters = top_offset_meters;
    wall->height_mode = height_mode;
    for (const auto& opening : wall->openings) {
        auto* opening_element = find_ptr(opening.element_id);
        if (opening_element != nullptr) {
            if (auto* d = opening_element->door(); d != nullptr && d->level_locked) {
                d->level_id = base_level_id;
            } else if (auto* w = opening_element->window(); w != nullptr && w->level_locked) {
                w->level_id = base_level_id;
            }
        }
        const auto follows_level = opening_element != nullptr &&
            ((opening_element->door() != nullptr && opening_element->door()->level_locked) ||
             (opening_element->window() != nullptr && opening_element->window()->level_locked));
        if (follows_level) {
            sync_opening_level_constraint(opening.element_id);
        }
    }
    validate_wall_axis(wall->axis, wall->thickness_meters, resolved_wall_height(*wall));
    validate_wall_openings(*wall);
    mark_wall_dirty(wall_element);
    refresh_dependencies_for_wall(wall_id);
    invalidate_dependency_graph_cache();
}








const std::vector<Element>& Document::elements() const noexcept {
    return elements_;
}




std::optional<Element> Document::find(ElementId id) const {
    const auto found = std::find_if(elements_.begin(), elements_.end(), [id](const Element& element) {
        return element.id() == id;
    });

    if (found == elements_.end()) {
        return std::nullopt;
    }

    return *found;
}

void Document::rebuild_element_index() noexcept {
    element_index_map_.clear();
    element_index_map_.reserve(elements_.size());
    for (std::size_t i = 0; i < elements_.size(); ++i) {
        element_index_map_[elements_[i].id()] = i;
    }
}

void Document::index_element(ElementId id) noexcept {
    element_index_map_[id] = elements_.size() - 1;
}

const Element* Document::find_ptr(ElementId id) const noexcept {
    if (id == 0) {
        return nullptr;
    }

    const auto it = element_index_map_.find(id);
    if (it != element_index_map_.end()) {
        const auto index = it->second;
        if (index < elements_.size() && elements_[index].id() == id) {
            return &elements_[index];
        }
    }

    const auto found = std::find_if(elements_.begin(), elements_.end(), [id](const Element& element) {
        return element.id() == id;
    });

    if (found == elements_.end()) {
        return nullptr;
    }

    return &(*found);
}

Element* Document::find_ptr(ElementId id) noexcept {
    return const_cast<Element*>(std::as_const(*this).find_ptr(id));
}

void Document::restore_element(Element element) {
    if (auto* existing = find_ptr(element.id())) {
        const auto* incoming_level = element.level();
        const auto* existing_level = existing->level();
        const auto incoming_elevation = incoming_level == nullptr
            ? std::optional<double>{}
            : std::optional<double>{incoming_level->elevation_meters};
        if (incoming_elevation.has_value()) {
            ensure_level_elevation_available(*incoming_elevation, element.id());
        }
        if (existing_level != nullptr) {
            unindex_level(existing->id(), existing_level->elevation_meters);
        }
        *existing = std::move(element);
        if (incoming_elevation.has_value()) {
            index_level(existing->id(), *incoming_elevation);
        }
        invalidate_dependency_graph_cache();
        return;
    }

    if (const auto* level = element.level()) {
        ensure_level_elevation_available(level->elevation_meters);
    }
    const auto level_id = element.id();
    const auto level_elevation = element.level() == nullptr ? 0.0 : element.level()->elevation_meters;
    const auto is_level = element.level() != nullptr;
    elements_.push_back(std::move(element));
    index_element(level_id);
    if (is_level) {
        index_level(level_id, level_elevation);
    }
    invalidate_dependency_graph_cache();
}

void Document::remove_element(ElementId id) {
    if (const auto* element = find_ptr(id); element != nullptr) {
        if (const auto* level = element->level(); level != nullptr) {
            unindex_level(id, level->elevation_meters);
        }
    }
    elements_.erase(std::remove_if(elements_.begin(), elements_.end(), [id](const Element& element) {
        return element.id() == id;
    }), elements_.end());
    rebuild_element_index();
    invalidate_dependency_graph_cache();
}

ElementId Document::allocate_id() noexcept {
    return next_id_++;
}


Element& Document::require_wall(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->wall() == nullptr) {
        throw std::invalid_argument("host wall does not exist");
    }

    return *element;
}

const Element& Document::require_wall(ElementId id) const {
    const auto* element = find_ptr(id);
    if (element == nullptr || element->wall() == nullptr) {
        throw std::invalid_argument("host wall does not exist");
    }

    return *element;
}

const Element& Document::require_room(ElementId id) const {
    const auto* element = find_ptr(id);
    if (element == nullptr || element->room() == nullptr) {
        throw std::invalid_argument("room does not exist");
    }
    return *element;
}

Element& Document::require_room(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->room() == nullptr) {
        throw std::invalid_argument("room does not exist");
    }
    return *element;
}

Element& Document::require_door(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->door() == nullptr) {
        throw std::invalid_argument("door does not exist");
    }

    return *element;
}

Element& Document::require_window(ElementId id) {
    auto* element = find_ptr(id);
    if (element == nullptr || element->window() == nullptr) {
        throw std::invalid_argument("window does not exist");
    }

    return *element;
}

const Element* Document::find_host_wall_for_opening(ElementId opening_id) const noexcept {
    for (const auto& element : elements_) {
        const auto* wall = element.wall();
        if (wall == nullptr) {
            continue;
        }
        const auto found = std::find_if(wall->openings.begin(), wall->openings.end(), [opening_id](const HostedOpening& opening) {
            return opening.element_id == opening_id;
        });
        if (found != wall->openings.end()) {
            return &element;
        }
    }
    return nullptr;
}




void Document::validate_wall_axis(Line2 axis, double thickness_meters, double height_meters) const {
    if (length(axis) <= epsilon || height_meters <= 0.0 || thickness_meters <= 0.0) {
        throw std::invalid_argument("wall dimensions must be positive");
    }
}





void Document::refresh_dependencies_for_wall(ElementId wall_id) {
    // Bulk imports/templates deliberately defer global joins.  Re-running the
    // O(n²) join scan for each level-bound wall makes a 6×9 template behave
    // like O(n³) work and can stall or crash a tablet before its first frame.
    if (automatic_wall_join_enabled_) {
        auto_join_walls();
    }
    mark_rooms_dirty_for_wall(wall_id);
    if (automatic_wall_join_enabled_) {
        touch_related_rooms(wall_id);
    }
    invalidate_dependency_graph_cache();
}

void Document::add_issue(
    ValidationReport& report,
    ValidationSeverity severity,
    ValidationIssueCode code,
    ElementId element_id,
    std::string message
) const {
    report.issues.push_back(ValidationIssue{
        .severity = severity,
        .code = code,
        .element_id = element_id,
        .message = std::move(message),
    });
}

void Document::mark_wall_dirty(Element& wall) noexcept {
    auto* wall_data = wall.wall();
    if (wall_data == nullptr) {
        return;
    }

    wall_data->geometry.dirty = true;
    wall_data->layered_geometry.dirty = true;
    wall.touch();
    if (automatic_wall_join_enabled_) {
        touch_related_rooms(wall.id());
    }
}

void Document::replace_state(std::string name, std::vector<Element> elements, ElementId next_id) {
    if (name.empty()) {
        throw std::invalid_argument("document name must not be empty");
    }
    if (next_id == 0) {
        throw std::invalid_argument("next element id must be positive");
    }

    // Build the derived level index before replacing live state so malformed
    // payloads cannot leave a partially updated document behind.
    const auto rebuilt_level_index = build_level_elevation_index(elements);

    name_ = std::move(name);
    elements_ = std::move(elements);
    rebuild_element_index();
    level_ids_by_elevation_ = std::move(rebuilt_level_index);
    next_id_ = next_id;
    invalidate_dependency_graph_cache();
}



} // namespace tbe::core
