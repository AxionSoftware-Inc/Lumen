import 'dart:math' as math;

import '../../domain/document/family_document.dart';
import '../../domain/parameters/family_parameter_resolver.dart';

enum FamilyPlanDetailLevel {
  coarse,
  fine,
}

/// Compact, renderer-independent plan representation for a family instance.
///
/// A project instance keeps this small SVG-like symbol next to its family
/// reference. The 3D feature graph is intentionally not part of it, so a floor
/// plan can draw a family without decoding or projecting its mesh.
abstract final class FamilyPlanSymbolGenerator {
  static String svgFor(
    FamilyDocument family,
    FamilyTypeDefinition type, {
    double rotationRadians = 0.0,
    FamilyPlanDetailLevel detailLevel = FamilyPlanDetailLevel.fine,
  }) {
    final resolver = FamilyParameterResolver(family, type);
    final width = _lengthValue(family, resolver, 'width', fallback: 1.0);
    final depth = _lengthValue(family, resolver, 'depth', fallback: width);
    return svgForDimensions(
      width: width,
      depth: depth,
      name: '${family.name} ${type.name}',
      category: family.category,
      rotationRadians: rotationRadians,
      detailLevel: detailLevel,
    );
  }

  static String svgForDimensions({
    required double width,
    required double depth,
    required String name,
    required FamilyCategory category,
    double rotationRadians = 0.0,
    FamilyPlanDetailLevel detailLevel = FamilyPlanDetailLevel.fine,
  }) {
    final halfWidth = width * 0.5;
    final halfDepth = depth * 0.5;
    final key = '${name.toLowerCase()} ${category.name.toLowerCase()}';
    final isRound = key.contains('round') ||
        key.contains('circular') ||
        key.contains('dumaloq') ||
        key.contains('downlight');

    final paths = <String>[];

    // =========================================================================
    // 0. WALL SWEEP (Rotated rectangular strip)
    // =========================================================================
    if (category == FamilyCategory.wallSweep) {
      paths.add(
        _rotatedRectanglePath(
          -halfWidth,
          -halfDepth,
          halfWidth,
          halfDepth,
          rotationRadians,
        ),
      );
    }
    // =========================================================================
    // 1. DOORS (Single, Double, Flush, Glazed)
    // =========================================================================
    else if (category == FamilyCategory.door || key.contains('door') || key.contains('eshik')) {
      final isDouble = key.contains('double') || width >= 1.35;
      final jambW = math.min(0.06, width * 0.06);
      final jambD = math.min(0.20, depth > 0 ? depth : 0.18);
      final halfJambD = jambD * 0.5;

      // Left and right frame jambs embedded in wall opening
      paths.add(_rectanglePath(-halfWidth, -halfJambD, -halfWidth + jambW, halfJambD));
      paths.add(_rectanglePath(halfWidth - jambW, -halfJambD, halfWidth, halfJambD));

      if (isDouble) {
        // Paired double door leaves opening 90 degrees outward
        final leafW = (width - jambW * 2.0) * 0.5;
        const leafThick = 0.045;
        final hingeY = -halfJambD;

        // Left leaf & swing arc
        paths.add(_rectanglePath(-halfWidth + jambW, hingeY, -halfWidth + jambW + leafThick, hingeY + leafW));
        paths.add(_arcPath(-halfWidth + jambW, hingeY, leafW, 0.0, math.pi / 2, segments: 14));

        // Right leaf & swing arc
        paths.add(_rectanglePath(halfWidth - jambW - leafThick, hingeY, halfWidth - jambW, hingeY + leafW));
        paths.add(_arcPath(halfWidth - jambW, hingeY, leafW, math.pi, -math.pi / 2, segments: 14));

        if (detailLevel == FamilyPlanDetailLevel.fine && key.contains('glaz')) {
          // Glass panel inserts
          paths.add('M ${_number(-halfWidth + jambW + leafThick * 0.5)} ${_number(hingeY + leafW * 0.15)} '
              'L ${_number(-halfWidth + jambW + leafThick * 0.5)} ${_number(hingeY + leafW * 0.85)}');
          paths.add('M ${_number(halfWidth - jambW - leafThick * 0.5)} ${_number(hingeY + leafW * 0.15)} '
              'L ${_number(halfWidth - jambW - leafThick * 0.5)} ${_number(hingeY + leafW * 0.85)}');
        }
      } else {
        // Single flush door leaf opening 90 degrees
        final leafW = width - jambW * 2.0;
        const leafThick = 0.045;
        final hingeY = -halfJambD;

        // Leaf panel rectangle
        paths.add(_rectanglePath(-halfWidth + jambW, hingeY, -halfWidth + jambW + leafThick, hingeY + leafW));

        // 90 degree architectural quarter-arc swing
        paths.add(_arcPath(-halfWidth + jambW, hingeY, leafW, 0.0, math.pi / 2, segments: 16));

        if (detailLevel == FamilyPlanDetailLevel.fine) {
          // Lever handle at latch edge
          final handleY = hingeY + leafW - 0.08;
          paths.add(_rectanglePath(-halfWidth + jambW + leafThick, handleY, -halfWidth + jambW + leafThick + 0.07, handleY + 0.02));
        }
      }
    }
    // =========================================================================
    // 2. WINDOWS (Single Casement, Wide Picture, Ribbon)
    // =========================================================================
    else if (category == FamilyCategory.window || key.contains('window') || key.contains('oyna') || key.contains('deraza')) {
      final frameD = math.min(0.18, depth > 0 ? depth : 0.18);
      final halfFrameD = frameD * 0.5;

      // Outer window box frame
      paths.add(_rectanglePath(-halfWidth, -halfFrameD, halfWidth, halfFrameD));

      // Exterior sill / otliv
      paths.add(_rectanglePath(-halfWidth - 0.03, halfFrameD, halfWidth + 0.03, halfFrameD + 0.045));

      // Interior stool / podokonnik
      paths.add(_rectanglePath(-halfWidth - 0.02, -halfFrameD - 0.035, halfWidth + 0.02, -halfFrameD));

      // Dual glazing glass lines
      paths.add('M ${_number(-halfWidth + 0.04)} ${_number(-0.015)} L ${_number(halfWidth - 0.04)} ${_number(-0.015)}');
      paths.add('M ${_number(-halfWidth + 0.04)} ${_number(0.015)} L ${_number(halfWidth - 0.04)} ${_number(0.015)}');

      if (key.contains('picture') || width >= 1.6) {
        // Multi-pane picture window: vertical mullions
        final mullionX1 = -halfWidth + width / 3.0;
        final mullionX2 = -halfWidth + width * 2.0 / 3.0;
        paths.add(_rectanglePath(mullionX1 - 0.02, -halfFrameD, mullionX1 + 0.02, halfFrameD));
        paths.add(_rectanglePath(mullionX2 - 0.02, -halfFrameD, mullionX2 + 0.02, halfFrameD));
      } else if (key.contains('casement') || width >= 0.8) {
        // Operable casement sash indicator
        final sashInset = math.min(0.05, width * 0.06);
        paths.add(_rectanglePath(-halfWidth + sashInset, -halfFrameD + 0.02, halfWidth - sashInset, halfFrameD - 0.02));
        if (detailLevel == FamilyPlanDetailLevel.fine) {
          // Casement meeting stile and handle
          paths.add('M 0 ${_number(-halfFrameD)} L 0 ${_number(halfFrameD)}');
        }
      }
    }
    // =========================================================================
    // 3. SOFAS (Sectional L-Shape, 3-Seat, Loveseat)
    // =========================================================================
    else if (key.contains('sectional') || (key.contains('sofa') && key.contains('l '))) {
      // Architectural L-Sectional Sofa
      final cw = width * 0.38; // Chaise width
      final mainDepth = depth * 0.50; // Main sofa seat depth
      final backThick = math.min(0.22, depth * 0.14);
      final armThick = math.min(0.18, width * 0.08);

      // L-shaped outer perimeter
      paths.add('M ${_number(-halfWidth)} ${_number(-halfDepth)} '
          'L ${_number(halfWidth)} ${_number(-halfDepth)} '
          'L ${_number(halfWidth)} ${_number(-halfDepth + mainDepth)} '
          'L ${_number(-halfWidth + cw)} ${_number(-halfDepth + mainDepth)} '
          'L ${_number(-halfWidth + cw)} ${_number(halfDepth)} '
          'L ${_number(-halfWidth)} ${_number(halfDepth)} Z');

      // Top backrest along the entire back wall
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, -halfDepth + backThick));

      // Chaise left armrest
      paths.add(_rectanglePath(-halfWidth, -halfDepth, -halfWidth + armThick, halfDepth));

      // Main sofa right armrest
      paths.add(_rectanglePath(halfWidth - armThick, -halfDepth, halfWidth, -halfDepth + mainDepth));

      if (detailLevel == FamilyPlanDetailLevel.fine) {
        // Chaise lounge cushion divide
        paths.add('M ${_number(-halfWidth + cw)} ${_number(-halfDepth + backThick)} '
            'L ${_number(-halfWidth + cw)} ${_number(-halfDepth + mainDepth)}');

        // Main seat cushions (divide into 2 cushions)
        final seatStartX = -halfWidth + cw;
        final seatEndX = halfWidth - armThick;
        final midSeatX = (seatStartX + seatEndX) * 0.5;
        paths.add('M ${_number(midSeatX)} ${_number(-halfDepth + backThick)} '
            'L ${_number(midSeatX)} ${_number(-halfDepth + mainDepth)}');

        // Corner cushion seam
        paths.add('M ${_number(-halfWidth + armThick)} ${_number(-halfDepth + backThick)} '
            'L ${_number(-halfWidth + cw)} ${_number(-halfDepth + mainDepth)}');
      }
    } else if (key.contains('sofa') || key.contains('couch') || key.contains('divan')) {
      // Straight 3-Seat or 2-Seat Sofa
      final backD = math.min(0.24, depth * 0.26);
      final armW = math.min(0.18, width * 0.12);

      // Outer frame with soft rounded corners
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.05));

      // Backrest along top
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, -halfDepth + backD, 0.04));

      // Left and right plush armrests
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, -halfWidth + armW, halfDepth, 0.04));
      paths.add(_roundedRectanglePath(halfWidth - armW, -halfDepth, halfWidth, halfDepth, 0.04));

      // Individual seat cushions in fine detail level
      if (detailLevel == FamilyPlanDetailLevel.fine) {
        final seatX0 = -halfWidth + armW;
        final seatX1 = halfWidth - armW;
        final seatW = seatX1 - seatX0;
        final seatY0 = -halfDepth + backD;
        final seatY1 = halfDepth - 0.02;

        if (width >= 1.7) {
          // 3 Cushions
          final cW = seatW / 3.0;
          for (var i = 0; i < 3; i++) {
            final x0 = seatX0 + i * cW + 0.015;
            final x1 = seatX0 + (i + 1) * cW - 0.015;
            paths.add(_roundedRectanglePath(x0, seatY0 + 0.015, x1, seatY1, 0.04));
          }
        } else {
          // 2 Cushions
          final cW = seatW * 0.5;
          for (var i = 0; i < 2; i++) {
            final x0 = seatX0 + i * cW + 0.015;
            final x1 = seatX0 + (i + 1) * cW - 0.015;
            paths.add(_roundedRectanglePath(x0, seatY0 + 0.015, x1, seatY1, 0.04));
          }
        }
      }
    }
    // =========================================================================
    // 4. CHAIRS (Office 5-star, Dining, Armchair)
    // =========================================================================
    else if (key.contains('office') && key.contains('chair')) {
      // Professional Ergonomic Office Task Chair with 5-Star Base
      final baseR = math.min(halfWidth, halfDepth) * 0.95;

      // 5-Star base legs with castors
      for (var i = 0; i < 5; i++) {
        final angle = -math.pi / 2 + i * (2.0 * math.pi / 5);
        final cosA = math.cos(angle);
        final sinA = math.sin(angle);
        final legEndX = baseR * cosA;
        final legEndY = baseR * sinA;
        paths.add('M 0 0 L ${_number(legEndX)} ${_number(legEndY)}');
        // Castor wheel pill
        final castorW = 0.035;
        final castorD = 0.055;
        final normalAngle = angle + math.pi / 2;
        final nx = math.cos(normalAngle) * castorW * 0.5;
        final ny = math.sin(normalAngle) * castorW * 0.5;
        paths.add('M ${_number(legEndX - nx)} ${_number(legEndY - ny)} '
            'L ${_number(legEndX + nx)} ${_number(legEndY + ny)}');
      }

      // Central gas-lift cylinder
      paths.add(_circlePath(0.0, 0.0, 0.055));

      // Anatomical seat pan
      paths.add(_roundedRectanglePath(
        -halfWidth * 0.65,
        -halfDepth * 0.35,
        halfWidth * 0.65,
        halfDepth * 0.65,
        0.08,
      ));

      // Ergonomic high backrest
      paths.add(_roundedRectanglePath(
        -halfWidth * 0.58,
        -halfDepth * 0.85,
        halfWidth * 0.58,
        -halfDepth * 0.32,
        0.06,
      ));

      // Left and right armrests
      final armW = width * 0.12;
      paths.add(_roundedRectanglePath(-halfWidth * 0.85, -halfDepth * 0.20, -halfWidth * 0.85 + armW, halfDepth * 0.40, 0.03));
      paths.add(_roundedRectanglePath(halfWidth * 0.85 - armW, -halfDepth * 0.20, halfWidth * 0.85, halfDepth * 0.40, 0.03));
    } else if (key.contains('chair') || key.contains('kreslo') || key.contains('stul')) {
      if (width >= 0.70 && depth >= 0.70) {
        // Armchair (Lounge Kreslo)
        paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.06));
        final armW = width * 0.16;
        paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, -halfWidth + armW, halfDepth * 0.85, 0.04));
        paths.add(_roundedRectanglePath(halfWidth - armW, -halfDepth, halfWidth, halfDepth * 0.85, 0.04));
        paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, -halfDepth + depth * 0.25, 0.04));
        paths.add(_roundedRectanglePath(-halfWidth + armW + 0.02, -halfDepth + depth * 0.25 + 0.02, halfWidth - armW - 0.02, halfDepth - 0.02, 0.05));
      } else {
        // Dining Chair (Me'moriy ovqat stuli)
        final seatFrontW = halfWidth * 0.88;
        final seatBackW = halfWidth * 0.72;
        // Tapered comfortable seat
        paths.add('M ${_number(-seatBackW)} ${_number(-halfDepth + 0.06)} '
            'L ${_number(seatBackW)} ${_number(-halfDepth + 0.06)} '
            'L ${_number(seatFrontW)} ${_number(halfDepth - 0.02)} '
            'L ${_number(-seatFrontW)} ${_number(halfDepth - 0.02)} Z');
        // Curved top backrest
        paths.add(_roundedRectanglePath(-halfWidth * 0.82, -halfDepth, halfWidth * 0.82, -halfDepth + depth * 0.15, 0.03));
        // Rear leg nubs
        paths.add('M ${_number(-seatBackW)} ${_number(-halfDepth)} L ${_number(-seatBackW - 0.02)} ${_number(-halfDepth + 0.08)}');
        paths.add('M ${_number(seatBackW)} ${_number(-halfDepth)} L ${_number(seatBackW + 0.02)} ${_number(-halfDepth + 0.08)}');
      }
    }
    // =========================================================================
    // 5. TABLES & ISLANDS (Dining with chairs, Kitchen Island with stools)
    // =========================================================================
    else if (key.contains('island') || (key.contains('kitchen') && key.contains('table'))) {
      // Kitchen Island with Overhang Breakfast Bar & Stools
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.05));

      // Overhang divide line (breakfast bar counter)
      final barY = halfDepth - depth * 0.35;
      paths.add('M ${_number(-halfWidth)} ${_number(barY)} L ${_number(halfWidth)} ${_number(barY)}');

      // 3 Integrated Bar Stools under counter
      final stoolR = math.min(0.18, width * 0.10);
      final stoolY = halfDepth - stoolR - 0.04;
      final stoolSpacing = width / 4.0;
      for (var i = 1; i <= 3; i++) {
        final sx = -halfWidth + i * stoolSpacing;
        paths.add(_circlePath(sx, stoolY, stoolR));
        paths.add(_circlePath(sx, stoolY, stoolR * 0.35));
      }

      if (detailLevel == FamilyPlanDetailLevel.fine) {
        // Cooktop or prep basin prep zone on kitchen side
        final prepW = width * 0.28;
        final prepD = depth * 0.28;
        paths.add(_roundedRectanglePath(-prepW * 0.5, -halfDepth + 0.06, prepW * 0.5, -halfDepth + 0.06 + prepD, 0.03));
      }
    } else if (key.contains('dining') && key.contains('table')) {
      // Dining Table with Chairs around it (Standard Architectural Plan Presentation)
      final tableInsetX = width * 0.08;
      final tableInsetY = depth * 0.08;
      // Main tabletop
      paths.add(_roundedRectanglePath(
        -halfWidth + tableInsetX,
        -halfDepth + tableInsetY,
        halfWidth - tableInsetX,
        halfDepth - tableInsetY,
        0.06,
      ));

      if (detailLevel == FamilyPlanDetailLevel.fine) {
        // Chairs around table
        final chairW = 0.42;
        final chairD = 0.38;

        // Top chairs (tucked in)
        final chairCount = width >= 1.8 ? 3 : 2;
        final spacing = (width - tableInsetX * 2) / (chairCount + 1);
        for (var i = 1; i <= chairCount; i++) {
          final cx = -halfWidth + tableInsetX + i * spacing;
          paths.add(_roundedRectanglePath(cx - chairW * 0.5, -halfDepth, cx + chairW * 0.5, -halfDepth + chairD, 0.04));
          paths.add(_roundedRectanglePath(cx - chairW * 0.5, halfDepth - chairD, cx + chairW * 0.5, halfDepth, 0.04));
        }

        // End chairs if wide enough
        if (depth >= 0.85) {
          paths.add(_roundedRectanglePath(-halfWidth, -chairW * 0.5, -halfWidth + chairD, chairW * 0.5, 0.04));
          paths.add(_roundedRectanglePath(halfWidth - chairD, -chairW * 0.5, halfWidth, chairW * 0.5, 0.04));
        }
      }
    } else if (key.contains('coffee') || key.contains('jurnal')) {
      // Capsule Coffee Table
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, math.min(halfWidth, halfDepth) * 0.35));
      paths.add('M ${_number(-halfWidth * 0.6)} 0 L ${_number(halfWidth * 0.6)} 0');
    } else if (key.contains('nightstand') || key.contains('bedside') || key.contains('tumba')) {
      // Bedside Nightstand with Lamp
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.04));
      paths.add('M ${_number(-halfWidth + 0.03)} ${_number(halfDepth - 0.06)} L ${_number(halfWidth - 0.03)} ${_number(halfDepth - 0.06)}');
      final lampR = math.min(halfWidth, halfDepth) * 0.42;
      paths.add(_circlePath(0.0, 0.0, lampR));
      paths.add(_circlePath(0.0, 0.0, lampR * 0.35));
    } else if (key.contains('bookshelf') || key.contains('kitob')) {
      // Bookshelf with Shelves & Book Spines
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth));
      paths.add('M ${_number(-halfWidth * 0.33)} ${_number(-halfDepth)} L ${_number(-halfWidth * 0.33)} ${_number(halfDepth)}');
      paths.add('M ${_number(halfWidth * 0.33)} ${_number(-halfDepth)} L ${_number(halfWidth * 0.33)} ${_number(halfDepth)}');
      for (var x = -halfWidth + 0.08; x < halfWidth - 0.08; x += 0.12) {
        paths.add('M ${_number(x)} ${_number(-halfDepth + 0.04)} L ${_number(x)} ${_number(halfDepth - 0.04)}');
      }
      paths.add('M ${_number(-halfWidth * 0.33 + 0.04)} ${_number(-halfDepth + 0.04)} L ${_number(-halfWidth * 0.33 + 0.16)} ${_number(halfDepth - 0.04)}');
    } else if (key.contains('desk')) {
      // Office Work Desk with Tucked Chair
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.04));
      paths.add(_roundedRectanglePath(halfWidth - 0.40, -halfDepth + 0.05, halfWidth - 0.05, halfDepth - 0.05, 0.03));
      paths.add(_rectanglePath(-0.25, -0.15, 0.15, 0.15));
      paths.add(_circlePath(halfWidth - 0.12, -halfDepth + 0.12, 0.035));
      paths.add(_roundedRectanglePath(-0.24, 0.05, 0.24, halfDepth + 0.18, 0.06));
    } else if (key.contains('table') || key.contains('stol')) {
      // Work Desk or Coffee Table
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.04));
      // Subtle bevel chamfer
      paths.add(_roundedRectanglePath(-halfWidth + 0.04, -halfDepth + 0.04, halfWidth - 0.04, halfDepth - 0.04, 0.03));
      if (detailLevel == FamilyPlanDetailLevel.fine && width >= 1.0) {
        // Cable grommet circle or drawer divide
        paths.add(_circlePath(halfWidth - 0.12, -halfDepth + 0.12, 0.035));
        paths.add('M ${_number(halfWidth - 0.38)} ${_number(-halfDepth + 0.04)} L ${_number(halfWidth - 0.38)} ${_number(halfDepth - 0.04)}');
      }
    }
    // =========================================================================
    // 6. BEDS (Double with nightstands, Single)
    // =========================================================================
    else if (key.contains('bed') || key.contains('karavot')) {
      final isDouble = width >= 1.35;
      final hbD = math.min(0.14, depth * 0.08);

      // Main mattress footprint
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.05));

      // Headboard
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, -halfDepth + hbD, 0.03));

      if (detailLevel == FamilyPlanDetailLevel.fine) {
        final pillowD = math.min(0.42, depth * 0.22);
        final pillowY0 = -halfDepth + hbD + 0.05;
        final pillowY1 = pillowY0 + pillowD;

        if (isDouble) {
          // Double bed: 2 pillows with sleep crease
          final gap = math.max(0.06, width * 0.05);
          final pW = (width - gap * 3.0) * 0.5;
          // Left pillow
          paths.add(_roundedRectanglePath(-halfWidth + gap, pillowY0, -halfWidth + gap + pW, pillowY1, 0.06));
          paths.add('M ${_number(-halfWidth + gap + pW * 0.3)} ${_number(pillowY0 + pillowD * 0.5)} '
              'L ${_number(-halfWidth + gap + pW * 0.7)} ${_number(pillowY0 + pillowD * 0.5)}');
          // Right pillow
          paths.add(_roundedRectanglePath(halfWidth - gap - pW, pillowY0, halfWidth - gap, pillowY1, 0.06));
          paths.add('M ${_number(halfWidth - gap - pW * 0.7)} ${_number(pillowY0 + pillowD * 0.5)} '
              'L ${_number(halfWidth - gap - pW * 0.3)} ${_number(pillowY0 + pillowD * 0.5)}');
        } else {
          // Single bed: 1 central pillow
          final pW = width * 0.65;
          paths.add(_roundedRectanglePath(-pW * 0.5, pillowY0, pW * 0.5, pillowY1, 0.06));
          paths.add('M ${_number(-pW * 0.2)} ${_number(pillowY0 + pillowD * 0.5)} '
              'L ${_number(pW * 0.2)} ${_number(pillowY0 + pillowD * 0.5)}');
        }

        // Duvet / Blanket fold turn-down line
        final duvetY = -halfDepth + depth * 0.58;
        paths.add('M ${_number(-halfWidth)} ${_number(duvetY)} L ${_number(halfWidth)} ${_number(duvetY)}');
        paths.add('M ${_number(-halfWidth)} ${_number(duvetY + 0.06)} L ${_number(halfWidth)} ${_number(duvetY + 0.06)}');
      }
    }
    // =========================================================================
    // 7. PLUMBING (Toilet, Bathtub, Shower, Vanity, Urinal)
    // =========================================================================
    else if (key.contains('toilet') || key.contains('unitaz')) {
      // Luxury / Standard Toilet Fixture
      final tankD = depth * 0.30;
      final tankY1 = -halfDepth + tankD;

      // Tank with rounded corners
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, tankY1, 0.04));

      // Flush button on tank lid
      paths.add(_ovalPath(0.0, -halfDepth + tankD * 0.5, 0.045, 0.025));

      // Ergonomic toilet bowl profile
      final bowlCenterY = tankY1 + (depth - tankD) * 0.5;
      final bowlRadiusX = halfWidth * 0.88;
      final bowlRadiusY = (depth - tankD) * 0.5;
      paths.add(_ovalPath(0.0, bowlCenterY, bowlRadiusX, bowlRadiusY, segments: 20));

      if (detailLevel == FamilyPlanDetailLevel.fine) {
        // Inner rim contour & water hole
        paths.add(_ovalPath(0.0, bowlCenterY + 0.02, bowlRadiusX * 0.60, bowlRadiusY * 0.70, segments: 18));
        paths.add(_circlePath(0.0, bowlCenterY + bowlRadiusY * 0.35, 0.035));
      }
    } else if (key.contains('bathtub') || key.contains('vanna')) {
      // Bathtub with ergonomic sloped headrest and drain
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.05));

      // Inner contoured tub basin
      paths.add(_roundedRectanglePath(
        -halfWidth + 0.08,
        -halfDepth + 0.08,
        halfWidth - 0.08,
        halfDepth - 0.08,
        0.18,
      ));

      // Drain circle
      final drainX = -halfWidth + 0.22;
      paths.add(_circlePath(drainX, 0.0, 0.04));

      // Mixer faucet
      paths.add(_rectanglePath(-halfWidth + 0.06, -0.06, -halfWidth + 0.15, 0.06));
    } else if (key.contains('shower') || key.contains('dush')) {
      // Shower Cabin with textured tray, drain and diagonal falls
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.04));

      final trayIn = math.min(width, depth) * 0.08;
      paths.add(_roundedRectanglePath(-halfWidth + trayIn, -halfDepth + trayIn, halfWidth - trayIn, halfDepth - trayIn, 0.03));

      // Central drain
      final dr = math.min(width, depth) * 0.07;
      paths.add(_circlePath(0.0, 0.0, dr));

      if (detailLevel == FamilyPlanDetailLevel.fine) {
        // Fall lines towards drain
        paths.add('M ${_number(-halfWidth + trayIn)} ${_number(-halfDepth + trayIn)} L ${_number(-dr * 0.7)} ${_number(-dr * 0.7)}');
        paths.add('M ${_number(halfWidth - trayIn)} ${_number(-halfDepth + trayIn)} L ${_number(dr * 0.7)} ${_number(-dr * 0.7)}');
        paths.add('M ${_number(halfWidth - trayIn)} ${_number(halfDepth - trayIn)} L ${_number(dr * 0.7)} ${_number(dr * 0.7)}');
        paths.add('M ${_number(-halfWidth + trayIn)} ${_number(halfDepth - trayIn)} L ${_number(-dr * 0.7)} ${_number(dr * 0.7)}');
      }
    } else if (key.contains('vanity') || key.contains('sink') || key.contains('umyvalnik')) {
      // Vanity Counter & Basin
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.04));

      // Oval basin
      final basinW = width * 0.60;
      final basinD = depth * 0.58;
      paths.add(_ovalPath(0.0, 0.02, basinW * 0.5, basinD * 0.5, segments: 20));

      // Drain hole
      paths.add(_circlePath(0.0, 0.02, 0.025));

      // Faucet with spout and handles
      paths.add(_rectanglePath(-0.02, -halfDepth + 0.03, 0.02, -halfDepth + 0.10));
      paths.add('M ${_number(-0.06)} ${_number(-halfDepth + 0.06)} L ${_number(0.06)} ${_number(-halfDepth + 0.06)}');
    }
    // =========================================================================
    // 8. STORAGE & KITCHEN CABINETRY
    // =========================================================================
    else if (key.contains('storage') || key.contains('wardrobe') || key.contains('closet') || key.contains('shkaf')) {
      // Storage Wardrobe with Hanger Rod & Door Divides
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth));

      // Central divider between door leaves
      paths.add('M 0 ${_number(-halfDepth)} L 0 ${_number(halfDepth)}');

      if (detailLevel == FamilyPlanDetailLevel.fine) {
        // Clothes hanger rail running along wardrobe length
        final railY = 0.0;
        paths.add('M ${_number(-halfWidth + 0.05)} ${_number(railY)} L ${_number(halfWidth - 0.05)} ${_number(railY)}');

        // Hangers symbol along rail
        final hangerSpacing = width / 5.0;
        for (var i = 1; i <= 4; i++) {
          final hx = -halfWidth + i * hangerSpacing;
          paths.add('M ${_number(hx - 0.08)} ${_number(railY + 0.08)} '
              'L ${_number(hx)} ${_number(railY - 0.02)} '
              'L ${_number(hx + 0.08)} ${_number(railY + 0.08)}');
        }

        // Door handles
        paths.add(_rectanglePath(-0.05, halfDepth - 0.04, -0.02, halfDepth));
        paths.add(_rectanglePath(0.02, halfDepth - 0.04, 0.05, halfDepth));
      }
    } else if (key.contains('kitchen') && (key.contains('base') || key.contains('cabinet'))) {
      // Kitchen Base Cabinet
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth));
      // Countertop front bullnose
      paths.add('M ${_number(-halfWidth)} ${_number(halfDepth - 0.04)} L ${_number(halfWidth)} ${_number(halfDepth - 0.04)}');

      // Drawer and door splits
      final sectionW = width / 3.0;
      paths.add('M ${_number(-halfWidth + sectionW)} ${_number(-halfDepth)} L ${_number(-halfWidth + sectionW)} ${_number(halfDepth)}');
      paths.add('M ${_number(-halfWidth + sectionW * 2.0)} ${_number(-halfDepth)} L ${_number(-halfWidth + sectionW * 2.0)} ${_number(halfDepth)}');
    } else if (key.contains('vehicle') || key.contains('car') || key.contains('sedan')) {
      // Sedan Car Contour & Cabin
      paths.add(_roundedRectanglePath(-halfWidth * 0.88, -halfDepth, halfWidth * 0.88, halfDepth, 0.25));
      paths.add('M ${_number(-halfWidth * 0.82)} ${_number(-halfDepth + depth * 0.22)} L ${_number(halfWidth * 0.82)} ${_number(-halfDepth + depth * 0.22)}');
      paths.add(_roundedRectanglePath(-halfWidth * 0.75, -halfDepth + depth * 0.24, halfWidth * 0.75, -halfDepth + depth * 0.38, 0.08));
      paths.add(_rectanglePath(-halfWidth * 0.70, -halfDepth + depth * 0.38, halfWidth * 0.70, halfDepth - depth * 0.26));
      paths.add(_roundedRectanglePath(-halfWidth * 0.75, halfDepth - depth * 0.26, halfWidth * 0.75, halfDepth - depth * 0.16, 0.08));
      paths.add('M ${_number(-halfWidth * 0.82)} ${_number(halfDepth - depth * 0.12)} L ${_number(halfWidth * 0.82)} ${_number(halfDepth - depth * 0.12)}');
      paths.add(_roundedRectanglePath(-halfWidth, -halfDepth + depth * 0.32, -halfWidth * 0.88, -halfDepth + depth * 0.40, 0.02));
      paths.add(_roundedRectanglePath(halfWidth * 0.88, -halfDepth + depth * 0.32, halfWidth, -halfDepth + depth * 0.40, 0.02));
    } else if (key.contains('gate') || key.contains('wicket') || key.contains('darvoza')) {
      // Courtyard Gate / Pedestrian Wicket
      final postW = math.min(0.25, width * 0.15);
      paths.add(_rectanglePath(-halfWidth, -halfDepth, -halfWidth + postW, halfDepth));
      paths.add(_rectanglePath(halfWidth - postW, -halfDepth, halfWidth, halfDepth));
      if (width >= 1.8) {
        final leafW = (width - postW * 2.0) * 0.5;
        paths.add(_rectanglePath(-halfWidth + postW, -halfDepth, -halfWidth + postW + 0.06, -halfDepth + leafW));
        paths.add(_arcPath(-halfWidth + postW, -halfDepth, leafW, 0.0, math.pi * 0.5, segments: 14));
        paths.add(_rectanglePath(halfWidth - postW - 0.06, -halfDepth, halfWidth - postW, -halfDepth + leafW));
        paths.add(_arcPath(halfWidth - postW, -halfDepth, leafW, math.pi, -math.pi * 0.5, segments: 14));
      } else {
        final leafW = width - postW * 2.0;
        paths.add(_rectanglePath(-halfWidth + postW, -halfDepth, -halfWidth + postW + 0.06, -halfDepth + leafW));
        paths.add(_arcPath(-halfWidth + postW, -halfDepth, leafW, 0.0, math.pi * 0.5, segments: 14));
      }
    } else if (key.contains('lighting') || key.contains('bollard') || key.contains('lamp') || key.contains('chiroq')) {
      paths.add(_circlePath(0.0, 0.0, math.min(halfWidth, halfDepth) * 0.6));
      paths.add('M ${_number(-halfWidth * 0.8)} 0 L ${_number(halfWidth * 0.8)} 0');
      paths.add('M 0 ${_number(-halfDepth * 0.8)} L 0 ${_number(halfDepth * 0.8)}');
      paths.add('M ${_number(-halfWidth * 0.5)} ${_number(-halfDepth * 0.5)} L ${_number(halfWidth * 0.5)} ${_number(halfDepth * 0.5)}');
      paths.add('M ${_number(halfWidth * 0.5)} ${_number(-halfDepth * 0.5)} L ${_number(-halfWidth * 0.5)} ${_number(halfDepth * 0.5)}');
    }
    // =========================================================================
    // 9. COLUMNS (Exterior Classic with plinth & shaft, Concrete Frame)
    // =========================================================================
    else if (category == FamilyCategory.column && (key.contains('exterior') || key.contains('classic'))) {
      // Classical Column: Square Stepped Plinth with Circular Shaft
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth));
      paths.add(_rectanglePath(-halfWidth + 0.06, -halfDepth + 0.06, halfWidth - 0.06, halfDepth - 0.06));

      // Circular column shaft
      final shaftR = math.min(halfWidth, halfDepth) - 0.10;
      paths.add(_circlePath(0.0, 0.0, shaftR, segments: 24));

      // Centerline crosshairs
      paths.add('M ${_number(-halfWidth * 0.8)} 0 L ${_number(halfWidth * 0.8)} 0');
      paths.add('M 0 ${_number(-halfDepth * 0.8)} L 0 ${_number(halfDepth * 0.8)}');
    } else if (category == FamilyCategory.column || category == FamilyCategory.structural) {
      // Concrete structural column with architectural cross
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth));
      paths.add('M ${_number(-halfWidth)} ${_number(-halfDepth)} L ${_number(halfWidth)} ${_number(halfDepth)}');
      paths.add('M ${_number(halfWidth)} ${_number(-halfDepth)} L ${_number(-halfWidth)} ${_number(halfDepth)}');
    }
    // =========================================================================
    // 10. DEFAULT FALLBACK OR PROCEDURAL ARCHITECTURAL ELEMENTS
    // =========================================================================
    else {
      if (isRound) {
        paths.add(_circlePath(0.0, 0.0, math.min(halfWidth, halfDepth)));
        paths.add('M ${_number(-halfWidth * 0.7)} 0 L ${_number(halfWidth * 0.7)} 0');
        paths.add('M 0 ${_number(-halfDepth * 0.7)} L 0 ${_number(halfDepth * 0.7)}');
      } else {
        paths.add(_roundedRectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth, 0.03));
        final inX = width * 0.08;
        final inY = depth * 0.08;
        paths.add(_roundedRectanglePath(-halfWidth + inX, -halfDepth + inY, halfWidth - inX, halfDepth - inY, 0.02));
      }
    }

    final viewBox = '${_number(-halfWidth)} ${_number(-halfDepth)} '
        '${_number(width)} ${_number(depth)}';
    final pathMarkup = paths.map((path) => '<path d="${path.trim()}"/>').join();
    return '<svg viewBox="$viewBox" data-family-category="${category.name}">$pathMarkup</svg>';
  }

  static String _arcPath(
    double cx,
    double cy,
    double radius,
    double startAngle,
    double sweepAngle, {
    int segments = 12,
  }) {
    final buffer = StringBuffer();
    for (var i = 0; i <= segments; i++) {
      final t = i / segments;
      final angle = startAngle + sweepAngle * t;
      final x = cx + radius * math.cos(angle);
      final y = cy + radius * math.sin(angle);
      if (i == 0) {
        buffer.write('M ${_number(x)} ${_number(y)} ');
      } else {
        buffer.write('L ${_number(x)} ${_number(y)} ');
      }
    }
    return buffer.toString().trim();
  }

  static String _roundedRectanglePath(
    double minX,
    double minY,
    double maxX,
    double maxY,
    double r, {
    int cornerSegments = 4,
  }) {
    final rx = math.min(r, (maxX - minX) * 0.5);
    final ry = math.min(r, (maxY - minY) * 0.5);
    final buffer = StringBuffer();
    buffer.write('M ${_number(minX + rx)} ${_number(minY)} ');
    buffer.write('L ${_number(maxX - rx)} ${_number(minY)} ');
    for (var i = 1; i <= cornerSegments; i++) {
      final angle = -math.pi / 2 + (math.pi / 2) * (i / cornerSegments);
      buffer.write('L ${_number(maxX - rx + rx * math.cos(angle))} ${_number(minY + ry + ry * math.sin(angle))} ');
    }
    buffer.write('L ${_number(maxX)} ${_number(maxY - ry)} ');
    for (var i = 1; i <= cornerSegments; i++) {
      final angle = 0.0 + (math.pi / 2) * (i / cornerSegments);
      buffer.write('L ${_number(maxX - rx + rx * math.cos(angle))} ${_number(maxY - ry + ry * math.sin(angle))} ');
    }
    buffer.write('L ${_number(minX + rx)} ${_number(maxY)} ');
    for (var i = 1; i <= cornerSegments; i++) {
      final angle = math.pi / 2 + (math.pi / 2) * (i / cornerSegments);
      buffer.write('L ${_number(minX + rx + rx * math.cos(angle))} ${_number(maxY - ry + ry * math.sin(angle))} ');
    }
    buffer.write('L ${_number(minX)} ${_number(minY + ry)} ');
    for (var i = 1; i <= cornerSegments; i++) {
      final angle = math.pi + (math.pi / 2) * (i / cornerSegments);
      buffer.write('L ${_number(minX + rx + rx * math.cos(angle))} ${_number(minY + ry + ry * math.sin(angle))} ');
    }
    buffer.write('Z');
    return buffer.toString().trim();
  }

  static String _ovalPath(
    double cx,
    double cy,
    double rx,
    double ry, {
    int segments = 16,
  }) {
    final buffer = StringBuffer();
    for (var i = 0; i < segments; i++) {
      final angle = i * 2.0 * math.pi / segments;
      final x = cx + rx * math.cos(angle);
      final y = cy + ry * math.sin(angle);
      if (i == 0) {
        buffer.write('M ${_number(x)} ${_number(y)} ');
      } else {
        buffer.write('L ${_number(x)} ${_number(y)} ');
      }
    }
    buffer.write('Z');
    return buffer.toString().trim();
  }

  static double _lengthValue(
    FamilyDocument family,
    FamilyParameterResolver resolver,
    String id, {
    required double fallback,
  }) {
    for (final parameter in family.parameters) {
      if (parameter.id != id || parameter.kind != FamilyParameterKind.length) {
        continue;
      }
      try {
        final value = resolver.resolveNumber(id);
        if (value.isFinite && value > 0.0) return value;
      } on FormatException {
        return fallback;
      }
    }
    return fallback;
  }

  static String _rectanglePath(
    double minX,
    double minY,
    double maxX,
    double maxY,
  ) =>
      'M ${_number(minX)} ${_number(minY)} '
      'L ${_number(maxX)} ${_number(minY)} '
      'L ${_number(maxX)} ${_number(maxY)} '
      'L ${_number(minX)} ${_number(maxY)} Z';

  static String _circlePath(
    double cx,
    double cy,
    double radius, {
    int segments = 16,
  }) {
    final buffer = StringBuffer();
    for (var i = 0; i < segments; i++) {
      final angle = i * 2.0 * math.pi / segments;
      final x = cx + radius * math.cos(angle);
      final y = cy + radius * math.sin(angle);
      if (i == 0) {
        buffer.write('M ${_number(x)} ${_number(y)} ');
      } else {
        buffer.write('L ${_number(x)} ${_number(y)} ');
      }
    }
    buffer.write('Z');
    return buffer.toString().trim();
  }

  static String _rotatedRectanglePath(
    double minX,
    double minY,
    double maxX,
    double maxY,
    double rotationRadians,
  ) {
    final cosine = math.cos(rotationRadians);
    final sine = math.sin(rotationRadians);
    String point(double x, double y) {
      final rotatedX = x * cosine - y * sine;
      final rotatedY = x * sine + y * cosine;
      return '${_number(rotatedX)} ${_number(rotatedY)}';
    }

    return 'M ${point(minX, minY)} '
        'L ${point(maxX, minY)} '
        'L ${point(maxX, maxY)} '
        'L ${point(minX, maxY)} Z';
  }

  static String _number(double value) {
    if (!value.isFinite) return '0';
    final rounded = double.parse(value.toStringAsFixed(5));
    return rounded.toString();
  }
}

/// Parsed subset of [FamilyPlanSymbolGenerator]'s path contract.
final class FamilyPlanSymbolPath {
  const FamilyPlanSymbolPath(this.commands);

  final List<FamilyPlanSymbolCommand> commands;

  bool get isClosed => commands.any((c) => c.isClose);

  static final Map<String, List<FamilyPlanSymbolPath>> _cache =
      <String, List<FamilyPlanSymbolPath>>{};

  static List<FamilyPlanSymbolPath> parse(String svg) {
    final cached = _cache[svg];
    if (cached != null) return cached;
    final paths = <FamilyPlanSymbolPath>[];
    final pathPattern = RegExp(r'<path\b[^>]*\bd="([^"]+)"');
    for (final match in pathPattern.allMatches(svg)) {
      final raw = match.group(1);
      if (raw == null) continue;
      final tokens = raw
          .replaceAll(',', ' ')
          .split(RegExp(r'\s+'))
          .where((token) => token.isNotEmpty)
          .toList(growable: false);
      final commands = <FamilyPlanSymbolCommand>[];
      var index = 0;
      var lastKind = 'M';
      while (index < tokens.length) {
        final token = tokens[index++];
        final upper = token.toUpperCase();
        if (upper == 'Z') {
          commands.add(const FamilyPlanSymbolCommand.close());
          continue;
        }
        String kind;
        double? x;
        double? y;
        if (upper == 'M' || upper == 'L') {
          kind = upper;
          lastKind = upper == 'M' ? 'L' : upper;
          if (index + 1 >= tokens.length) break;
          x = double.tryParse(tokens[index++]);
          y = double.tryParse(tokens[index++]);
        } else {
          // Implicit coordinate pair after M or L
          x = double.tryParse(token);
          if (index < tokens.length) {
            y = double.tryParse(tokens[index++]);
          }
          kind = lastKind;
        }
        if (x == null || y == null || !x.isFinite || !y.isFinite) {
          continue;
        }
        commands.add(FamilyPlanSymbolCommand.point(kind, x, y));
      }
      if (commands.isNotEmpty) paths.add(FamilyPlanSymbolPath(commands));
    }
    final result = List<FamilyPlanSymbolPath>.unmodifiable(paths);
    if (_cache.length >= 64) _cache.remove(_cache.keys.first);
    _cache[svg] = result;
    return result;
  }
}

final class FamilyPlanSymbolCommand {
  const FamilyPlanSymbolCommand.point(this.kind, this.x, this.y)
      : isClose = false;
  const FamilyPlanSymbolCommand.close()
      : kind = 'Z',
        x = 0.0,
        y = 0.0,
        isClose = true;

  final String kind;
  final double x;
  final double y;
  final bool isClose;
}
