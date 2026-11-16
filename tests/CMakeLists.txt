add_executable(tbe_core_tests
    core_tests.cpp
)

target_link_libraries(tbe_core_tests PRIVATE tbe_core)

add_test(NAME tbe_core_tests COMMAND tbe_core_tests)

add_executable(tbe_plan_2d_binary_tests
    plan_2d_binary_tests.cpp
)

target_link_libraries(tbe_plan_2d_binary_tests PRIVATE tbe_core)

add_test(NAME tbe_plan_2d_binary_tests COMMAND tbe_plan_2d_binary_tests)

add_executable(tbe_api_tests
    api_tests.cpp
)

target_link_libraries(tbe_api_tests PRIVATE tbe_capi)
target_include_directories(tbe_api_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/src/core/include
    ${CMAKE_SOURCE_DIR}/src/api/src
)

add_test(NAME tbe_api_tests COMMAND tbe_api_tests)

add_executable(tbe_runtime_cache_chunking_tests
    runtime_cache_chunking_tests.cpp
)

target_link_libraries(tbe_runtime_cache_chunking_tests PRIVATE tbe_api)
target_include_directories(tbe_runtime_cache_chunking_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/src/core/include
    ${CMAKE_SOURCE_DIR}/src/api/src
)

add_test(
    NAME tbe_runtime_cache_chunking_tests
    COMMAND tbe_runtime_cache_chunking_tests
)

add_executable(tbe_ifc_fixture_tests
    ifc_fixture_tests.cpp
)

target_link_libraries(tbe_ifc_fixture_tests PRIVATE tbe_core)

add_test(
    NAME tbe_ifc_fixture_tests
    COMMAND tbe_ifc_fixture_tests
        "${CMAKE_SOURCE_DIR}/tests/fixtures/ifc/wall-with-opening-and-window.ifc"
        "${CMAKE_SOURCE_DIR}/tests/fixtures/ifc/Building-Architecture.ifc"
        "${CMAKE_SOURCE_DIR}/tests/fixtures/ifc/Building-Architecture-IFC4X3.ifc"
        "${CMAKE_SOURCE_DIR}/tests/fixtures/ifc/mapped-nested-placement.ifc"
        "${CMAKE_SOURCE_DIR}/tests/fixtures/ifc/profile-pnindex-fidelity.ifc"
)

add_test(
    NAME tbe_ifc_containment_tests
    COMMAND tbe_ifc_fixture_tests
        --allow-envelope
        "${CMAKE_SOURCE_DIR}/tests/fixtures/ifc/multi-storey-containment.ifc"
)

add_test(
    NAME tbe_ifc_standard_downloads_tests
    COMMAND tbe_ifc_fixture_tests
        --allow-envelope
        "${CMAKE_SOURCE_DIR}/sample_imports/standard_ifc/wall-extruded-solid.ifc"
        "${CMAKE_SOURCE_DIR}/sample_imports/standard_ifc/column-extruded-solid.ifc"
        "${CMAKE_SOURCE_DIR}/sample_imports/standard_ifc/slab-openings.ifc"
        "${CMAKE_SOURCE_DIR}/sample_imports/standard_ifc/Duplex_A_20110907.ifc"
        "${CMAKE_SOURCE_DIR}/sample_imports/standard_ifc/AC20-FZK-Haus.ifc"
)
