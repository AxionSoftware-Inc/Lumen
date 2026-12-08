# Arvela BIM Connector for SketchUp

SketchUp 2021+ Ruby extension for Arvela BIM TBEB model exchange. It exports visible faces, groups, and component instances as triangulated BIM geometry. It imports TBEB v1/v2 elements and symbol instances as editable SketchUp groups. Matching imported groups are updated by element ID. Imported Revit metadata is retained so the identifier survives a SketchUp round trip.

## Install

1. Run `powershell -ExecutionPolicy Bypass -File build.ps1` in this folder.
2. In SketchUp, open **Extensions → Extension Manager → Install Extension** and choose `ArvelaBIM_Connector.rbz`.
3. Restart SketchUp if the **Arvela BIM** menu does not appear immediately.

## Commands

- **Export TBEB**: save the current model as `.tbe.bin`.
- **Import TBEB**: read `.tbe.bin` or gzip compressed TBEB into groups. Import is one undoable SketchUp operation.
- **Send to tablet**: send a gzip compressed TBEB model to the Arvela mobile app over Wi-Fi.
- **Receive from tablet**: request the delta or full TBEB project and merge it into imported groups.

The computer and tablet must share a network. Enter the tablet IP and port (default `48888`). Enter the Wi-Fi connection token shown on the mobile app start screen when prompted. The token is not saved.

## Geometry and data behavior

SketchUp geometry is exported in metres and imported back in inches using the shared TBEB v2 format. Nested component and group transforms are applied during export. Meshes are grouped by top-level entity; loose faces are separate elements. Element kind is inferred from the entity or tag name (wall, floor, door, and so on), with generic geometry otherwise.

Imported Revit geometry remains SketchUp mesh groups. SketchUp cannot recreate native Revit walls or families; the Revit connector applies its own native import logic when it receives the returned TBEB data. The extension exchanges geometry and metadata, not SketchUp scene styles, annotations, dynamic component formulas, or Revit family definitions.

SketchUp's Ruby API is required to exercise model and UI commands. The binary encoder and decoder can be tested with a standalone Ruby interpreter.
