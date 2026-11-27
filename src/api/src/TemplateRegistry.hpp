#pragma once

// TemplateRegistry — immutable lookup table for engine project templates.
//
// Design rules (from the 0.3.2 architecture charter):
//   - Immutable after composition (populated once at program start).
//   - Rejects duplicate canonical keys (asserted in debug).
//   - O(1) lookup via integer kind key.
//   - Does not construct any Project/Document internally — the factory is
//     called only when the caller explicitly requests instantiation.
//   - Adding a new template = adding one TemplateDescriptor entry in
//     TemplateRegistry.cpp.  No other file needs to change.
//
// Consumers (EngineApi.cpp) call:
//   registry.instantiate(kind)   -> tbe::core::Project
//   registry.has(kind)           -> bool
//   registry.descriptor(kind)    -> const TemplateDescriptor*

#include "tbe/core/Project.hpp"

#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace tbe::api {

// ---------------------------------------------------------------------------
// TemplateGroup — broad category used by the UI picker (non-exhaustive).
// ---------------------------------------------------------------------------
enum class TemplateGroup {
    Residential,   // houses, apartments, residential towers
    Structural,    // concrete/steel structural frames
    Showcase,      // large-scale demos: campuses, towns, stress-test cities
};

// ---------------------------------------------------------------------------
// TemplateDescriptor — read-only metadata about one registered template.
// ---------------------------------------------------------------------------
struct TemplateDescriptor {
    int         kind;           // unique integer key (stable; used in C API)
    std::string display_name;   // shown in the template picker UI
    std::string description;    // one-line description for tooltip / help text
    TemplateGroup group;

    // Factory: called on demand; must be pure (no global side-effects).
    // Receives the original kind so a single function can handle a family.
    std::function<tbe::core::Project(int kind)> factory;
};

// ---------------------------------------------------------------------------
// TemplateRegistry — composition-time registry; immutable after build().
// ---------------------------------------------------------------------------
class TemplateRegistry {
public:
    // -----------------------------------------------------------------------
    // Builder — used only during application start-up.
    // -----------------------------------------------------------------------
    class Builder {
    public:
        // Register a descriptor.  Duplicate kind values are silently
        // overwritten in release; in debug an assertion fires so integration
        // tests catch accidental duplicates early.
        Builder& add(TemplateDescriptor descriptor);

        // Consume the builder and produce an immutable registry.
        TemplateRegistry build();

    private:
        std::vector<TemplateDescriptor> descriptors_;
    };

    // -----------------------------------------------------------------------
    // Query API — all O(1).
    // -----------------------------------------------------------------------
    [[nodiscard]] bool has(int kind) const noexcept;

    // Returns nullptr when kind is not registered.
    [[nodiscard]] const TemplateDescriptor* descriptor(int kind) const noexcept;

    // All descriptors in registration order (for picker list-building).
    [[nodiscard]] const std::vector<TemplateDescriptor>& all() const noexcept { return ordered_; }

    // -----------------------------------------------------------------------
    // Instantiation.
    // -----------------------------------------------------------------------
    // Throws std::invalid_argument when kind is not registered.
    // Forwards any exception thrown by the factory unchanged.
    [[nodiscard]] tbe::core::Project instantiate(int kind) const;

    // -----------------------------------------------------------------------
    // Singleton access — populated once by build_default_template_registry().
    // -----------------------------------------------------------------------
    static const TemplateRegistry& global();

private:
    explicit TemplateRegistry(std::vector<TemplateDescriptor> descriptors);

    std::vector<TemplateDescriptor>              ordered_;
    std::unordered_map<int, const TemplateDescriptor*> index_;

    friend class Builder;
    friend TemplateRegistry build_default_template_registry();
};

// ---------------------------------------------------------------------------
// Factory — called once during static initialisation or the first API call.
// Defined in TemplateRegistry.cpp alongside all descriptor registrations.
// ---------------------------------------------------------------------------
TemplateRegistry build_default_template_registry();

} // namespace tbe::api
