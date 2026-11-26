#include "tbe/core/IfcExchange.hpp"

#include <chrono>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>
#include <unordered_map>
#include <cmath>

namespace tbe::core {
namespace {

std::string hex_encode(std::string_view value) {
    std::ostringstream out;
    out << std::hex << std::setfill('0');
    for (const auto ch : value) {
        out << std::setw(2) << static_cast<unsigned int>(static_cast<unsigned char>(ch));
    }
    return out.str();
}


std::string guid_for(std::size_t index) {
    std::ostringstream out;
    out << "'TBE" << std::setw(20) << std::setfill('0') << index << "'";
    return out.str();
}

std::string ifc_name(const Element& element) {
    return hex_encode(element.name());
}

std::string entity_for(ElementKind kind) {
    switch (kind) {
    case ElementKind::Level: return "IFCBUILDINGSTOREY";
    case ElementKind::Wall: return "IFCWALLSTANDARDCASE";
    case ElementKind::Door: return "IFCDOOR";
    case ElementKind::Window: return "IFCWINDOW";
    case ElementKind::Room: return "IFCSPACE";
    case ElementKind::Slab: return "IFCSLAB";
    case ElementKind::Roof: return "IFCROOF";
    case ElementKind::Column: return "IFCCOLUMN";
    case ElementKind::Beam: return "IFCBEAM";
    case ElementKind::Stair: return "IFCSTAIRFLIGHT";
    case ElementKind::Proxy: return "IFCBUILDINGELEMENTPROXY";
    }
    return "IFCBUILDINGELEMENTPROXY";
}

std::string format_step_real(double val) {
    if (!std::isfinite(val)) return "0.";
    std::ostringstream ss;
    ss << std::fixed << std::setprecision(4) << val;
    std::string str = ss.str();
    if (str.find('.') != std::string::npos) {
        while (str.size() > 1 && str.back() == '0') str.pop_back();
        if (str.back() == '.') str.push_back('0');
    } else {
        str += ".0";
    }
    return str;
}

std::string format_step_string(std::string_view val) {
    std::string res;
    res.reserve(val.size() + 2);
    res.push_back('\'');
    for (char c : val) {
        if (c == '\'') res += "''";
        else if (c == '\\') res += "\\\\";
        else res.push_back(c);
    }
    res.push_back('\'');
    return res;
}

} // namespace


void export_ifc(const Document& document, const std::filesystem::path& path, IfcExchangeReport* report) {
    std::ofstream file(path, std::ios::binary);
    if (!file) throw std::runtime_error("unable to open IFC export path");

    const auto now = std::chrono::system_clock::to_time_t(std::chrono::system_clock::now());
    file << "ISO-10303-21;\nHEADER;\n"
         << "FILE_DESCRIPTION(('ViewDefinition [CoordinationView_V2.0]'),'2;1');\n"
         << "FILE_NAME('" << path.filename().string() << "'," << now
         << ",('Arvela'),('AxionSoftware-Inc'),'Arvela IFC4 exporter','Arvela','');\n"
         << "FILE_SCHEMA(('IFC4'));\nENDSEC;\nDATA;\n";

    int current_id = 1;
    auto next_id = [&current_id]() { return current_id++; };

    // Core units and project setup
    const int proj_id = next_id(); // #1
    const int units_id = next_id(); // #2
    const int ctx_id = next_id(); // #3
    const int u_len = next_id(); // #4
    const int u_area = next_id(); // #5
    const int u_vol = next_id(); // #6
    const int ax_world = next_id(); // #7
    const int pt_zero = next_id(); // #8

    file << "#" << proj_id << "=IFCPROJECT(" << guid_for(1) << ",$,'" << hex_encode(document.name())
         << "',$,$,$,$,(#" << units_id << "),#" << ctx_id << ");\n";
    file << "#" << units_id << "=IFCUNITASSIGNMENT((#" << u_len << ",#" << u_area << ",#" << u_vol << "));\n";
    file << "#" << ctx_id << "=IFCGEOMETRICREPRESENTATIONCONTEXT($,'Model',3,1.0E-05,#" << ax_world << ",$);\n";
    file << "#" << u_len << "=IFCSIUNIT(*,.LENGTHUNIT.,$,.METRE.);\n";
    file << "#" << u_area << "=IFCSIUNIT(*,.AREAUNIT.,$,.SQUARE_METRE.);\n";
    file << "#" << u_vol << "=IFCSIUNIT(*,.VOLUMEUNIT.,$,.CUBIC_METRE.);\n";
    file << "#" << ax_world << "=IFCAXIS2PLACEMENT3D(#" << pt_zero << ",$,$);\n";
    file << "#" << pt_zero << "=IFCCARTESIANPOINT((0.,0.,0.));\n";

    std::size_t ordinal = 10;

    // Spatial hierarchy: Project -> Site -> Building
    const int site_pt = next_id();
    file << "#" << site_pt << "=IFCCARTESIANPOINT((0.,0.,0.));\n";
    const int site_ax = next_id();
    file << "#" << site_ax << "=IFCAXIS2PLACEMENT3D(#" << site_pt << ",$,$);\n";
    const int site_placement = next_id();
    file << "#" << site_placement << "=IFCLOCALPLACEMENT($,#" << site_ax << ");\n";
    const int site_id = next_id();
    file << "#" << site_id << "=IFCSITE(" << guid_for(ordinal++) << ",$,'Site',$,$,#" << site_placement << ",$,$,.ELEMENT.,$,$,$,$,$);\n";
    const int rel_proj_site = next_id();
    file << "#" << rel_proj_site << "=IFCRELAGGREGATES(" << guid_for(ordinal++) << ",$,$,$,#" << proj_id << ",(#" << site_id << "));\n";

    const int bldg_pt = next_id();
    file << "#" << bldg_pt << "=IFCCARTESIANPOINT((0.,0.,0.));\n";
    const int bldg_ax = next_id();
    file << "#" << bldg_ax << "=IFCAXIS2PLACEMENT3D(#" << bldg_pt << ",$,$);\n";
    const int bldg_placement = next_id();
    file << "#" << bldg_placement << "=IFCLOCALPLACEMENT(#" << site_placement << ",#" << bldg_ax << ");\n";
    const int bldg_id = next_id();
    file << "#" << bldg_id << "=IFCBUILDING(" << guid_for(ordinal++) << ",$,'Building',$,$,#" << bldg_placement << ",$,$,.ELEMENT.,$,$,$);\n";
    const int rel_site_bldg = next_id();
    file << "#" << rel_site_bldg << "=IFCRELAGGREGATES(" << guid_for(ordinal++) << ",$,$,$,#" << site_id << ",(#" << bldg_id << "));\n";

    // Index schedules for Base Quantities (QTO)
    std::map<ElementId, WallScheduleRow> wall_schedules;
    for (const auto& row : document.generate_wall_schedule()) {
        wall_schedules[row.wall_id] = row;
    }
    std::map<ElementId, OpeningScheduleRow> opening_schedules;
    for (const auto& row : document.generate_opening_schedule()) {
        opening_schedules[row.element_id] = row;
    }
    std::map<ElementId, RoomScheduleRow> room_schedules;
    for (const auto& row : document.generate_room_schedule()) {
        room_schedules[row.room_id] = row;
    }
    std::map<ElementId, SlabScheduleRow> slab_schedules;
    for (const auto& row : document.generate_slab_schedule()) {
        slab_schedules[row.slab_id] = row;
    }

    struct LevelStoreyInfo {
        int storey_id{};
        int placement_id{};
        double elevation{};
    };
    std::map<ElementId, LevelStoreyInfo> level_storeys;
    std::vector<int> all_storey_ids;

    // Create IFCBUILDINGSTOREY for each Level
    for (const auto& element : document.elements()) {
        const auto* level = element.level();
        if (level == nullptr) continue;

        const int pt = next_id();
        file << "#" << pt << "=IFCCARTESIANPOINT((0.,0.," << format_step_real(level->elevation_meters) << "));\n";
        const int ax = next_id();
        file << "#" << ax << "=IFCAXIS2PLACEMENT3D(#" << pt << ",$,$);\n";
        const int plc = next_id();
        file << "#" << plc << "=IFCLOCALPLACEMENT(#" << bldg_placement << ",#" << ax << ");\n";
        const int storey = next_id();
        file << "#" << storey << "=IFCBUILDINGSTOREY(" << guid_for(ordinal++) << ",$,"
             << format_step_string(level->name) << ",$,$,#" << plc << ",$,$,.ELEMENT.,"
             << format_step_real(level->elevation_meters) << ");\n";

        level_storeys[element.id()] = LevelStoreyInfo{
            .storey_id = storey,
            .placement_id = plc,
            .elevation = level->elevation_meters
        };
        all_storey_ids.push_back(storey);
        if (report != nullptr) ++report->exported_elements;
    }

    // Default fallback storey if no level elements exist
    int default_storey_id = 0;
    int default_storey_plc = bldg_placement;
    if (level_storeys.empty()) {
        const int pt = next_id();
        file << "#" << pt << "=IFCCARTESIANPOINT((0.,0.,0.));\n";
        const int ax = next_id();
        file << "#" << ax << "=IFCAXIS2PLACEMENT3D(#" << pt << ",$,$);\n";
        default_storey_plc = next_id();
        file << "#" << default_storey_plc << "=IFCLOCALPLACEMENT(#" << bldg_placement << ",#" << ax << ");\n";
        default_storey_id = next_id();
        file << "#" << default_storey_id << "=IFCBUILDINGSTOREY(" << guid_for(ordinal++) << ",$,'Level 1',$,$,#"
             << default_storey_plc << ",$,$,.ELEMENT.,0.0);\n";
        all_storey_ids.push_back(default_storey_id);
    } else {
        default_storey_id = level_storeys.begin()->second.storey_id;
        default_storey_plc = level_storeys.begin()->second.placement_id;
    }

    // Link storeys to building
    if (!all_storey_ids.empty()) {
        const int rel_storeys = next_id();
        file << "#" << rel_storeys << "=IFCRELAGGREGATES(" << guid_for(ordinal++) << ",$,$,$,#" << bldg_id << ",(";
        for (std::size_t i = 0; i < all_storey_ids.size(); ++i) {
            if (i > 0) file << ',';
            file << '#' << all_storey_ids[i];
        }
        file << "));\n";
    }

    // Store element IDs contained in each storey
    std::map<int, std::vector<int>> storey_contained;

    // Export Structural Building Grid (IFCGRID and IFCGRIDAXIS)
    {
        std::vector<double> grid_x;
        std::vector<double> grid_y;
        double bounds_min_x = 1e9, bounds_max_x = -1e9;
        double bounds_min_y = 1e9, bounds_max_y = -1e9;

        for (const auto& elem : document.elements()) {
            if (const auto* w = elem.wall()) {
                bounds_min_x = std::min({bounds_min_x, w->axis.start.x, w->axis.end.x});
                bounds_max_x = std::max({bounds_max_x, w->axis.start.x, w->axis.end.x});
                bounds_min_y = std::min({bounds_min_y, w->axis.start.y, w->axis.end.y});
                bounds_max_y = std::max({bounds_max_y, w->axis.start.y, w->axis.end.y});

                const double dx = std::abs(w->axis.end.x - w->axis.start.x);
                const double dy = std::abs(w->axis.end.y - w->axis.start.y);
                if (dy >= dx) {
                    grid_x.push_back((w->axis.start.x + w->axis.end.x) * 0.5);
                } else {
                    grid_y.push_back((w->axis.start.y + w->axis.end.y) * 0.5);
                }
            }
        }

        if (grid_x.empty() && bounds_min_x < bounds_max_x) {
            grid_x.push_back(bounds_min_x);
            grid_x.push_back(bounds_max_x);
        }
        if (grid_y.empty() && bounds_min_y < bounds_max_y) {
            grid_y.push_back(bounds_min_y);
            grid_y.push_back(bounds_max_y);
        }

        auto cluster_coords = [](std::vector<double>& vals) -> std::vector<double> {
            if (vals.empty()) return {};
            std::sort(vals.begin(), vals.end());
            std::vector<double> result;
            for (double v : vals) {
                if (result.empty() || std::abs(v - result.back()) > 0.45) {
                    result.push_back(v);
                }
            }
            return result;
        };

        const auto u_clusters = cluster_coords(grid_x);
        const auto v_clusters = cluster_coords(grid_y);

        if (!u_clusters.empty() && !v_clusters.empty() && bounds_min_x < bounds_max_x && bounds_min_y < bounds_max_y) {
            const double pad = 1.8;
            const double ext_min_x = bounds_min_x - pad;
            const double ext_max_x = bounds_max_x + pad;
            const double ext_min_y = bounds_min_y - pad;
            const double ext_max_y = bounds_max_y + pad;

            std::vector<int> u_axis_ids;
            for (std::size_t i = 0; i < u_clusters.size(); ++i) {
                const double x = u_clusters[i];
                const int p1 = next_id();
                file << "#" << p1 << "=IFCCARTESIANPOINT((" << x << "," << ext_min_y << ",0.));\n";
                const int p2 = next_id();
                file << "#" << p2 << "=IFCCARTESIANPOINT((" << x << "," << ext_max_y << ",0.));\n";
                const int poly = next_id();
                file << "#" << poly << "=IFCPOLYLINE((#" << p1 << ",#" << p2 << "));\n";
                const int axis = next_id();
                file << "#" << axis << "=IFCGRIDAXIS('" << (i + 1) << "',#" << poly << ",.T.);\n";
                u_axis_ids.push_back(axis);
            }

            std::vector<int> v_axis_ids;
            for (std::size_t i = 0; i < v_clusters.size(); ++i) {
                const double y = v_clusters[i];
                const char tag = static_cast<char>('A' + std::min<std::size_t>(i, 25));
                const int p1 = next_id();
                file << "#" << p1 << "=IFCCARTESIANPOINT((" << ext_min_x << "," << y << ",0.));\n";
                const int p2 = next_id();
                file << "#" << p2 << "=IFCCARTESIANPOINT((" << ext_max_x << "," << y << ",0.));\n";
                const int poly = next_id();
                file << "#" << poly << "=IFCPOLYLINE((#" << p1 << ",#" << p2 << "));\n";
                const int axis = next_id();
                file << "#" << axis << "=IFCGRIDAXIS('" << tag << "',#" << poly << ",.T.);\n";
                v_axis_ids.push_back(axis);
            }

            const int grid_id = next_id();
            file << "#" << grid_id << "=IFCGRID(" << guid_for(ordinal++) << ",$,'Building Grid','Structural grid axes',$,#"
                 << bldg_placement << ",$,(";
            for (std::size_t i = 0; i < u_axis_ids.size(); ++i) {
                if (i > 0) file << ',';
                file << '#' << u_axis_ids[i];
            }
            file << "),(";
            for (std::size_t i = 0; i < v_axis_ids.size(); ++i) {
                if (i > 0) file << ',';
                file << '#' << v_axis_ids[i];
            }
            file << "),$);\n";

            storey_contained[default_storey_id].push_back(grid_id);
        }
    }

    // Helper to get element metadata string value safely
    const auto get_meta = [](const Element& elem, const std::string& key) -> std::optional<std::string> {
        const auto it = elem.metadata().find(key);
        if (it != elem.metadata().end() && !it->second.value.empty()) return it->second.value;
        return std::nullopt;
    };

    // Index and export materials
    std::map<ElementId, int> material_step_ids;
    std::map<std::string, int> material_name_step_ids;
    std::map<int, std::vector<int>> material_associated_elements;

    for (const auto& [mat_id, mat] : document.materials()) {
        const int step_id = next_id();
        material_step_ids[mat_id] = step_id;
        material_name_step_ids[mat.name] = step_id;
        file << "#" << step_id << "=IFCMATERIAL(" << format_step_string(mat.name) << ",$,$);\n";
    }

    for (const auto& element : document.elements()) {
        const auto mat_name = get_meta(element, "material_name").value_or(
            get_meta(element, "ifc_material").value_or("")
        );
        if (!mat_name.empty() && material_name_step_ids.find(mat_name) == material_name_step_ids.end()) {
            const int step_id = next_id();
            material_name_step_ids[mat_name] = step_id;
            file << "#" << step_id << "=IFCMATERIAL(" << format_step_string(mat_name) << ",$,$);\n";
        }
    }

    int default_mat_step = 0;
    const auto get_or_create_default_mat = [&]() -> int {
        if (default_mat_step == 0) {
            default_mat_step = next_id();
            file << "#" << default_mat_step << "=IFCMATERIAL('Standard BIM Material',$,$);\n";
        }
        return default_mat_step;
    };

    // Export non-level physical and spatial elements with Psets and Qtos
    for (const auto& element : document.elements()) {
        if (element.kind() == ElementKind::Level) continue;

        ElementId host_level_id = 0;
        Point3 placement_origin{};

        if (const auto* w = element.wall()) {
            host_level_id = w->level_id;
            placement_origin = Point3{w->axis.start.x, w->axis.start.y, 0.0};
        } else if (const auto* d = element.door()) {
            host_level_id = d->level_id;
        } else if (const auto* wn = element.window()) {
            host_level_id = wn->level_id;
        } else if (const auto* s = element.slab()) {
            host_level_id = s->level_id;
        } else if (const auto* r = element.room()) {
            host_level_id = r->level_id;
        } else if (const auto* rf = element.roof()) {
            host_level_id = rf->level_id;
        } else if (const auto* col = element.column()) {
            host_level_id = col->level_id;
        } else if (const auto* bm = element.beam()) {
            host_level_id = bm->level_id;
        } else if (const auto* st = element.stair()) {
            host_level_id = st->base_level_id;
        }

        int target_storey_id = default_storey_id;
        int target_storey_plc = default_storey_plc;
        if (const auto found = level_storeys.find(host_level_id); found != level_storeys.end()) {
            target_storey_id = found->second.storey_id;
            target_storey_plc = found->second.placement_id;
        }

        // Element placement
        const int elem_pt = next_id();
        file << "#" << elem_pt << "=IFCCARTESIANPOINT((" << format_step_real(placement_origin.x) << ","
             << format_step_real(placement_origin.y) << "," << format_step_real(placement_origin.z) << "));\n";
        const int elem_ax = next_id();
        file << "#" << elem_ax << "=IFCAXIS2PLACEMENT3D(#" << elem_pt << ",$,$);\n";
        const int elem_plc = next_id();
        file << "#" << elem_plc << "=IFCLOCALPLACEMENT(#" << target_storey_plc << ",#" << elem_ax << ");\n";

        // Element entity
        const int elem_id = next_id();
        const auto entity_name = entity_for(element.kind());
        file << '#' << elem_id << '=' << entity_name << '(' << guid_for(ordinal++)
             << ",$,#" << elem_plc << ",'" << ifc_name(element) << "',$,$,$,$,$);\n";

        storey_contained[target_storey_id].push_back(elem_id);

        // Associate material if present
        int assigned_mat_step = 0;
        const auto mat_id_str = get_meta(element, "material_id");
        if (mat_id_str.has_value()) {
            try {
                const auto parsed_mat_id = std::stoull(*mat_id_str);
                const auto it = material_step_ids.find(parsed_mat_id);
                if (it != material_step_ids.end()) assigned_mat_step = it->second;
            } catch (...) {}
        }
        if (assigned_mat_step == 0) {
            const auto mat_name = get_meta(element, "material_name").value_or(
                get_meta(element, "ifc_material").value_or("")
            );
            if (!mat_name.empty()) {
                const auto it = material_name_step_ids.find(mat_name);
                if (it != material_name_step_ids.end()) assigned_mat_step = it->second;
            }
        }
        if (assigned_mat_step == 0) {
            if (const auto* w = element.wall()) {
                const auto wt_it = document.wall_types().find(w->wall_type_id);
                if (wt_it != document.wall_types().end() && !wt_it->second.layers.empty()) {
                    const auto it = material_step_ids.find(wt_it->second.layers[0].material_id);
                    if (it != material_step_ids.end()) assigned_mat_step = it->second;
                }
            } else if (const auto* sl = element.slab()) {
                const auto as_it = document.layered_assemblies().find(sl->assembly_id);
                if (as_it != document.layered_assemblies().end() && !as_it->second.layers.empty()) {
                    const auto it = material_step_ids.find(as_it->second.layers[0].material_id);
                    if (it != material_step_ids.end()) assigned_mat_step = it->second;
                }
            } else if (const auto* col = element.column()) {
                const auto it = material_step_ids.find(col->material_id);
                if (it != material_step_ids.end()) assigned_mat_step = it->second;
            } else if (const auto* bm = element.beam()) {
                const auto it = material_step_ids.find(bm->material_id);
                if (it != material_step_ids.end()) assigned_mat_step = it->second;
            }
        }
        if (assigned_mat_step == 0) {
            if (element.kind() == ElementKind::Wall ||
                element.kind() == ElementKind::Slab ||
                element.kind() == ElementKind::Door ||
                element.kind() == ElementKind::Window ||
                element.kind() == ElementKind::Roof ||
                element.kind() == ElementKind::Column ||
                element.kind() == ElementKind::Beam ||
                element.kind() == ElementKind::Stair) {
                assigned_mat_step = get_or_create_default_mat();
            }
        }
        if (assigned_mat_step != 0) {
            material_associated_elements[assigned_mat_step].push_back(elem_id);
        }

        // --- Standard openBIM Property Sets and Quantities ---
        std::vector<int> pset_props;
        std::vector<int> qto_quantities;
        std::string pset_name;
        std::string qto_name;

        if (element.kind() == ElementKind::Wall) {
            pset_name = "Pset_WallCommon";
            qto_name = "Qto_WallBaseQuantities";

            const auto wall_it = wall_schedules.find(element.id());
            const auto fire_rating = get_meta(element, "FireRating").value_or("None");
            const auto acoustic = get_meta(element, "AcousticRating").value_or("None");
            const bool is_external = wall_it != wall_schedules.end()
                ? wall_it->second.exterior_finish_area_square_meters > 0.0
                : true;

            const int p_ref = next_id();
            file << "#" << p_ref << "=IFCPROPERTYSINGLEVALUE('Reference',$,IFCLABEL("
                 << format_step_string(wall_it != wall_schedules.end() ? wall_it->second.wall_type_name : "Wall") << "),$);\n";
            pset_props.push_back(p_ref);

            const int p_lb = next_id();
            file << "#" << p_lb << "=IFCPROPERTYSINGLEVALUE('LoadBearing',$,IFCBOOLEAN(.T.),$);\n";
            pset_props.push_back(p_lb);

            const int p_ext = next_id();
            file << "#" << p_ext << "=IFCPROPERTYSINGLEVALUE('IsExternal',$,IFCBOOLEAN("
                 << (is_external ? ".T." : ".F.") << "),$);\n";
            pset_props.push_back(p_ext);

            const int p_fire = next_id();
            file << "#" << p_fire << "=IFCPROPERTYSINGLEVALUE('FireRating',$,IFCLABEL("
                 << format_step_string(fire_rating) << "),$);\n";
            pset_props.push_back(p_fire);

            const int p_ac = next_id();
            file << "#" << p_ac << "=IFCPROPERTYSINGLEVALUE('AcousticRating',$,IFCLABEL("
                 << format_step_string(acoustic) << "),$);\n";
            pset_props.push_back(p_ac);

            if (wall_it != wall_schedules.end()) {
                const auto& w = wall_it->second;
                const int q_len = next_id();
                file << "#" << q_len << "=IFCQUANTITYLENGTH('Length',$,$," << format_step_real(w.length_meters) << ");\n";
                qto_quantities.push_back(q_len);

                const int q_w = next_id();
                file << "#" << q_w << "=IFCQUANTITYLENGTH('Width',$,$," << format_step_real(w.thickness_meters) << ");\n";
                qto_quantities.push_back(q_w);

                const int q_h = next_id();
                file << "#" << q_h << "=IFCQUANTITYLENGTH('Height',$,$," << format_step_real(w.height_meters) << ");\n";
                qto_quantities.push_back(q_h);

                const int q_gross_a = next_id();
                file << "#" << q_gross_a << "=IFCQUANTITYAREA('GrossSideArea',$,$," << format_step_real(w.gross_area_square_meters) << ");\n";
                qto_quantities.push_back(q_gross_a);

                const int q_net_a = next_id();
                file << "#" << q_net_a << "=IFCQUANTITYAREA('NetSideArea',$,$," << format_step_real(w.net_area_square_meters) << ");\n";
                qto_quantities.push_back(q_net_a);

                const int q_gross_v = next_id();
                file << "#" << q_gross_v << "=IFCQUANTITYVOLUME('GrossVolume',$,$," << format_step_real(w.gross_volume_cubic_meters) << ");\n";
                qto_quantities.push_back(q_gross_v);

                const int q_net_v = next_id();
                file << "#" << q_net_v << "=IFCQUANTITYVOLUME('NetVolume',$,$," << format_step_real(w.net_volume_cubic_meters) << ");\n";
                qto_quantities.push_back(q_net_v);
            }
        } else if (element.kind() == ElementKind::Door) {
            pset_name = "Pset_DoorCommon";
            qto_name = "Qto_DoorBaseQuantities";
            const auto fire_rating = get_meta(element, "FireRating").value_or("None");

            const int p_fire = next_id();
            file << "#" << p_fire << "=IFCPROPERTYSINGLEVALUE('FireRating',$,IFCLABEL("
                 << format_step_string(fire_rating) << "),$);\n";
            pset_props.push_back(p_fire);

            const int p_ext = next_id();
            file << "#" << p_ext << "=IFCPROPERTYSINGLEVALUE('IsExternal',$,IFCBOOLEAN(.F.),$);\n";
            pset_props.push_back(p_ext);

            const int p_handi = next_id();
            file << "#" << p_handi << "=IFCPROPERTYSINGLEVALUE('HandicapAccessible',$,IFCBOOLEAN(.T.),$);\n";
            pset_props.push_back(p_handi);

            if (const auto op_it = opening_schedules.find(element.id()); op_it != opening_schedules.end()) {
                const auto& op = op_it->second;
                const int q_w = next_id();
                file << "#" << q_w << "=IFCQUANTITYLENGTH('Width',$,$," << format_step_real(op.width_meters) << ");\n";
                qto_quantities.push_back(q_w);

                const int q_h = next_id();
                file << "#" << q_h << "=IFCQUANTITYLENGTH('Height',$,$," << format_step_real(op.height_meters) << ");\n";
                qto_quantities.push_back(q_h);

                const int q_a = next_id();
                file << "#" << q_a << "=IFCQUANTITYAREA('Area',$,$," << format_step_real(op.area_square_meters) << ");\n";
                qto_quantities.push_back(q_a);
            }
        } else if (element.kind() == ElementKind::Window) {
            pset_name = "Pset_WindowCommon";
            qto_name = "Qto_WindowBaseQuantities";

            const int p_ext = next_id();
            file << "#" << p_ext << "=IFCPROPERTYSINGLEVALUE('IsExternal',$,IFCBOOLEAN(.T.),$);\n";
            pset_props.push_back(p_ext);

            if (const auto op_it = opening_schedules.find(element.id()); op_it != opening_schedules.end()) {
                const auto& op = op_it->second;
                const int q_w = next_id();
                file << "#" << q_w << "=IFCQUANTITYLENGTH('Width',$,$," << format_step_real(op.width_meters) << ");\n";
                qto_quantities.push_back(q_w);

                const int q_h = next_id();
                file << "#" << q_h << "=IFCQUANTITYLENGTH('Height',$,$," << format_step_real(op.height_meters) << ");\n";
                qto_quantities.push_back(q_h);

                const int q_a = next_id();
                file << "#" << q_a << "=IFCQUANTITYAREA('Area',$,$," << format_step_real(op.area_square_meters) << ");\n";
                qto_quantities.push_back(q_a);
            }
        } else if (element.kind() == ElementKind::Slab) {
            pset_name = "Pset_SlabCommon";
            qto_name = "Qto_SlabBaseQuantities";

            const int p_lb = next_id();
            file << "#" << p_lb << "=IFCPROPERTYSINGLEVALUE('LoadBearing',$,IFCBOOLEAN(.T.),$);\n";
            pset_props.push_back(p_lb);

            if (const auto slab_it = slab_schedules.find(element.id()); slab_it != slab_schedules.end()) {
                const auto& sl = slab_it->second;
                const int q_w = next_id();
                file << "#" << q_w << "=IFCQUANTITYLENGTH('Width',$,$," << format_step_real(sl.thickness_meters) << ");\n";
                qto_quantities.push_back(q_w);

                const int q_a = next_id();
                file << "#" << q_a << "=IFCQUANTITYAREA('GrossArea',$,$," << format_step_real(sl.area_square_meters) << ");\n";
                qto_quantities.push_back(q_a);

                const int q_v = next_id();
                file << "#" << q_v << "=IFCQUANTITYVOLUME('GrossVolume',$,$," << format_step_real(sl.volume_cubic_meters) << ");\n";
                qto_quantities.push_back(q_v);
            }
        } else if (element.kind() == ElementKind::Room) {
            qto_name = "Qto_SpaceBaseQuantities";
            if (const auto rm_it = room_schedules.find(element.id()); rm_it != room_schedules.end()) {
                const auto& rm = rm_it->second;
                const int q_net_a = next_id();
                file << "#" << q_net_a << "=IFCQUANTITYAREA('NetFloorArea',$,$," << format_step_real(rm.interior_area_square_meters) << ");\n";
                qto_quantities.push_back(q_net_a);

                const int q_gross_a = next_id();
                file << "#" << q_gross_a << "=IFCQUANTITYAREA('GrossFloorArea',$,$," << format_step_real(rm.centerline_area_square_meters) << ");\n";
                qto_quantities.push_back(q_gross_a);

                const int q_net_p = next_id();
                file << "#" << q_net_p << "=IFCQUANTITYLENGTH('NetPerimeter',$,$," << format_step_real(rm.interior_perimeter_meters) << ");\n";
                qto_quantities.push_back(q_net_p);
            }
        }

        // Write Property Set if present
        if (!pset_props.empty()) {
            const int pset_id = next_id();
            file << "#" << pset_id << "=IFCPROPERTYSET(" << guid_for(ordinal++) << ",$,'" << pset_name << "',$,(";
            for (std::size_t i = 0; i < pset_props.size(); ++i) {
                if (i > 0) file << ',';
                file << '#' << pset_props[i];
            }
            file << "));\n";
            const int rel_pset = next_id();
            file << "#" << rel_pset << "=IFCRELDEFINESBYPROPERTIES(" << guid_for(ordinal++) << ",$,$,$,(#"
                 << elem_id << "),#" << pset_id << ");\n";
        }

        // Write Quantity Set if present
        if (!qto_quantities.empty()) {
            const int qto_id = next_id();
            file << "#" << qto_id << "=IFCELEMENTQUANTITY(" << guid_for(ordinal++) << ",$,'" << qto_name << "',$,$,(";
            for (std::size_t i = 0; i < qto_quantities.size(); ++i) {
                if (i > 0) file << ',';
                file << '#' << qto_quantities[i];
            }
            file << "));\n";
            const int rel_qto = next_id();
            file << "#" << rel_qto << "=IFCRELDEFINESBYPROPERTIES(" << guid_for(ordinal++) << ",$,$,$,(#"
                 << elem_id << "),#" << qto_id << ");\n";
        }

        if (report != nullptr) ++report->exported_elements;
    }

    // Spatial containment relations: link storeys to their contained elements
    for (const auto& [storey_id, contained_ids] : storey_contained) {
        if (contained_ids.empty()) continue;
        const int rel_contain = next_id();
        file << "#" << rel_contain << "=IFCRELCONTAINEDINSPATIALSTRUCTURE(" << guid_for(ordinal++)
             << ",$,$,$,(";
        for (std::size_t i = 0; i < contained_ids.size(); ++i) {
            if (i > 0) file << ',';
            file << '#' << contained_ids[i];
        }
        file << "),#" << storey_id << ");\n";
    }

    // Material association relations: link elements to their IFC materials
    for (const auto& [mat_step, elem_ids] : material_associated_elements) {
        if (elem_ids.empty()) continue;
        const int rel_mat = next_id();
        file << "#" << rel_mat << "=IFCRELASSOCIATESMATERIAL(" << guid_for(ordinal++)
             << ",$,$,$,(";
        for (std::size_t i = 0; i < elem_ids.size(); ++i) {
            if (i > 0) file << ',';
            file << '#' << elem_ids[i];
        }
        file << "),#" << mat_step << ");\n";
    }

    // Lossless sidecar for internal engine round-trip
    file << "/* TBE_DOCUMENT_JSON_HEX " << hex_encode(document.to_json()) << " */\n";
    file << "ENDSEC;\nEND-ISO-10303-21;\n";
    if (!file) throw std::runtime_error("IFC export failed while writing");
}


} // namespace tbe::core
