#include "TemplateRegistry.hpp"
#include "EngineApiTemplatesCommon.hpp"

#include <cassert>
#include <stdexcept>
#include <string>

namespace tbe::api {

// ===========================================================================
// TemplateRegistry::Builder
// ===========================================================================

TemplateRegistry::Builder& TemplateRegistry::Builder::add(TemplateDescriptor descriptor) {
#ifndef NDEBUG
    for (const auto& existing : descriptors_) {
        assert(existing.kind != descriptor.kind &&
               "TemplateRegistry: duplicate kind key — each template must have a unique kind");
    }
#endif
    descriptors_.push_back(std::move(descriptor));
    return *this;
}

TemplateRegistry TemplateRegistry::Builder::build() {
    return TemplateRegistry{std::move(descriptors_)};
}

// ===========================================================================
// TemplateRegistry
// ===========================================================================

TemplateRegistry::TemplateRegistry(std::vector<TemplateDescriptor> descriptors)
    : ordered_{std::move(descriptors)}
{
    index_.reserve(ordered_.size());
    for (const auto& desc : ordered_) {
        index_.emplace(desc.kind, &desc);
    }
}

bool TemplateRegistry::has(int kind) const noexcept {
    return index_.count(kind) > 0;
}

const TemplateDescriptor* TemplateRegistry::descriptor(int kind) const noexcept {
    const auto it = index_.find(kind);
    return it != index_.end() ? it->second : nullptr;
}

tbe::core::Project TemplateRegistry::instantiate(int kind) const {
    const auto* desc = descriptor(kind);
    if (desc == nullptr) {
        throw std::invalid_argument(
            "TemplateRegistry: unknown template kind " + std::to_string(kind));
    }
    return desc->factory(kind);
}

// ---------------------------------------------------------------------------
// Singleton
// ---------------------------------------------------------------------------

const TemplateRegistry& TemplateRegistry::global() {
    // Built once on first call; thread-safe by C++11 static init rules.
    static const TemplateRegistry instance = build_default_template_registry();
    return instance;
}

// ===========================================================================
// build_default_template_registry()
//
// THIS is the one place that grows when a new template is added.
// Steps to add a new template:
//   1. Write the factory function (e.g. in a new EngineApiTemplates*.cpp).
//   2. Forward-declare it in the anonymous namespace below.
//   3. Add one Builder::add() call with a unique `kind` integer.
//   4. Done — EngineApi.cpp picks it up automatically via the registry.
// ===========================================================================

// Forward declarations of all factory functions.
// Keep these grouped by TemplateGroup for readability.
// Each function lives in its own EngineApiTemplates*.cpp compilation unit.
namespace {

// ---- Residential -----------------------------------------------------------
// kind 1 is handled by the parametric residential factory (see below).
Project fwd_professional_house(int /*kind*/) {
    return make_professional_house_template();
}

// ---- Structural ------------------------------------------------------------
Project fwd_structural_frame_bare(int /*kind*/) {
    return make_structural_building_template(/*with_infill_walls=*/false);
}

Project fwd_structural_frame_infill(int /*kind*/) {
    return make_structural_building_template(/*with_infill_walls=*/true);
}

// ---- Showcase / large-scale ------------------------------------------------
// kinds 0, 1, 2, 4, 7, 8 are all handled by make_showcase_template(kind)
// which internally dispatches on the parametric value.  The registry still
// registers each kind explicitly so the UI can enumerate and name them, but
// the same underlying factory handles the family.
Project fwd_showcase(int kind) {
    return make_showcase_template_impl(kind);
}

// ---- Residential (parametric) ----------------------------------------------
// make_residential_template(buildings, stories) is parametric and cannot map
// 1-to-1 to a single kind integer.  It is therefore kept as a separate API
// method (create_residential_template) rather than a registry entry.
// If you need fixed-preset residential entries, add them here with preset args:
//
// Project fwd_residential_3s(int) { return make_residential_template(1, 3); }

} // anonymous namespace

TemplateRegistry build_default_template_registry() {
    return TemplateRegistry::Builder{}
        // ---- Showcase family (kind 0–2, 4, 7, 8) ---------------------------
        // kind 0: Modern Glass Courtyard House (1 building, 3 storeys, glass/site)
        .add({0, "Modern Glass Courtyard House",
              "Single courtyard villa with glazed facades and site landscaping.",
              TemplateGroup::Showcase, fwd_showcase})
        // kind 1: 9-Storey Residential Tower (1 building, 9 storeys)
        .add({1, "9-Storey Residential Tower",
              "Single high-rise residential tower with full structural frame.",
              TemplateGroup::Showcase, fwd_showcase})
        // kind 2: Residential Campus (6 buildings, 9 storeys)
        .add({2, "Residential Campus",
              "Campus of 6 residential towers for large-scene performance testing.",
              TemplateGroup::Showcase, fwd_showcase})
        // kind 3: Professional Courtyard Villa (fully furnished, 2 storeys)
        .add({3, "Modern Courtyard Villa · 2 Storey",
              "Fully furnished two-storey villa with courtyard, site and furnishings.",
              TemplateGroup::Residential, fwd_professional_house})
        // kind 4: Residential Town (12 buildings, 9 storeys)
        .add({4, "Residential Town",
              "12-building residential town for urban-scale streaming tests.",
              TemplateGroup::Showcase, fwd_showcase})
        // kind 5: Structural Concrete Frame (bare)
        .add({5, "Structural Concrete Frame",
              "Three-storey reinforced concrete frame with isolated footings and tie beams.",
              TemplateGroup::Structural, fwd_structural_frame_bare})
        // kind 6: Structural Concrete Frame + Infill Walls
        .add({6, "Structural Concrete Frame + Infill Walls",
              "Same frame as kind 5 with full brick/block infill wall panels.",
              TemplateGroup::Structural, fwd_structural_frame_infill})
        // kind 7: Megatown stress test (100 buildings, 9 storeys)
        .add({7, "Megatown Stress Test",
              "100-building district for memory and streaming stress testing.",
              TemplateGroup::Showcase, fwd_showcase})
        // kind 8: Megacity stress test (100 buildings, 90 storeys)
        .add({8, "Megacity Stress Test",
              "100-building × 90-storey city for peak-load engine benchmarks.",
              TemplateGroup::Showcase, fwd_showcase})
        .build();
}

} // namespace tbe::api
