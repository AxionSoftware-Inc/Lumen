#include "tbe/core/Document.hpp"
#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"
#include "tbe/api/EngineApi.hpp"

#include <iostream>
#include <iomanip>
#include <vector>
#include <cmath>
#include <cassert>

using namespace tbe::core;

int main() {
    std::cout << "========================================================\n";
    std::cout << "      BIM-MOBILE TO'LIQ KONSTRUKSIYA LOYIHASI TESTI     \n";
    std::cout << "========================================================\n\n";

    Project project{"Full Structural Building"};
    auto& doc = project.active_document();

    // 1. Materiallar va katalog
    const auto catalog = ensure_default_project_catalog(doc);
    const auto concrete_b25 = doc.create_material(
        "Reinforced Concrete B25",
        MaterialCategory::Structural,
        2500.0,
        120.0, // $120 per m3
        {{"standard", "GOST 26633"}, {"compressive_strength", "25 MPa"}},
        "#8E9AA8"
    );

    const auto steel_s355 = doc.create_material(
        "Structural Steel S355",
        MaterialCategory::Structural,
        7850.0,
        1800.0, // $1800 per ton
        {{"standard", "EN 10025-2"}, {"yield_strength", "355 MPa"}},
        "#3B4A5A"
    );

    // 2. Sathlar (Levels): Yer osti poydevori bilan birga
    std::cout << "1. Binoning vertikal sathlari (Levels) yaratilmoqda...\n";
    const auto lvl_foundation = doc.create_level("Level -1 (Poydevor / Foundation)", -1.80, 1.80);
    const auto lvl_ground     = doc.create_level("Level 1 (1-qavat / Ground Floor)", 0.00, 3.30);
    const auto lvl_first      = doc.create_level("Level 2 (2-qavat / First Floor)",  3.30, 3.30);
    const auto lvl_roof       = doc.create_level("Level 3 (Tom sathi / Roof)",       6.60, 2.50);

    assert(lvl_foundation != 0);
    assert(lvl_ground != 0);
    assert(lvl_first != 0);
    assert(lvl_roof != 0);
    std::cout << "   [OK] 4 ta sath yaratildi: -1.80m, 0.00m, +3.30m, +6.60m\n\n";

    // 3. O'qlar to'ri (Grid system): 3 x 3 = 9 ustun nuqtasi (0m, 6m, 12m)
    std::cout << "2. Konstruksiya karkasi o'qlari (Grid: 3x3 to'r, 6m oraliq) o'rnatilmoqda...\n";
    const std::vector<double> grid_x = {0.0, 6.0, 12.0};
    const std::vector<double> grid_y = {0.0, 6.0, 12.0};

    // 4. Poydevor bashmaklari (Isolated Footings) va taglik ustunlari (Pedestals)
    std::cout << "3. Yer osti poydevor bashmaklari (-1.80m) va poydevor balkalari (Tie Beams) qo'yilmoqda...\n";
    std::vector<ElementId> footing_proxy_ids;
    std::vector<ElementId> stub_column_ids;

    for (size_t ix = 0; ix < grid_x.size(); ++ix) {
        for (size_t iy = 0; iy < grid_y.size(); ++iy) {
            const double x = grid_x[ix];
            const double y = grid_y[iy];

            // Poydevor bashmaki (Family proxy mesh: 1.8m x 1.8m x 0.6m)
            // Level elevation is -1.80m; in local coordinates, footing spans -0.60m to 0.00m
            // so its top surface sits flush at world z = -1.80m, directly under the stub column.
            MeshBuffer footing_mesh{};
            const double hx = 0.9, hy = 0.9;
            footing_mesh.vertices = {
                {x - hx, y - hy, -0.60}, {x + hx, y - hy, -0.60}, {x + hx, y + hy, -0.60}, {x - hx, y + hy, -0.60},
                {x - hx, y - hy,  0.00}, {x + hx, y - hy,  0.00}, {x + hx, y + hy,  0.00}, {x - hx, y + hy,  0.00}
            };
            footing_mesh.indices = {
                0,1,2, 0,2,3, 4,6,5, 4,7,6,
                0,4,5, 0,5,1, 1,5,6, 1,6,2,
                2,6,7, 2,7,3, 3,7,4, 3,4,0
            };
            const auto f_id = doc.create_proxy(
                "Isolated Footing " + std::to_string(ix+1) + "-" + std::string(1, 'A'+iy),
                lvl_foundation,
                {x, y},
                1.80, 1.80, 0.60,
                std::move(footing_mesh)
            );
            doc.set_element_family_reference(
                f_id,
                "builtin-foundation-isolated-footing-v1",
                "Footing · Pad Foundation",
                "1800x1800",
                "1800x1800x600",
                "structural"
            );
            footing_proxy_ids.push_back(f_id);

            // Yer ostidan 0.0m gacha ko'tariluvchi poydevor ustuni (Stub column: 0.45x0.45m, H=1.80m)
            const auto stub_id = doc.create_column(
                lvl_foundation,
                {x, y},
                0.45, 0.45, 1.80,
                concrete_b25
            );
            stub_column_ids.push_back(stub_id);
        }
    }
    assert(footing_proxy_ids.size() == 9);
    assert(stub_column_ids.size() == 9);
    std::cout << "   [OK] 9 ta poydevor bashmaki va 9 ta podkolonnik ustun o'rnatildi.\n";

    // Poydevor bog'lovchi balkalari (Tie Beams / Randel) -1.80m sathida (Bottom justification)
    std::vector<ElementId> foundation_beam_ids;
    // X bo'ylab
    for (double y : grid_y) {
        foundation_beam_ids.push_back(doc.create_beam(lvl_foundation, {0.0, y}, {6.0, y}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom));
        foundation_beam_ids.push_back(doc.create_beam(lvl_foundation, {6.0, y}, {12.0, y}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom));
    }
    // Y bo'ylab
    for (double x : grid_x) {
        foundation_beam_ids.push_back(doc.create_beam(lvl_foundation, {x, 0.0}, {x, 6.0}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom));
        foundation_beam_ids.push_back(doc.create_beam(lvl_foundation, {x, 6.0}, {x, 12.0}, 0.40, 0.60, concrete_b25, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom));
    }
    assert(foundation_beam_ids.size() == 12);
    std::cout << "   [OK] 12 ta poydevor bog'lovchi balkasi (Tie beams) o'rnatildi.\n\n";

    // 5. 1-qavat karkasi (Ground Floor: 0.00m)
    std::cout << "4. 1-qavat karkasi: pol plitasi, karkas ustunlari, asosiy rigellar o'rnatilmoqda...\n";
    // Monolit pol plitasi (Ground slab)
    const std::vector<Point2> slab_poly = {{0.0, 0.0}, {12.0, 0.0}, {12.0, 12.0}, {0.0, 12.0}};
    const auto slab_ground = doc.create_slab(lvl_ground, slab_poly, 0.20, concrete_b25);
    assert(slab_ground != 0);

    // 9 ta 1-qavat ustuni (400x400mm, H=3.30m)
    std::vector<ElementId> ground_columns;
    for (double x : grid_x) {
        for (double y : grid_y) {
            ground_columns.push_back(doc.create_column(lvl_ground, {x, y}, 0.40, 0.40, 3.30, concrete_b25));
        }
    }
    assert(ground_columns.size() == 9);

    // 12 ta qavatlararo karkas balkasi (Floor framing beams)
    std::vector<ElementId> floor1_beams;
    // Asosiy rigellar (X bo'yicha: 400x600mm)
    for (double y : grid_y) {
        floor1_beams.push_back(doc.create_beam(lvl_ground, {0.0, y}, {6.0, y}, 0.40, 0.60, concrete_b25));
        floor1_beams.push_back(doc.create_beam(lvl_ground, {6.0, y}, {12.0, y}, 0.40, 0.60, concrete_b25));
    }
    // Yordamchi balkalar (Y bo'yicha: 300x500mm)
    for (double x : grid_x) {
        floor1_beams.push_back(doc.create_beam(lvl_ground, {x, 0.0}, {x, 6.0}, 0.30, 0.50, concrete_b25));
        floor1_beams.push_back(doc.create_beam(lvl_ground, {x, 6.0}, {x, 12.0}, 0.30, 0.50, concrete_b25));
    }
    assert(floor1_beams.size() == 12);

    // Tashqi to'ldiruvchi devorlar (Infill walls) perimeter bo'ylab
    // Bu devorlar ustunlar bilan kesishadi va auto-cut bo'lishi kerak!
    std::cout << "5. Tashqi to'ldiruvchi devorlar (infill walls) qo'yilmoqda (avtomatik kesish tekshiruvi)...\n";
    const auto wall_south = doc.create_wall("Wall South", Line2{{0.0, 0.0}, {12.0, 0.0}}, 0.30, 3.30, lvl_ground);
    const auto wall_east  = doc.create_wall("Wall East",  Line2{{12.0, 0.0}, {12.0, 12.0}}, 0.30, 3.30, lvl_ground);
    const auto wall_north = doc.create_wall("Wall North", Line2{{12.0, 12.0}, {0.0, 12.0}}, 0.30, 3.30, lvl_ground);
    const auto wall_west  = doc.create_wall("Wall West",  Line2{{0.0, 12.0}, {0.0, 0.0}}, 0.30, 3.30, lvl_ground);

    // 6. 2-qavat karkasi (+3.30m)
    std::cout << "6. 2-qavat karkasi (+3.30m): oraliq plita va ustunlar o'rnatilmoqda...\n";
    const auto slab_first = doc.create_slab(lvl_first, slab_poly, 0.22, concrete_b25);
    assert(slab_first != 0);

    std::vector<ElementId> upper_columns;
    for (double x : grid_x) {
        for (double y : grid_y) {
            upper_columns.push_back(doc.create_column(lvl_first, {x, y}, 0.40, 0.40, 3.30, concrete_b25));
        }
    }
    assert(upper_columns.size() == 9);

    std::vector<ElementId> roof_beams;
    for (double y : grid_y) {
        roof_beams.push_back(doc.create_beam(lvl_first, {0.0, y}, {6.0, y}, 0.30, 0.50, concrete_b25));
        roof_beams.push_back(doc.create_beam(lvl_first, {6.0, y}, {12.0, y}, 0.30, 0.50, concrete_b25));
    }
    for (double x : grid_x) {
        roof_beams.push_back(doc.create_beam(lvl_first, {x, 0.0}, {x, 6.0}, 0.30, 0.50, concrete_b25));
        roof_beams.push_back(doc.create_beam(lvl_first, {x, 6.0}, {x, 12.0}, 0.30, 0.50, concrete_b25));
    }
    assert(roof_beams.size() == 12);

    // 7. Tom qavati (+6.60m)
    std::cout << "7. Tom yopmasi (+6.60m) o'rnatilmoqda...\n";
    const std::vector<Point2> roof_poly = {{-0.5, -0.5}, {12.5, -0.5}, {12.5, 12.5}, {-0.5, 12.5}};
    const auto roof_id = doc.create_roof(lvl_roof, roof_poly, RoofType::Flat, 0.20, concrete_b25);
    assert(roof_id != 0);

    // 8. Auto-join va munosabatlarni yangilash
    doc.auto_join_walls();
    doc.auto_join_structural_elements();
    doc.regenerate_dirty_geometry();

    // 9. Natijalar tahlili va hisob-kitoblar
    std::cout << "\n========================================================\n";
    std::cout << "          KONSTRUKTIV HISOB-KITOB NATIJALARI            \n";
    std::cout << "========================================================\n";

    // Devorlardagi avtomatik o'yiqlar (Structural Voids)
    size_t total_structural_voids = 0;
    for (auto wid : {wall_south, wall_east, wall_north, wall_west}) {
        const auto* w = doc.find_ptr(wid)->wall();
        total_structural_voids += w->openings.size();
    }
    std::cout << "• Devorlardagi avtomatik o'yiqlar (Structural Voids): " << total_structural_voids << " ta\n";

    // Beam-Column ulanishlari
    const auto& relations = doc.host_relations();
    size_t beam_col_joins = 0;
    for (const auto& rel : relations) {
        if (rel.kind == HostRelationKind::Join) beam_col_joins++;
    }
    std::cout << "• Balka-ustun topologik ulanishlari (Beam-Column Joins): " << beam_col_joins << " ta\n";
    std::cout << "• Jami strukturaviy munosabatlar (Host Relations): " << relations.size() << " ta\n";

    // Materiallar sarfi (Material Takeoff)
    const auto schedules = doc.generate_material_takeoff();
    std::cout << "\n• MATERIAL SARFI VA HAJMLAR (Material Takeoff):\n";
    double total_concrete_m3 = 0.0;
    for (const auto& item : schedules) {
        std::cout << "  - Material: " << std::left << std::setw(26) << item.material_name
                  << " Hajmi: " << std::fixed << std::setprecision(2) << std::setw(8) << item.quantity << " " << item.unit
                  << " Qiymati: $" << (item.estimated_cost.has_value() ? *item.estimated_cost : 0.0) << '\n';
        if (item.material_name.find("Concrete") != std::string::npos) {
            total_concrete_m3 += item.quantity;
        }
    }
    std::cout << "  JAMI TEMIRBETON HAJMI: " << total_concrete_m3 << " m3 (~" << (total_concrete_m3 * 2.5) << " tonna)\n";

    // 10. Loyihani saqlash va tekshirish
    const auto validation = doc.validate_document();
    std::cout << "\n• MODEL VALIDATSIYASI: ";
    if (validation.error_count() == 0) {
        std::cout << "MUVAFFAQIYATLI (Xatolar: 0 ta, Ogohlantirishlar: " << validation.warning_count() << " ta)\n";
    } else {
        std::cout << "Xatolar mavjud: " << validation.error_count() << " ta!\n";
        for (const auto& issue : validation.issues) {
            std::cout << "  [XATO/OGOHLANTIRISH] " << issue.message << '\n';
        }
    }

    // Eksport fayllar
    const std::filesystem::path out_dir = "c_basic_building_package/exports";
    std::filesystem::create_directories(out_dir);
    doc.export_mesh_obj(out_dir / "structural_building.obj");
    doc.export_floorplan_svg(out_dir / "structural_floorplan.svg");
    std::cout << "• 3D Model eksport qilindi: " << (out_dir / "structural_building.obj") << '\n';
    std::cout << "• 2D Reja eksport qilindi:  " << (out_dir / "structural_floorplan.svg") << '\n';

    std::cout << "\n========================================================\n";
    std::cout << "KONSTRUKSIYA LOYIHASI MUVAFFAQIYATLI YAKUNLANDI!\n";
    std::cout << "========================================================\n";

    return validation.error_count() == 0 ? 0 : 1;
}
