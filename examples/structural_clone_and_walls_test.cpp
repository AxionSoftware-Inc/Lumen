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
    std::cout << "=======================================================================\n";
    std::cout << "  BIM-MOBILE TO'LIQ TEST: 1) ASOSIY KONSTRUKSIYA  2) NUSXA + DEVORLAR   \n";
    std::cout << "=======================================================================\n\n";

    // =========================================================================
    // 1-QISM: ASOSIY TO'LIQ KONSTRUKSIYA LOYIHASINI QURISH
    // =========================================================================
    std::cout << ">>> 1-QISM: Birlamchi konstruksiya loyihasi qurilmoqda (Project 1)...\n";
    Project project1{"Structural Master Project"};
    auto& doc1 = project1.active_document();

    // Materiallar
    const auto catalog1 = ensure_default_project_catalog(doc1);
    const auto concrete_b25_p1 = doc1.create_material(
        "Reinforced Concrete B25",
        MaterialCategory::Structural,
        2500.0,
        120.0,
        {{"standard", "GOST 26633"}, {"compressive_strength", "25 MPa"}},
        "#8E9AA8"
    );

    // Sathlar (Levels): Poydevor (-2.00m), 1-qavat (0.00m), 2-qavat (3.30m), Tom (6.60m)
    const auto p1_lvl_found = doc1.create_level("Level -1 (Poydevor)", -2.00, 2.00);
    const auto p1_lvl_fl1   = doc1.create_level("Level 1 (1-qavat)",    0.00, 3.30);
    const auto p1_lvl_fl2   = doc1.create_level("Level 2 (2-qavat)",    3.30, 3.30);
    const auto p1_lvl_roof  = doc1.create_level("Level 3 (Tom)",        6.60, 2.50);

    const std::vector<double> grid_x = {0.0, 6.0, 12.0};
    const std::vector<double> grid_y = {0.0, 6.0, 12.0};

    // Poydevor bashmaklari va ustunlar (-2.00m)
    std::cout << " - Poydevor bashmaklari, podkolonnik ustunlar va bog'lovchi balkalar o'rnatilmoqda...\n";
    for (size_t ix = 0; ix < grid_x.size(); ++ix) {
        for (size_t iy = 0; iy < grid_y.size(); ++iy) {
            const double x = grid_x[ix];
            const double y = grid_y[iy];

            // Poydevor bashmaki
            // Level elevation is -2.00m; local Z spans from -0.60m to 0.00m flush with column base
            MeshBuffer footing_mesh{};
            const double h = 0.9;
            footing_mesh.vertices = {
                {x - h, y - h, -0.60}, {x + h, y - h, -0.60}, {x + h, y + h, -0.60}, {x - h, y + h, -0.60},
                {x - h, y - h,  0.00}, {x + h, y - h,  0.00}, {x + h, y + h,  0.00}, {x - h, y + h,  0.00}
            };
            footing_mesh.indices = {
                0,1,2, 0,2,3, 4,6,5, 4,7,6,
                0,4,5, 0,5,1, 1,5,6, 1,6,2,
                2,6,7, 2,7,3, 3,7,4, 3,4,0
            };
            const auto fid = doc1.create_proxy(
                "Footing " + std::to_string(ix+1) + "-" + std::to_string(iy+1),
                p1_lvl_found, {x, y}, 1.80, 1.80, 0.60, std::move(footing_mesh)
            );
            doc1.set_element_family_reference(
                fid, "builtin-foundation-isolated-footing-v1", "Footing", "1800x1800", "1800x1800x600", "structural"
            );

            // Podkolonnik ustun (-2.00m dan 0.00m gacha, H=2.00m)
            doc1.create_column(p1_lvl_found, {x, y}, 0.50, 0.50, 2.00, concrete_b25_p1);
        }
    }

    // Poydevor bog'lovchi balkalari (Tie Beams) - Bottom justification connects into column base
    for (double y : grid_y) {
        doc1.create_beam(p1_lvl_found, {0.0, y}, {6.0, y}, 0.40, 0.60, concrete_b25_p1, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
        doc1.create_beam(p1_lvl_found, {6.0, y}, {12.0, y}, 0.40, 0.60, concrete_b25_p1, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
    }
    for (double x : grid_x) {
        doc1.create_beam(p1_lvl_found, {x, 0.0}, {x, 6.0}, 0.40, 0.60, concrete_b25_p1, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
        doc1.create_beam(p1_lvl_found, {x, 6.0}, {x, 12.0}, 0.40, 0.60, concrete_b25_p1, 0.0, 0.0, 0.0, tbe::core::BeamVerticalJustification::Bottom);
    }

    // 1-qavat karkasi (Ustunlar 400x400, Balkalar 400x600 va 300x500, Pol plitasi)
    std::cout << " - 1-qavat karkas elementlari (ustunlar, rigellar, plita) o'rnatilmoqda...\n";
    const std::vector<Point2> slab_poly = {{0.0, 0.0}, {12.0, 0.0}, {12.0, 12.0}, {0.0, 12.0}};
    doc1.create_slab(p1_lvl_fl1, slab_poly, 0.20, concrete_b25_p1);

    for (double x : grid_x) {
        for (double y : grid_y) {
            doc1.create_column(p1_lvl_fl1, {x, y}, 0.40, 0.40, 3.30, concrete_b25_p1);
        }
    }
    for (double y : grid_y) {
        doc1.create_beam(p1_lvl_fl1, {0.0, y}, {6.0, y}, 0.40, 0.60, concrete_b25_p1);
        doc1.create_beam(p1_lvl_fl1, {6.0, y}, {12.0, y}, 0.40, 0.60, concrete_b25_p1);
    }
    for (double x : grid_x) {
        doc1.create_beam(p1_lvl_fl1, {x, 0.0}, {x, 6.0}, 0.30, 0.50, concrete_b25_p1);
        doc1.create_beam(p1_lvl_fl1, {x, 6.0}, {x, 12.0}, 0.30, 0.50, concrete_b25_p1);
    }

    // 2-qavat karkasi
    std::cout << " - 2-qavat karkas elementlari o'rnatilmoqda...\n";
    doc1.create_slab(p1_lvl_fl2, slab_poly, 0.22, concrete_b25_p1);
    for (double x : grid_x) {
        for (double y : grid_y) {
            doc1.create_column(p1_lvl_fl2, {x, y}, 0.40, 0.40, 3.30, concrete_b25_p1);
        }
    }
    for (double y : grid_y) {
        doc1.create_beam(p1_lvl_fl2, {0.0, y}, {6.0, y}, 0.30, 0.50, concrete_b25_p1);
        doc1.create_beam(p1_lvl_fl2, {6.0, y}, {12.0, y}, 0.30, 0.50, concrete_b25_p1);
    }
    for (double x : grid_x) {
        doc1.create_beam(p1_lvl_fl2, {x, 0.0}, {x, 6.0}, 0.30, 0.50, concrete_b25_p1);
        doc1.create_beam(p1_lvl_fl2, {x, 6.0}, {x, 12.0}, 0.30, 0.50, concrete_b25_p1);
    }

    // Tom yopmasi
    const std::vector<Point2> roof_poly = {{-0.5, -0.5}, {12.5, -0.5}, {12.5, 12.5}, {-0.5, 12.5}};
    doc1.create_roof(p1_lvl_roof, roof_poly, RoofType::Flat, 0.20, concrete_b25_p1);

    // Auto join va recomputing
    doc1.auto_join_walls();
    doc1.auto_join_structural_elements();
    doc1.regenerate_dirty_geometry();

    // 1-loyiha tekshiruvi
    const auto val1 = doc1.validate_document();
    std::cout << "   [OK] 1-loyiha qurildi va tekshirildi: Xatolar: " << val1.error_count() 
              << ", Elementlar soni: " << doc1.elements().size() << "\n";
    assert(val1.error_count() == 0);

    // Balka coping cutback tekshiruvi:
    bool beam_has_cutback = false;
    for (const auto& elem : doc1.elements()) {
        if (const auto* bm = elem.beam()) {
            if (bm->start_cutback_meters > 0.0 || bm->end_cutback_meters > 0.0) {
                beam_has_cutback = true;
                break;
            }
        }
    }
    std::cout << "   [OK] Balka-ustun avtomatik coping cutback ishlashi: " 
              << (beam_has_cutback ? "TASDIQLANDI (Balkalar ustunga tegib qirqilgan)" : "OGOHLANTIRISH") << "\n\n";
    assert(beam_has_cutback);


    // =========================================================================
    // 2-QISM: SHU LOYIHANI NUSXALASH (CLONE / COPY VIA JSON PERSISTENCE)
    // =========================================================================
    std::cout << ">>> 2-QISM: 1-loyihani 2-loyihaga to'liq nusxalash (Document clone)...\n";
    const std::string doc1_json = doc1.to_json();
    auto doc2 = Document::from_json(doc1_json);
    doc2.rename("Structural Building + Architecture Walls (Copy)");

    std::cout << "   [OK] Loyiha 2 muvaffaqiyatli klonlandi! Elementlar soni: " 
              << doc2.elements().size() << "\n";
    assert(doc2.elements().size() == doc1.elements().size());

    // =========================================================================
    // 3-QISM: 2-LOYIHADA USTIGA DEVORLAR QURISH VA INTERACTION TESTI
    // =========================================================================
    std::cout << "\n>>> 3-QISM: 2-loyihada ustun va balkalar ustiga devorlar qurish...\n";
    
    // Sath ID larini aniqlash
    ElementId p2_lvl_fl1 = 0;
    ElementId p2_lvl_fl2 = 0;
    for (const auto& elem : doc2.elements()) {
        if (const auto* lvl = elem.level()) {
            if (std::abs(lvl->elevation_meters - 0.00) < 0.01) p2_lvl_fl1 = elem.id();
            if (std::abs(lvl->elevation_meters - 3.30) < 0.01) p2_lvl_fl2 = elem.id();
        }
    }
    assert(p2_lvl_fl1 != 0);
    assert(p2_lvl_fl2 != 0);

    // G'isht materiali yaratish
    const auto brick_mat = doc2.create_material(
        "Ceramic Brickwork 250mm",
        MaterialCategory::Generic,
        1800.0,
        95.0,
        {{"type", "burnt_clay_brick"}},
        "#C86446"
    );

    // 1-qavat: Tashqi perimetr to'ldiruvchi devorlari (tashqi karkas ustunlarini kesib o'tadi)
    std::cout << " - 1-qavat tashqi devorlari (12x12m perimetr, qalinligi 0.30m) qurilmoqda...\n";
    const auto w1_south = doc2.create_wall("Ground South Wall", Line2{{0.0, 0.0}, {12.0, 0.0}}, 0.30, 3.30, p2_lvl_fl1);
    const auto w1_east  = doc2.create_wall("Ground East Wall",  Line2{{12.0, 0.0}, {12.0, 12.0}}, 0.30, 3.30, p2_lvl_fl1);
    const auto w1_north = doc2.create_wall("Ground North Wall", Line2{{12.0, 12.0}, {0.0, 12.0}}, 0.30, 3.30, p2_lvl_fl1);
    const auto w1_west  = doc2.create_wall("Ground West Wall",  Line2{{0.0, 12.0}, {0.0, 0.0}}, 0.30, 3.30, p2_lvl_fl1);

    // 1-qavat: Ichki bo'luvchi devor (markaziy o'q Y=6m bo'ylab x=0 dan x=12 gacha, markazdagi ustun orqali o'tadi)
    std::cout << " - 1-qavat ichki bo'luvchi devor (Y=6m o'qda markaziy ustunni kesib o'tadi)...\n";
    const auto w1_inner = doc2.create_wall("Ground Inner Wall", Line2{{0.0, 6.0}, {12.0, 6.0}}, 0.20, 3.30, p2_lvl_fl1);

    // 2-qavat: Tashqi devorlar
    std::cout << " - 2-qavat devorlari qurilmoqda...\n";
    const auto w2_south = doc2.create_wall("Upper South Wall", Line2{{0.0, 0.0}, {12.0, 0.0}}, 0.30, 3.30, p2_lvl_fl2);
    const auto w2_east  = doc2.create_wall("Upper East Wall",  Line2{{12.0, 0.0}, {12.0, 12.0}}, 0.30, 3.30, p2_lvl_fl2);
    const auto w2_north = doc2.create_wall("Upper North Wall", Line2{{12.0, 12.0}, {0.0, 12.0}}, 0.30, 3.30, p2_lvl_fl2);
    const auto w2_west  = doc2.create_wall("Upper West Wall",  Line2{{0.0, 12.0}, {0.0, 0.0}}, 0.30, 3.30, p2_lvl_fl2);

    // Devorlarga eshik va deraza qo'yish (Host Opening testi)
    std::cout << " - Devorlarga eshik va deraza teshiklari (Openings) o'rnatilmoqda...\n";
    doc2.create_door("Entry Door", w1_south, 3.0, 1.00, 2.10);
    doc2.create_window("Facade Window", w1_south, 8.5, 1.50, 1.50, 0.9);
    doc2.create_door("Interior Door", w1_inner, 3.0, 0.90, 2.10);

    // =========================================================================
    // 4-QISM: AVTOMATIK TUTASHUV VA KESISH (JOIN & CUT) TEKSHIRUVI
    // =========================================================================
    std::cout << "\n>>> 4-QISM: Avtomatik tutashuv (Auto Wall-Join) va Kesish (Auto Structural Cut) bajarilmoqda...\n";
    doc2.auto_join_walls();
    doc2.auto_join_structural_elements();
    doc2.regenerate_dirty_geometry();

    // Devorlar tutashuvi (Wall Joins) tekshiruvi:
    size_t total_wall_joins = 0;
    for (const auto& elem : doc2.elements()) {
        if (const auto* w = elem.wall()) {
            total_wall_joins += w->joins.size();
        }
    }
    std::cout << " • Devorlar orasidagi L/T tutashuvlar soni (Wall Joins): " << total_wall_joins << " ta\n";
    assert(total_wall_joins > 0);

    // Devorlardagi ustun o'yiqlari (Structural Cut Voids) tekshiruvi:
    size_t total_structural_cuts = 0;
    for (const auto& elem : doc2.elements()) {
        if (const auto* w = elem.wall()) {
            for (const auto& op : w->openings) {
                if (op.kind == OpeningKind::StructuralVoid) {
                    total_structural_cuts++;
                }
            }
        }
    }
    std::cout << " • Ustunlar devorni kesib kirgan joylardagi avtomatik o'yiqlar (Structural Voids): " 
              << total_structural_cuts << " ta\n";
    assert(total_structural_cuts > 0);

    // Strukturaviy munosabatlar (Host Relations) tekshiruvi:
    const auto& relations2 = doc2.host_relations();
    size_t cut_relations = 0;
    size_t join_relations = 0;
    for (const auto& r : relations2) {
        if (r.kind == HostRelationKind::Cut) cut_relations++;
        if (r.kind == HostRelationKind::Join) join_relations++;
    }
    std::cout << " • HostRelationKind::Cut (Devor - Ustun kesishuvlari): " << cut_relations << " ta\n";
    std::cout << " • HostRelationKind::Join (Balka - Ustun ulanishlari): " << join_relations << " ta\n";
    assert(cut_relations > 0);
    assert(join_relations > 0);

    // Model validatsiyasi (Xatolar yo'qligi)
    const auto val2 = doc2.validate_document();
    std::cout << "\n• 2-LOYIHA (KONSTRUKSIYA + DEVORLAR) VALIDATSIYASI: ";
    if (val2.error_count() == 0) {
        std::cout << "MUVAFFAQIYATLI (Xatolar: 0 ta, Ogohlantirishlar: " << val2.warning_count() << " ta)\n";
    } else {
        std::cout << "XATOLIKLAR MAVJUD: " << val2.error_count() << " ta!\n";
        for (const auto& issue : val2.issues) {
            std::cout << "   - " << issue.message << '\n';
        }
    }
    assert(val2.error_count() == 0);

    // Eksport
    std::cout << "\n• 2-loyiha 3D va 2D fayllarga eksport qilinmoqda...\n";
    const std::filesystem::path out_dir = "c_basic_building_package/exports";
    doc2.export_mesh_obj(out_dir / "structural_plus_walls_building.obj");
    doc2.export_floorplan_svg(out_dir / "structural_plus_walls_floorplan.svg");
    std::cout << "  - 3D Model: " << (out_dir / "structural_plus_walls_building.obj") << "\n";
    std::cout << "  - 2D Plan:  " << (out_dir / "structural_plus_walls_floorplan.svg") << "\n";

    std::cout << "\n=======================================================================\n";
    std::cout << "   XULOSA: HAMMA NARSA (NUSXALASH, DEVORLAR, JOIN, CUT) TO'G'RI ISHLADI! \n";
    std::cout << "=======================================================================\n";

    return 0;
}
