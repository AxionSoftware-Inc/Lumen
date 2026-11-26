#include "tbe/core/IfcExchange.hpp"
#include "IfcImportPipelineV2Geometry.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <limits>
#include <map>
#include <optional>
#include <set>
#include <sstream>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace tbe::core {
namespace {


void set_metadata(Element& element, std::string key, std::string value, MetadataValueKind kind = MetadataValueKind::Text) {
    if (value.empty()) return;
    element.metadata()[std::move(key)] = MetadataValue{.kind = kind, .value = std::move(value)};
}

bool metadata_true(const Element& element, std::string_view key) {
    const auto found = element.metadata().find(std::string(key));
    if (found == element.metadata().end()) return false;
    auto value = found->second.value;
    std::transform(value.begin(), value.end(), value.begin(), [](unsigned char ch) { return static_cast<char>(std::tolower(ch)); });
    return value == "true" || value == "1" || value == "yes";
}

void mark_source_identity(Element& element, const StepEntity& source, bool exact_geometry, std::string stage, int mapping_source_step_id = 0) {
    set_metadata(element, "ifc_guid", source_guid(source));
    set_metadata(element, "ifc_entity", source.type);
    set_metadata(element, "ifc_step_id", std::to_string(source.id), MetadataValueKind::Number);
    if (source.arguments.size() > 2) set_metadata(element, "ifc_source_name", step_string(source.arguments[2]));
    if (source.arguments.size() > 4) set_metadata(element, "ifc_source_object_type", step_string(source.arguments[4]));
    if (source.arguments.size() > 5) {
        if (const auto placement = step_reference(source.arguments[5]); placement.has_value()) set_metadata(element, "ifc_placement_step_id", std::to_string(*placement), MetadataValueKind::Number);
    }
    if (source.arguments.size() > 6) {
        if (const auto representation = step_reference(source.arguments[6]); representation.has_value()) set_metadata(element, "ifc_representation_step_id", std::to_string(*representation), MetadataValueKind::Number);
    }
    if (mapping_source_step_id != 0) set_metadata(element, "ifc_mapping_source_step_id", std::to_string(mapping_source_step_id), MetadataValueKind::Number);
    set_metadata(element, "ifc_exact_geometry", exact_geometry ? "true" : "false", MetadataValueKind::Boolean);
    set_metadata(element, "ifc_geometry_stage", std::move(stage));
}

ElementId element_level_id(const Element& element) {
    switch (element.kind()) {
    case ElementKind::Wall: return element.wall()->level_id;
    case ElementKind::Door: return element.door()->level_id;
    case ElementKind::Window: return element.window()->level_id;
    case ElementKind::Slab: return element.slab()->level_id;
    case ElementKind::Roof: return element.roof()->level_id;
    case ElementKind::Column: return element.column()->level_id;
    case ElementKind::Beam: return element.beam()->level_id;
    case ElementKind::Stair: return element.stair()->base_level_id;
    case ElementKind::Proxy: return element.proxy()->level_id;
    case ElementKind::Level:
    case ElementKind::Room: return 0;
    }
    return 0;
}

double level_elevation(const Document& document, ElementId level_id) {
    const auto* level = document.find_ptr(level_id);
    return level != nullptr && level->level() != nullptr ? level->level()->elevation_meters : 0.0;
}

MeshBuffer relative_to_level(MeshBuffer mesh, double elevation) {
    for (auto& p : mesh.vertices) p.z -= elevation;
    return mesh;
}

bool assign_mesh(Document& document, Element& element, const StepEntity& source, RecoveredMesh recovered) {
    if (recovered.mesh.vertices.empty() || recovered.mesh.indices.empty()) return false;
    auto mesh = relative_to_level(std::move(recovered.mesh), level_elevation(document, element_level_id(element)));
    switch (element.kind()) {
    case ElementKind::Wall: element.wall()->geometry.mesh = std::move(mesh); element.wall()->geometry.dirty = false; break;
    case ElementKind::Door: element.door()->mesh = std::move(mesh); break;
    case ElementKind::Window: element.window()->mesh = std::move(mesh); break;
    case ElementKind::Slab: element.slab()->mesh = std::move(mesh); element.slab()->generated_geometry_dirty = false; break;
    case ElementKind::Roof: element.roof()->mesh = std::move(mesh); element.roof()->generated_geometry_dirty = false; break;
    case ElementKind::Column: element.column()->mesh = std::move(mesh); element.column()->generated_geometry_dirty = false; break;
    case ElementKind::Beam: element.beam()->mesh = std::move(mesh); element.beam()->generated_geometry_dirty = false; break;
    case ElementKind::Stair: element.stair()->mesh = std::move(mesh); element.stair()->generated_geometry_dirty = false; break;
    case ElementKind::Proxy: element.proxy()->mesh = std::move(mesh); break;
    case ElementKind::Level:
    case ElementKind::Room: return false;
    }
    mark_source_identity(element, source, recovered.exact, recovered.stage, recovered.mapping_source_step_id);
    return true;
}

bool is_physical_product(const StepEntity& entity, const EntityIndex& entities) {
    if (entity.type.rfind("IFC", 0) != 0 || entity.type.rfind("IFCREL", 0) == 0 || entity.arguments.size() < 6) return false;
    if (entity.type == "IFCANNOTATION" || entity.type == "IFCOPENINGELEMENT" || entity.type == "IFCVOIDINGFEATURE" || entity.type == "IFCBUILDINGSTOREY" || entity.type == "IFCBUILDING" || entity.type == "IFCSITE" || entity.type == "IFCPROJECT") return false;
    if (entity.type.find("TYPE") != std::string::npos) return false;
    if (entity.type.find("MATERIAL") != std::string::npos) return false;
    if (entity.type.find("PROPERTY") != std::string::npos) return false;
    if (entity.type.find("QUANTITY") != std::string::npos) return false;
    if (entity.type.find("STYLE") != std::string::npos) return false;
    if (entity.type.find("CONTEXT") != std::string::npos) return false;

    if (entity.arguments.size() > 6) {
        const auto shape_id = step_reference(entity.arguments[6]);
        if (shape_id.has_value()) {
            const auto shape = entities.find(*shape_id);
            if (shape != entities.end() && (shape->second.type == "IFCPRODUCTDEFINITIONSHAPE" || shape->second.type == "IFCSHAPEREPRESENTATION" || shape->second.type == "IFCPRODUCTREPRESENTATION")) {
                return true;
            }
        }
    }
    const auto placement_id = step_reference(entity.arguments[5]);
    if (placement_id.has_value()) return true;
    return false;
}

GuidIndex build_guid_index(const Document& document) {
    GuidIndex result;
    for (const auto& element : document.elements()) {
        const auto found = element.metadata().find("ifc_guid");
        if (found != element.metadata().end() && !found->second.value.empty()) result.emplace(found->second.value, element.id());
    }
    return result;
}

LevelIndex build_level_index(const Document& document) {
    LevelIndex result;
    for (const auto& element : document.elements()) {
        if (const auto* level = element.level(); level != nullptr) result.emplace_back(element.id(), level->elevation_meters);
    }
    std::sort(result.begin(), result.end(), [](const auto& a, const auto& b) { return a.second < b.second; });
    return result;
}

ElementId nearest_level(const LevelIndex& levels, double elevation) {
    if (levels.empty()) return 0;
    auto best = levels.front();
    auto distance = std::abs(best.second - elevation);
    for (const auto& current : levels) {
        const auto current_distance = std::abs(current.second - elevation);
        if (current_distance < distance) { best = current; distance = current_distance; }
    }
    return best.first;
}

std::unordered_map<int, int> build_spatial_parent_index(const std::vector<StepEntity>& parsed) {
    std::unordered_map<int, int> parent;
    for (const auto& relation : parsed) {
        if (relation.type == "IFCRELCONTAINEDINSPATIALSTRUCTURE" && relation.arguments.size() > 5) {
            const auto parent_ref = step_reference(relation.arguments[5]);
            if (!parent_ref.has_value()) continue;
            for (const auto child : references_in(relation.arguments[4])) parent[child] = *parent_ref;
        } else if ((relation.type == "IFCRELAGGREGATES" || relation.type == "IFCRELDECOMPOSES" || relation.type == "IFCRELNESTS") && relation.arguments.size() > 5) {
            const auto parent_ref = step_reference(relation.arguments[4]);
            if (!parent_ref.has_value()) continue;
            for (const auto child : references_in(relation.arguments[5])) parent.emplace(child, *parent_ref);
        }
    }
    return parent;
}

std::optional<int> storey_for_product(int product_id, const EntityIndex& entities, const std::unordered_map<int, int>& parents) {
    auto current = product_id;
    std::unordered_set<int> visited;
    for (std::size_t depth = 0; depth < 64 && visited.insert(current).second; ++depth) {
        const auto entity = entities.find(current);
        if (entity != entities.end() && (entity->second.type == "IFCBUILDINGSTOREY" || entity->second.type == "IFCLEVEL")) return current;
        const auto parent = parents.find(current);
        if (parent == parents.end()) break;
        current = parent->second;
    }
    return std::nullopt;
}

std::unordered_map<int, ElementId> map_storeys_to_levels(const std::vector<StepEntity>& parsed, const EntityIndex& entities, Document& document, PlacementCache& placement_cache, double unit_scale) {
    std::unordered_map<int, ElementId> result;
    auto levels = build_level_index(document);
    if (levels.empty()) {
        const auto id = document.create_level("Level 1", 0.0, 3.0);
        levels.emplace_back(id, 0.0);
    }
    for (const auto& entity : parsed) {
        if (entity.type != "IFCBUILDINGSTOREY" && entity.type != "IFCLEVEL") continue;
        double elevation = 0.0;
        bool placement_known = false;
        if (entity.arguments.size() > 5) {
            if (const auto placement_id = step_reference(entity.arguments[5]); placement_id.has_value()) {
                std::unordered_set<int> guard;
                const auto placement = placement_transform(*placement_id, entities, placement_cache, guard);
                elevation = placement.origin.z * unit_scale;
                placement_known = true;
            }
        }
        if (!placement_known) {
            for (auto it = entity.arguments.rbegin(); it != entity.arguments.rend(); ++it) {
                if (const auto value = step_number(*it); value.has_value()) { elevation = *value * unit_scale; break; }
            }
        }
        const auto level_id = nearest_level(levels, elevation);
        if (level_id != 0) {
            result[entity.id] = level_id;
            if (auto* level = document.find_ptr(level_id); level != nullptr) {
                const auto key = "ifc_storey_step_ids";
                const auto existing = level->metadata().find(key);
                auto value = existing == level->metadata().end() ? std::string{} : existing->second.value;
                if (!value.empty()) value += ",";
                value += std::to_string(entity.id);
                set_metadata(*level, key, value);
                const auto guid = source_guid(entity);
                if (!guid.empty()) set_metadata(*level, "ifc_storey_guid_" + std::to_string(entity.id), guid);
            }
        }
    }
    return result;
}

void add_issue(IfcExchangeReport* report, const StepEntity& source, std::string stage, std::string message) {
    if (report == nullptr) return;
    report->issues.push_back(IfcImportIssue{
        .step_id = source.id,
        .global_id = source_guid(source),
        .entity_type = source.type,
        .stage = std::move(stage),
        .message = std::move(message),
    });
}

std::string entity_display_name(int id, const EntityIndex& entities, std::unordered_set<int>& guard) {
    if (!guard.insert(id).second) return {};
    const auto found = entities.find(id);
    if (found == entities.end()) { guard.erase(id); return {}; }
    const auto& entity = found->second;
    std::vector<std::string> names;
    if (entity.type == "IFCMATERIAL" && !entity.arguments.empty()) {
        const auto name = step_string(entity.arguments[0]);
        if (!name.empty()) names.push_back(name);
    } else if (entity.type == "IFCCLASSIFICATIONREFERENCE") {
        for (std::size_t i = 0; i < std::min<std::size_t>(3, entity.arguments.size()); ++i) {
            const auto value = step_string(entity.arguments[i]);
            if (!value.empty()) names.push_back(value);
        }
    } else {
        for (const auto& arg : entity.arguments) {
            for (const auto child : references_in(arg)) {
                const auto value = entity_display_name(child, entities, guard);
                if (!value.empty() && std::find(names.begin(), names.end(), value) == names.end()) names.push_back(value);
            }
        }
        if (names.empty()) {
            for (const auto& arg : entity.arguments) {
                const auto value = step_string(arg);
                if (!value.empty()) { names.push_back(value); break; }
            }
        }
    }
    guard.erase(id);
    std::string joined;
    for (const auto& name : names) {
        if (!joined.empty()) joined += " | ";
        joined += name;
        if (joined.size() > 512) break;
    }
    return joined;
}

std::size_t attach_metadata_relations(Document& document, const std::vector<StepEntity>& parsed, const EntityIndex& entities, const GuidIndex& guid_index) {
    std::unordered_map<int, std::vector<std::pair<std::string, std::string>>> property_sets;
    std::unordered_map<int, std::vector<std::pair<std::string, std::string>>> quantity_sets;

    for (const auto& set : parsed) {
        if (set.type == "IFCPROPERTYSET" && set.arguments.size() > 4) {
            const auto set_name = metadata_key_part(step_string(set.arguments[2]));
            auto& values = property_sets[set.id];
            for (const auto property_id : references_in(set.arguments[4])) {
                const auto property = entities.find(property_id);
                if (property == entities.end() || property->second.arguments.empty()) continue;
                const auto& item = property->second;
                if (item.type == "IFCPROPERTYSINGLEVALUE" && item.arguments.size() > 2) {
                    const auto name = metadata_key_part(step_string(item.arguments[0]));
                    const auto value = untyped_value(item.arguments[2]);
                    if (!value.empty()) values.emplace_back("ifc_pset." + set_name + "." + name, value);
                }
            }
        } else if (set.type == "IFCELEMENTQUANTITY" && set.arguments.size() > 5) {
            const auto set_name = metadata_key_part(step_string(set.arguments[2]));
            auto& values = quantity_sets[set.id];
            for (const auto quantity_id : references_in(set.arguments[5])) {
                const auto quantity = entities.find(quantity_id);
                if (quantity == entities.end() || quantity->second.arguments.size() <= 3) continue;
                if (quantity->second.type.rfind("IFCQUANTITY", 0) != 0) continue;
                const auto name = metadata_key_part(step_string(quantity->second.arguments[0]));
                const auto value = untyped_value(quantity->second.arguments[3]);
                if (!value.empty()) values.emplace_back("ifc_qto." + set_name + "." + name, value);
            }
        }
    }

    std::size_t imported = 0;
    const auto element_for_source_id = [&](int source_id) -> Element* {
        const auto source = entities.find(source_id);
        if (source == entities.end()) return nullptr;
        const auto guid = source_guid(source->second);
        if (guid.empty()) return nullptr;
        const auto target = guid_index.find(guid);
        return target == guid_index.end() ? nullptr : document.find_ptr(target->second);
    };

    for (const auto& relation : parsed) {
        if (relation.type == "IFCRELDEFINESBYPROPERTIES" && relation.arguments.size() > 5) {
            const auto definition = step_reference(relation.arguments[5]);
            if (!definition.has_value()) continue;
            const auto pset = property_sets.find(*definition);
            const auto qto = quantity_sets.find(*definition);
            if (pset == property_sets.end() && qto == quantity_sets.end()) continue;
            for (const auto object_id : references_in(relation.arguments[4])) {
                auto* element = element_for_source_id(object_id);
                if (element == nullptr) continue;
                if (pset != property_sets.end()) for (const auto& [key, value] : pset->second) { set_metadata(*element, key, value); ++imported; }
                if (qto != quantity_sets.end()) for (const auto& [key, value] : qto->second) { set_metadata(*element, key, value, MetadataValueKind::Number); ++imported; }
            }
        } else if (relation.type == "IFCRELASSOCIATESMATERIAL" && relation.arguments.size() > 5) {
            const auto material = step_reference(relation.arguments[5]);
            if (!material.has_value()) continue;
            std::unordered_set<int> guard;
            const auto value = entity_display_name(*material, entities, guard);
            if (value.empty()) continue;

            ElementId mat_id = 0;
            std::string mat_color = "#B0B7C3";
            for (const auto& [mid, mdef] : document.materials()) {
                if (mdef.name == value) {
                    mat_id = mid;
                    mat_color = mdef.display_color;
                    break;
                }
            }
            if (mat_id == 0) {
                std::string lower_val = value;
                std::transform(lower_val.begin(), lower_val.end(), lower_val.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
                MaterialCategory cat = MaterialCategory::Generic;
                mat_color = "#B0B7C3";
                if (lower_val.find("concrete") != std::string::npos || lower_val.find("beton") != std::string::npos) {
                    cat = MaterialCategory::Structural;
                    mat_color = "#B0BEC5";
                } else if (lower_val.find("brick") != std::string::npos || lower_val.find("gisht") != std::string::npos || lower_val.find("masonry") != std::string::npos) {
                    cat = MaterialCategory::Structural;
                    mat_color = "#B94A3E";
                } else if (lower_val.find("glass") != std::string::npos || lower_val.find("shisha") != std::string::npos || lower_val.find("glaz") != std::string::npos) {
                    cat = MaterialCategory::Glass;
                    mat_color = "#78BCE8";
                } else if (lower_val.find("wood") != std::string::npos || lower_val.find("timber") != std::string::npos || lower_val.find("yogoch") != std::string::npos || lower_val.find("oak") != std::string::npos) {
                    cat = MaterialCategory::Structural;
                    mat_color = "#C8965E";
                } else if (lower_val.find("metal") != std::string::npos || lower_val.find("steel") != std::string::npos || lower_val.find("iron") != std::string::npos || lower_val.find("polat") != std::string::npos) {
                    cat = MaterialCategory::Structural;
                    mat_color = "#90A4AE";
                } else if (lower_val.find("plaster") != std::string::npos || lower_val.find("suvoq") != std::string::npos || lower_val.find("gypsum") != std::string::npos || lower_val.find("gips") != std::string::npos) {
                    cat = MaterialCategory::Finish;
                    mat_color = "#E2E8F0";
                } else if (lower_val.find("paint") != std::string::npos || lower_val.find("boyoq") != std::string::npos) {
                    cat = MaterialCategory::Finish;
                    mat_color = "#F1F5F9";
                } else if (lower_val.find("insulation") != std::string::npos || lower_val.find("minvata") != std::string::npos || lower_val.find("xps") != std::string::npos) {
                    cat = MaterialCategory::Insulation;
                    mat_color = "#FFD54F";
                }
                mat_id = document.create_material(value, cat, std::nullopt, std::nullopt, {}, mat_color);
            }

            for (const auto object_id : references_in(relation.arguments[4])) {
                if (auto* element = element_for_source_id(object_id); element != nullptr) {
                    set_metadata(*element, "ifc_material", value);
                    if (element->metadata().find("material_name") == element->metadata().end() ||
                        element->metadata().at("material_name").value.empty()) {
                        set_metadata(*element, "material_name", value);
                    }
                    if (element->metadata().find("material_id") == element->metadata().end() ||
                        element->metadata().at("material_id").value.empty()) {
                        set_metadata(*element, "material_id", std::to_string(mat_id));
                    }
                    if (element->metadata().find("material_color") == element->metadata().end() ||
                        element->metadata().at("material_color").value.empty()) {
                        set_metadata(*element, "material_color", mat_color);
                    }
                    ++imported;
                }
            }
        } else if (relation.type == "IFCRELASSOCIATESCLASSIFICATION" && relation.arguments.size() > 5) {
            const auto classification = step_reference(relation.arguments[5]);
            if (!classification.has_value()) continue;
            std::unordered_set<int> guard;
            const auto value = entity_display_name(*classification, entities, guard);
            if (value.empty()) continue;
            for (const auto object_id : references_in(relation.arguments[4])) {
                if (auto* element = element_for_source_id(object_id); element != nullptr) { set_metadata(*element, "ifc_classification", value); ++imported; }
            }
        } else if (relation.type == "IFCRELVOIDSELEMENT" && relation.arguments.size() > 5) {
            const auto host = step_reference(relation.arguments[4]);
            const auto opening = step_reference(relation.arguments[5]);
            if (!host.has_value() || !opening.has_value()) continue;
            if (auto* element = element_for_source_id(*host); element != nullptr) {
                set_metadata(*element, "ifc_void_opening_step_" + std::to_string(*opening), std::to_string(*opening), MetadataValueKind::Number);
                const auto opening_entity = entities.find(*opening);
                if (opening_entity != entities.end()) set_metadata(*element, "ifc_void_opening_guid_" + std::to_string(*opening), source_guid(opening_entity->second));
                ++imported;
            }
        } else if (relation.type == "IFCRELFILLSELEMENT" && relation.arguments.size() > 5) {
            const auto opening = step_reference(relation.arguments[4]);
            const auto fill = step_reference(relation.arguments[5]);
            if (!opening.has_value() || !fill.has_value()) continue;
            if (auto* element = element_for_source_id(*fill); element != nullptr) {
                set_metadata(*element, "ifc_fills_opening_step_id", std::to_string(*opening), MetadataValueKind::Number);
                for (const auto& void_relation : parsed) {
                    if (void_relation.type != "IFCRELVOIDSELEMENT" || void_relation.arguments.size() <= 5) continue;
                    const auto related_opening = step_reference(void_relation.arguments[5]);
                    if (!related_opening.has_value() || *related_opening != *opening) continue;
                    const auto host = step_reference(void_relation.arguments[4]);
                    if (!host.has_value()) continue;
                    const auto host_entity = entities.find(*host);
                    if (host_entity != entities.end()) {
                        set_metadata(*element, "ifc_host_step_id", std::to_string(*host), MetadataValueKind::Number);
                        set_metadata(*element, "ifc_host_guid", source_guid(host_entity->second));
                    }
                    break;
                }
                ++imported;
            }
        }
    }
    return imported;
}

} // namespace

Document import_ifc(
    const std::filesystem::path& path,
    std::string document_name,
    IfcExchangeReport* report
) {
    // The legacy reader remains the semantic layer. This production stage is
    // intentionally monotonic: exact geometry already produced by the legacy
    // reader is never replaced by an approximate fallback.
    auto document = import_ifc_legacy(path, std::move(document_name), report);

    std::ifstream file(path, std::ios::binary);
    if (!file) throw std::runtime_error("unable to reopen IFC import path");
    std::ostringstream buffer;
    buffer << file.rdbuf();
    const auto contents = buffer.str();
    if (contents.find("/* TBE_DOCUMENT_JSON_HEX ") != std::string::npos) return document;

    const auto parsed = parse_step_entities(contents);
    EntityIndex entities;
    entities.reserve(parsed.size());
    for (const auto& entity : parsed) entities.emplace(entity.id, entity);

    const auto unit_scale = length_scale(parsed);
    PlacementCache placement_cache;
    placement_cache.reserve(parsed.size() / 8 + 16);
    MappingCache mapping_cache;
    mapping_cache.reserve(parsed.size() / 16 + 16);
    auto guid_index = build_guid_index(document);
    const auto spatial_parents = build_spatial_parent_index(parsed);
    const auto storey_levels = map_storeys_to_levels(parsed, entities, document, placement_cache, unit_scale);
    auto levels = build_level_index(document);

    std::unordered_set<std::string> source_guids;
    std::size_t source_products = 0;
    std::size_t native_semantic = 0;
    std::size_t exact_mesh = 0;
    std::size_t recovered_existing = 0;
    std::size_t recovered_proxies = 0;
    std::size_t approximate = 0;
    std::size_t failed = 0;
    std::size_t source_without_guid = 0;
    std::size_t duplicate_guid = 0;
    std::size_t exact_preserved = 0;

    for (const auto& source : parsed) {
        if (source.type == "IFCSPACE") {
            const auto guid = source_guid(source);
            if (!guid.empty() && guid_index.find(guid) != guid_index.end()) continue;

            std::string space_name = source.arguments.size() > 2 ? step_string(source.arguments[2]) : "";
            if (space_name.empty() && source.arguments.size() > 7) {
                space_name = step_string(source.arguments[7]);
            }
            if (space_name.empty()) space_name = "Room " + std::to_string(source.id);

            ElementId space_level{};
            if (const auto storey = storey_for_product(source.id, entities, spatial_parents); storey.has_value()) {
                const auto mapped = storey_levels.find(*storey);
                if (mapped != storey_levels.end()) space_level = mapped->second;
            }
            if (space_level == 0 && !levels.empty()) {
                space_level = levels.front().first;
            }
            if (space_level == 0) {
                space_level = document.create_level("Level 1", 0.0, 3.0);
                levels = build_level_index(document);
            }

            auto recovered = product_recovered_mesh(source, entities, unit_scale, placement_cache, mapping_cache);
            std::vector<Point2> polygon;
            if (!recovered.mesh.vertices.empty()) {
                const auto bounds = mesh_bounds(recovered.mesh);
                if (bounds.valid && (bounds.maximum.x - bounds.minimum.x) > 0.1 && (bounds.maximum.y - bounds.minimum.y) > 0.1) {
                    polygon = {
                        {bounds.minimum.x, bounds.minimum.y},
                        {bounds.maximum.x, bounds.minimum.y},
                        {bounds.maximum.x, bounds.maximum.y},
                        {bounds.minimum.x, bounds.maximum.y},
                    };
                }
            }
            if (polygon.size() < 3) {
                Transform3 space_trans{};
                if (source.arguments.size() > 5) {
                    if (const auto p_id = step_reference(source.arguments[5]); p_id.has_value()) {
                        std::unordered_set<int> guard;
                        space_trans = placement_transform(*p_id, entities, placement_cache, guard);
                    }
                }
                const double cx = space_trans.origin.x * unit_scale;
                const double cy = space_trans.origin.y * unit_scale;
                polygon = {
                    {cx - 2.5, cy - 2.5},
                    {cx + 2.5, cy - 2.5},
                    {cx + 2.5, cy + 2.5},
                    {cx - 2.5, cy + 2.5},
                };
            }

            const auto room_id = document.create_room(space_name, space_level, polygon);
            if (auto* created = document.find_ptr(room_id); created != nullptr) {
                mark_source_identity(*created, source, recovered.exact, "ifc-space", 0);
                created->metadata()["room_name"] = MetadataValue{.kind = MetadataValueKind::Text, .value = space_name};
                created->metadata()["room_number"] = MetadataValue{.kind = MetadataValueKind::Text, .value = std::to_string(source.id)};
                if (!guid.empty()) guid_index[guid] = room_id;
            }
            continue;
        }

        if (!is_physical_product(source, entities)) continue;
        ++source_products;
        const auto guid = source_guid(source);
        if (guid.empty()) ++source_without_guid;
        else if (!source_guids.insert(guid).second) ++duplicate_guid;

        Element* existing = nullptr;
        if (!guid.empty()) {
            const auto found = guid_index.find(guid);
            if (found != guid_index.end()) existing = document.find_ptr(found->second);
        }

        // Critical invariant: a later recovery stage must never downgrade a
        // placement-correct exact mesh that the semantic importer already got
        // right. The previous pipeline violated this for IfcMappedItem and was
        // able to scatter furniture/windows back to map-source coordinates.
        if (existing != nullptr && metadata_true(*existing, "ifc_exact_geometry")) {
            ++native_semantic;
            ++exact_mesh;
            ++exact_preserved;
            const auto current_stage = existing->metadata().find("ifc_geometry_stage");
            mark_source_identity(
                *existing,
                source,
                true,
                current_stage == existing->metadata().end() ? "legacy-exact-preserved" : current_stage->second.value);
            continue;
        }

        auto recovered = product_recovered_mesh(source, entities, unit_scale, placement_cache, mapping_cache);
        bool has_mesh = !recovered.mesh.vertices.empty() && !recovered.mesh.indices.empty();

        if (existing != nullptr) {
            ++native_semantic;
            if (has_mesh && assign_mesh(document, *existing, source, recovered)) {
                ++recovered_existing;
                if (recovered.exact) ++exact_mesh; else ++approximate;
            } else {
                mark_source_identity(*existing, source, false, "native-semantic-no-source-mesh");
                ++approximate;
                add_issue(report, source, "geometry-recovery", "Semantic element preserved, but no supported source mesh representation was recovered.");
            }
            continue;
        }

        if (!has_mesh) {
            Transform3 fallback_trans;
            if (source.arguments.size() > 5) {
                if (const auto p_id = step_reference(source.arguments[5]); p_id.has_value()) {
                    std::unordered_set<int> local_guard;
                    fallback_trans = placement_transform(*p_id, entities, placement_cache, local_guard);
                }
            }
            double env_w = 0.5, env_d = 0.5, env_h = 1.0;
            if (source.type.find("WALL") != std::string::npos) { env_w = 3.0; env_d = 0.2; env_h = 2.8; }
            else if (source.type.find("DOOR") != std::string::npos) { env_w = 0.9; env_d = 0.1; env_h = 2.1; }
            else if (source.type.find("WINDOW") != std::string::npos) { env_w = 1.2; env_d = 0.1; env_h = 1.2; }
            else if (source.type.find("COLUMN") != std::string::npos) { env_w = 0.4; env_d = 0.4; env_h = 3.0; }
            else if (source.type.find("BEAM") != std::string::npos) { env_w = 3.0; env_d = 0.3; env_h = 0.4; }
            else if (source.type.find("SLAB") != std::string::npos) { env_w = 3.0; env_d = 3.0; env_h = 0.2; }
            else if (source.type.find("ROOF") != std::string::npos) { env_w = 4.0; env_d = 4.0; env_h = 0.3; }
            else if (source.type.find("STAIR") != std::string::npos) { env_w = 1.0; env_d = 2.5; env_h = 2.8; }
            else if (source.type.find("FURNITURE") != std::string::npos || source.type.find("FURNISHING") != std::string::npos) { env_w = 1.0; env_d = 0.8; env_h = 0.8; }
            else if (source.type.find("RAILING") != std::string::npos) { env_w = 2.0; env_d = 0.1; env_h = 1.0; }
            else if (source.type.find("FLOW") != std::string::npos || source.type.find("DISTRIBUTION") != std::string::npos) { env_w = 0.5; env_d = 0.5; env_h = 0.5; }

            append_box({-env_w * 0.5, -env_d * 0.5, 0.0}, {env_w * 0.5, env_d * 0.5, env_h}, fallback_trans, unit_scale, recovered.mesh);
            recovered.exact = false;
            recovered.stage = "envelope-fallback";
            has_mesh = !recovered.mesh.vertices.empty();
        }

        auto bounds = mesh_bounds(recovered.mesh);
        if (!bounds.valid) {
            append_box({-0.25, -0.25, 0.0}, {0.25, 0.25, 1.0}, Transform3{}, unit_scale, recovered.mesh);
            bounds = mesh_bounds(recovered.mesh);
        }

        ElementId level_id{};
        if (const auto storey = storey_for_product(source.id, entities, spatial_parents); storey.has_value()) {
            const auto mapped = storey_levels.find(*storey);
            if (mapped != storey_levels.end()) level_id = mapped->second;
        }
        if (level_id == 0) level_id = nearest_level(levels, bounds.minimum.z);
        if (level_id == 0) {
            level_id = document.create_level("Level 1", 0.0, 3.0);
            levels = build_level_index(document);
        }
        const auto elevation = level_elevation(document, level_id);
        const auto width = std::max(0.01, bounds.maximum.x - bounds.minimum.x);
        const auto depth = std::max(0.01, bounds.maximum.y - bounds.minimum.y);
        const auto height = std::max(0.01, bounds.maximum.z - bounds.minimum.z);
        const auto center = Point2{(bounds.minimum.x + bounds.maximum.x) * 0.5, (bounds.minimum.y + bounds.maximum.y) * 0.5};
        const auto id = document.create_proxy(
            product_name(source), level_id, center, width, depth, height,
            relative_to_level(std::move(recovered.mesh), elevation));
        if (auto* created = document.find_ptr(id); created != nullptr) {
            mark_source_identity(*created, source, recovered.exact, recovered.stage, recovered.mapping_source_step_id);
            if (const auto storey = storey_for_product(source.id, entities, spatial_parents); storey.has_value()) {
                set_metadata(*created, "ifc_storey_step_id", std::to_string(*storey), MetadataValueKind::Number);
            }
            if (!guid.empty()) guid_index[guid] = id;
        }
        ++recovered_proxies;
        if (recovered.exact) ++exact_mesh; else ++approximate;
    }

    bool has_walls = false;
    bool has_rooms = false;
    for (const auto& el : document.elements()) {
        if (el.kind() == ElementKind::Wall) has_walls = true;
        if (el.kind() == ElementKind::Room) has_rooms = true;
    }
    if (has_walls && !has_rooms) {
        document.detect_rooms();
    }

    const auto imported_metadata = attach_metadata_relations(document, parsed, entities, guid_index);

    if (report != nullptr) {
        report->imported_elements = document.elements().size();
        report->source_physical_products = source_products;
        report->native_semantic_products = native_semantic;
        report->exact_mesh_products = exact_mesh;
        report->recovered_proxy_products = recovered_proxies;
        report->approximate_products = approximate;
        report->failed_geometry_products = failed;
        report->source_products_without_guid = source_without_guid;
        report->duplicate_source_identity_products = duplicate_guid;
        report->silent_dropped_products = 0;
        report->imported_property_values = imported_metadata;
        report->warnings.push_back(
            "IFC production coverage: source=" + std::to_string(source_products) +
            ", native=" + std::to_string(native_semantic) +
            ", exact=" + std::to_string(exact_mesh) +
            ", proxy=" + std::to_string(recovered_proxies) +
            ", approximate=" + std::to_string(approximate) +
            ", failed=" + std::to_string(failed) +
            ", exact_preserved=" + std::to_string(exact_preserved) +
            ", silent_dropped=0.");
        report->warnings.push_back(
            "IFC placement contract: recursive IfcLocalPlacement + Axis2Placement, mapped source/target transforms, spatial-storey containment and level-relative meshes are applied exactly once.");
        if (recovered_existing != 0 || recovered_proxies != 0) {
            report->warnings.push_back(
                "IFC source recovery restored geometry for " + std::to_string(recovered_existing) +
                " semantic elements and " + std::to_string(recovered_proxies) + " additional physical products.");
        }
    }
    return document;
}

} // namespace tbe::core
