import 'package:flutter/material.dart';

/// Supported 2D / 3D architectural surface hatch and pattern styles.
enum ArchitecturalPatternType {
  /// Pure solid surface color with no hatch lines.
  none,

  /// Running-bond standard brickwork pattern (devorlar uchun g'isht terilishi).
  brick,

  /// Grid ceramic/stone tile pattern (kafel, plitka).
  tileGrid,

  /// Staggered wood planks / parquet (laminat, parket, taxta pol).
  woodPlank,

  /// Corrugated ribbed sheeting / asbestos-cement shifer (shifer, profnastil tom).
  roofRibbed,

  /// Standard 45-degree architectural drafting section hatch (qiya shtrix).
  diagonalHatch,

  /// Cross-hatching double angled grid (kesishgan to'rli shtrix).
  crossHatch,

  /// Procedural deterministic speckle dots for concrete/screed (beton, styajka).
  concreteStipple,

  /// Interlocking herringbone / chevron parquet (archa shaklidagi parket).
  herringbone,
}

extension ArchitecturalPatternTypeX on ArchitecturalPatternType {
  String get label => switch (this) {
        ArchitecturalPatternType.none => 'Tekis rang (Solid)',
        ArchitecturalPatternType.brick => 'G‘isht (Brickwork)',
        ArchitecturalPatternType.tileGrid => 'Kafel / Plitka (Tile)',
        ArchitecturalPatternType.woodPlank => 'Yog‘och / Parket (Planks)',
        ArchitecturalPatternType.roofRibbed => 'Shifer / Profnastil (Ribbed)',
        ArchitecturalPatternType.diagonalHatch => 'Qiya shtrix (Hatch 45°)',
        ArchitecturalPatternType.crossHatch => 'To‘rli shtrix (Crosshatch)',
        ArchitecturalPatternType.concreteStipple => 'Beton / Suvoq (Concrete)',
        ArchitecturalPatternType.herringbone => 'Archa parket (Herringbone)',
      };

  String get shortLabel => switch (this) {
        ArchitecturalPatternType.none => 'Tekis',
        ArchitecturalPatternType.brick => 'G‘isht',
        ArchitecturalPatternType.tileGrid => 'Kafel',
        ArchitecturalPatternType.woodPlank => 'Parket',
        ArchitecturalPatternType.roofRibbed => 'Shifer',
        ArchitecturalPatternType.diagonalHatch => 'Shtrix',
        ArchitecturalPatternType.crossHatch => 'To‘r',
        ArchitecturalPatternType.concreteStipple => 'Beton',
        ArchitecturalPatternType.herringbone => 'Archa',
      };

  String get description => switch (this) {
        ArchitecturalPatternType.none => 'Faqat sirt rangi, naqshsiz',
        ArchitecturalPatternType.brick =>
          'Standart chokli pishiq g‘isht terilishi',
        ArchitecturalPatternType.tileGrid =>
          'Kvadrat va to‘g‘ri burchakli kafel panellari',
        ArchitecturalPatternType.woodPlank =>
          'Uzun taxta laminat yoki pol qoplamasi',
        ArchitecturalPatternType.roofRibbed =>
          'To‘lqinsimon shifer yoki gofrirlangan metall tom',
        ArchitecturalPatternType.diagonalHatch =>
          'Klassik arxitektura 45° qiya chiziqlari',
        ArchitecturalPatternType.crossHatch =>
          'Kuchaytirilgan ikki tomonlama kesishgan chiziqlar',
        ArchitecturalPatternType.concreteStipple =>
          'Tabiiy beton, qum va quyma sement effekti',
        ArchitecturalPatternType.herringbone =>
          'Klassik arxitektura archasimon parket naqshi',
      };

  IconData get icon => switch (this) {
        ArchitecturalPatternType.none => Icons.square_outlined,
        ArchitecturalPatternType.brick => Icons.view_compact_outlined,
        ArchitecturalPatternType.tileGrid => Icons.grid_4x4_outlined,
        ArchitecturalPatternType.woodPlank => Icons.table_rows_outlined,
        ArchitecturalPatternType.roofRibbed => Icons.view_headline_outlined,
        ArchitecturalPatternType.diagonalHatch => Icons.texture_outlined,
        ArchitecturalPatternType.crossHatch => Icons.grid_on_outlined,
        ArchitecturalPatternType.concreteStipple => Icons.grain_outlined,
        ArchitecturalPatternType.herringbone => Icons.alt_route_outlined,
      };

  /// Common element kinds best suited for this pattern.
  List<String> get recommendedKinds => switch (this) {
        ArchitecturalPatternType.none => const <String>[],
        ArchitecturalPatternType.brick => const <String>['wall'],
        ArchitecturalPatternType.tileGrid => const <String>['floor', 'slab', 'wall'],
        ArchitecturalPatternType.woodPlank => const <String>['floor', 'ceiling'],
        ArchitecturalPatternType.roofRibbed => const <String>['roof'],
        ArchitecturalPatternType.diagonalHatch =>
          const <String>['wall', 'floor', 'roof'],
        ArchitecturalPatternType.crossHatch => const <String>['wall', 'slab'],
        ArchitecturalPatternType.concreteStipple =>
          const <String>['floor', 'slab', 'column', 'beam'],
        ArchitecturalPatternType.herringbone => const <String>['floor'],
      };
}
