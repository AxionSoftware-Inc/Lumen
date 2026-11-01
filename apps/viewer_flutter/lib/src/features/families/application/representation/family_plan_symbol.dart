import 'dart:math' as math;

import '../../domain/document/family_document.dart';
import '../../domain/parameters/family_parameter_resolver.dart';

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
  }) {
    final resolver = FamilyParameterResolver(family, type);
    final width = _lengthValue(family, resolver, 'width', fallback: 1.0);
    final depth = _lengthValue(family, resolver, 'depth', fallback: width);
    final halfWidth = width * 0.5;
    final halfDepth = depth * 0.5;
    final category = family.category;
    final key = '${family.name.toLowerCase()} ${type.name.toLowerCase()} ${category.name.toLowerCase()}';
    final isRound = key.contains('round') ||
        key.contains('circular') ||
        key.contains('dumaloq') ||
        key.contains('downlight');
    final paths = <String>[
      if (isRound)
        _circlePath(0.0, 0.0, math.min(halfWidth, halfDepth))
      else if (category == FamilyCategory.wallSweep)
        _rotatedRectanglePath(
          -halfWidth,
          -halfDepth,
          halfWidth,
          halfDepth,
          rotationRadians,
        )
      else
        _rectanglePath(-halfWidth, -halfDepth, halfWidth, halfDepth),
    ];

    if (key.contains('round') || key.contains('circular') || key.contains('dumaloq')) {
      final r = math.min(halfWidth, halfDepth);
      paths.add('M ${_number(-r * 0.75)} 0 L ${_number(r * 0.75)} 0');
      paths.add('M 0 ${_number(-r * 0.75)} L 0 ${_number(r * 0.75)}');
    } else if (key.contains('hsection') ||
        (key.contains('steel') && key.contains('column')) ||
        key.contains('i-section')) {
      final tf = math.min(0.04, depth * 0.18);
      final tw = math.min(0.03, width * 0.15);
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, -halfDepth + tf));
      paths.add(_rectanglePath(-halfWidth, halfDepth - tf, halfWidth, halfDepth));
      paths.add(_rectanglePath(-tw * 0.5, -halfDepth + tf, tw * 0.5, halfDepth - tf));
    } else if (key.contains('beam') || key.contains('balka')) {
      paths.add('M ${_number(-halfWidth)} 0 L ${_number(halfWidth)} 0');
      if (key.contains('steel') || key.contains('ibeam') || key.contains('i-beam')) {
        final tf = math.min(0.05, depth * 0.22);
        paths.add('M ${_number(-halfWidth)} ${_number(-halfDepth + tf)} L ${_number(halfWidth)} ${_number(-halfDepth + tf)}');
        paths.add('M ${_number(-halfWidth)} ${_number(halfDepth - tf)} L ${_number(halfWidth)} ${_number(halfDepth - tf)}');
      }
    } else if (key.contains('pile cap') ||
        key.contains('rostverk') ||
        key.contains('pile_cap')) {
      final pr = math.min(width, depth) * 0.12;
      paths.add(_circlePath(-halfWidth * 0.55, -halfDepth * 0.55, pr));
      paths.add(_circlePath(halfWidth * 0.55, -halfDepth * 0.55, pr));
      paths.add(_circlePath(halfWidth * 0.55, halfDepth * 0.55, pr));
      paths.add(_circlePath(-halfWidth * 0.55, halfDepth * 0.55, pr));
      final pedW = halfWidth * 0.40;
      final pedD = halfDepth * 0.40;
      paths.add(_rectanglePath(-pedW, -pedD, pedW, pedD));
    } else if (key.contains('pile') ||
        key.contains('qoziq') ||
        key.contains('sva')) {
      paths.add('M ${_number(-halfWidth)} ${_number(-halfDepth)} L ${_number(halfWidth)} ${_number(halfDepth)}');
      paths.add('M ${_number(-halfWidth)} ${_number(halfDepth)} L ${_number(halfWidth)} ${_number(-halfDepth)}');
    } else if (key.contains('connection') ||
        key.contains('end-plate') ||
        key.contains('birikma')) {
      final br = math.min(width, depth) * 0.08;
      paths.add(_circlePath(-halfWidth * 0.6, -halfDepth * 0.6, br));
      paths.add(_circlePath(halfWidth * 0.6, -halfDepth * 0.6, br));
      paths.add(_circlePath(halfWidth * 0.6, halfDepth * 0.6, br));
      paths.add(_circlePath(-halfWidth * 0.6, halfDepth * 0.6, br));
      paths.add('M 0 ${_number(-halfDepth)} L 0 ${_number(halfDepth)}');
    } else if (key.contains('footing') ||
        key.contains('foundation') ||
        key.contains('poydevor') ||
        key.contains('bashmak')) {
      final pedW = halfWidth * 0.35;
      final pedD = halfDepth * 0.35;
      paths.add(_rectanglePath(-pedW, -pedD, pedW, pedD));
      paths.add('M ${_number(-pedW)} ${_number(-pedD)} L ${_number(-halfWidth)} ${_number(-halfDepth)}');
      paths.add('M ${_number(pedW)} ${_number(-pedD)} L ${_number(halfWidth)} ${_number(-halfDepth)}');
      paths.add('M ${_number(pedW)} ${_number(pedD)} L ${_number(halfWidth)} ${_number(halfDepth)}');
      paths.add('M ${_number(-pedW)} ${_number(pedD)} L ${_number(-halfWidth)} ${_number(halfDepth)}');
    } else if (key.contains('truss') || key.contains('ferma')) {
      paths.add('M ${_number(-halfWidth)} 0 L ${_number(halfWidth)} 0');
      paths.add('M 0 ${_number(-halfDepth * 0.8)} L 0 ${_number(halfDepth * 0.8)}');
      paths.add('M ${_number(-halfWidth)} 0 L 0 ${_number(halfDepth * 0.8)} L ${_number(halfWidth)} 0');
      paths.add('M ${_number(-halfWidth * 0.5)} 0 L 0 ${_number(halfDepth * 0.4)} L ${_number(halfWidth * 0.5)} 0');
    } else if (key.contains('downlight') || key.contains('lighting') || key.contains('chiroq')) {
      final r = math.min(halfWidth, halfDepth);
      paths.add('M ${_number(-r * 0.6)} 0 L ${_number(r * 0.6)} 0');
      paths.add('M 0 ${_number(-r * 0.6)} L 0 ${_number(r * 0.6)}');
    } else if (key.contains('arch') || key.contains('cased') || key.contains('portal')) {
      paths.add('M ${_number(-halfWidth)} ${_number(-halfDepth)} L ${_number(-halfWidth)} ${_number(halfDepth)}');
      paths.add('M ${_number(halfWidth)} ${_number(-halfDepth)} L ${_number(halfWidth)} ${_number(halfDepth)}');
      paths.add('M ${_number(-halfWidth)} 0 L ${_number(halfWidth)} 0');
    } else if (key.contains('sofa') || key.contains('couch') || key.contains('divan')) {
      final backD = depth * 0.24;
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, -halfDepth + backD));
      final armW = width * 0.12;
      paths.add(_rectanglePath(-halfWidth, -halfDepth, -halfWidth + armW, halfDepth));
      paths.add(_rectanglePath(halfWidth - armW, -halfDepth, halfWidth, halfDepth));
      final seatX0 = -halfWidth + armW;
      final seatX1 = halfWidth - armW;
      final seatW = seatX1 - seatX0;
      if (width >= 1.8) {
        paths.add('M ${_number(seatX0 + seatW / 3.0)} ${_number(-halfDepth + backD)} L ${_number(seatX0 + seatW / 3.0)} ${_number(halfDepth)}');
        paths.add('M ${_number(seatX0 + seatW * 2.0 / 3.0)} ${_number(-halfDepth + backD)} L ${_number(seatX0 + seatW * 2.0 / 3.0)} ${_number(halfDepth)}');
      } else {
        paths.add('M ${_number(seatX0 + seatW * 0.5)} ${_number(-halfDepth + backD)} L ${_number(seatX0 + seatW * 0.5)} ${_number(halfDepth)}');
      }
    } else if (key.contains('bed') || key.contains('karavot')) {
      final hbD = math.min(0.12, depth * 0.1);
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, -halfDepth + hbD));
      final pD = math.min(0.40, depth * 0.25);
      final pY0 = -halfDepth + hbD + 0.05;
      final pY1 = pY0 + pD;
      if (width >= 1.3) {
        final pGap = math.max(0.04, width * 0.05);
        final pW = (width - pGap * 3.0) * 0.5;
        paths.add(_rectanglePath(-halfWidth + pGap, pY0, -halfWidth + pGap + pW, pY1));
        paths.add(_rectanglePath(halfWidth - pGap - pW, pY0, halfWidth - pGap, pY1));
      } else {
        final pW = width * 0.65;
        paths.add(_rectanglePath(-pW * 0.5, pY0, pW * 0.5, pY1));
      }
      final blanketY = -halfDepth + depth * 0.60;
      paths.add('M ${_number(-halfWidth)} ${_number(blanketY)} L ${_number(halfWidth)} ${_number(blanketY)}');
    } else if (key.contains('table') || key.contains('desk') || key.contains('stol')) {
      final insetX = width * 0.06;
      final insetY = depth * 0.06;
      paths.add(_rectanglePath(-halfWidth + insetX, -halfDepth + insetY, halfWidth - insetX, halfDepth - insetY));
      paths.add('M ${_number(-halfWidth * 0.7)} 0 L ${_number(halfWidth * 0.7)} 0');
    } else if (key.contains('storage') || key.contains('wardrobe') || key.contains('closet') || key.contains('shkaf')) {
      paths.add('M 0 ${_number(-halfDepth)} L 0 ${_number(halfDepth)}');
      paths.add('M ${_number(-halfWidth)} ${_number(-halfDepth)} L ${_number(halfWidth)} ${_number(halfDepth)}');
      paths.add('M ${_number(halfWidth)} ${_number(-halfDepth)} L ${_number(-halfWidth)} ${_number(halfDepth)}');
    } else if (key.contains('toilet') || key.contains('unitaz')) {
      final tankD = depth * 0.32;
      paths.add(_rectanglePath(-halfWidth, -halfDepth, halfWidth, -halfDepth + tankD));
      paths.add('M ${_number(-halfWidth * 0.75)} ${_number(-halfDepth + tankD)} '
          'L ${_number(halfWidth * 0.75)} ${_number(-halfDepth + tankD)} '
          'L ${_number(halfWidth * 0.75)} ${_number(halfDepth - 0.12)} '
          'L ${_number(halfWidth * 0.40)} ${_number(halfDepth)} '
          'L ${_number(-halfWidth * 0.40)} ${_number(halfDepth)} '
          'L ${_number(-halfWidth * 0.75)} ${_number(halfDepth - 0.12)} Z');
    } else if (key.contains('bathtub') || key.contains('vanna')) {
      final tubInX = width * 0.08;
      final tubInY = depth * 0.10;
      paths.add(_rectanglePath(-halfWidth + tubInX, -halfDepth + tubInY, halfWidth - tubInX, halfDepth - tubInY));
      final drainX = -halfWidth + tubInX + 0.18;
      paths.add(_rectanglePath(drainX - 0.04, -0.04, drainX + 0.04, 0.04));
    } else if (key.contains('vanity') || key.contains('sink') || key.contains('umyvalnik')) {
      final basinW = width * 0.55;
      final basinD = depth * 0.50;
      paths.add(_rectanglePath(-basinW * 0.5, -basinD * 0.5, basinW * 0.5, basinD * 0.5));
      paths.add(_rectanglePath(-0.03, -halfDepth + 0.04, 0.03, -halfDepth + 0.10));
    } else {
      switch (category) {
        case FamilyCategory.column:
        case FamilyCategory.structural:
          final crossX = width * 0.22;
          final crossY = depth * 0.22;
          paths.add('M ${_number(-crossX)} ${_number(-halfDepth)} '
              'L ${_number(crossX)} ${_number(-halfDepth)} '
              'L ${_number(crossX)} ${_number(halfDepth)} '
              'L ${_number(-crossX)} ${_number(halfDepth)} Z');
          paths.add('M ${_number(-halfWidth)} ${_number(-crossY)} '
              'L ${_number(halfWidth)} ${_number(-crossY)} '
              'L ${_number(halfWidth)} ${_number(crossY)} '
              'L ${_number(-halfWidth)} ${_number(crossY)} Z');
        case FamilyCategory.furniture:
        case FamilyCategory.casework:
          final insetX = width * 0.08;
          final insetY = depth * 0.12;
          paths.add(_rectanglePath(
            -halfWidth + insetX,
            -halfDepth + insetY,
            halfWidth - insetX,
            halfDepth - insetY,
          ));
          paths.add('M 0 ${_number(-halfDepth + insetY)} '
              'L 0 ${_number(halfDepth - insetY)}');
        case FamilyCategory.stair:
          final calculatedTreads = (depth / 0.28).round().clamp(10, 18);
          for (var index = 1; index < calculatedTreads; index++) {
            final y = -halfDepth + depth * index / calculatedTreads;
            paths.add('M ${_number(-halfWidth)} ${_number(y)} '
                'L ${_number(halfWidth)} ${_number(y)}');
          }
          final walkBottom = -halfDepth + (depth / calculatedTreads) * 0.5;
          final walkTop = halfDepth - (depth / calculatedTreads) * 0.5;
          paths.add('M 0 ${_number(walkBottom)} L 0 ${_number(walkTop)}');
          final arrowSize = math.min(width * 0.15, 0.18);
          paths.add('M ${_number(-arrowSize * 0.6)} ${_number(walkTop - arrowSize)} '
              'L 0 ${_number(walkTop)} '
              'L ${_number(arrowSize * 0.6)} ${_number(walkTop - arrowSize)}');
          final midY = -halfDepth + depth * 0.55;
          final breakOffset = depth * 0.04;
          paths.add('M ${_number(-halfWidth)} ${_number(midY - breakOffset)} '
              'L ${_number(-width * 0.1)} ${_number(midY - breakOffset)} '
              'L ${_number(width * 0.1)} ${_number(midY + breakOffset)} '
              'L ${_number(halfWidth)} ${_number(midY + breakOffset)}');
        case FamilyCategory.door:
        case FamilyCategory.window:
        case FamilyCategory.wallSweep:
        case FamilyCategory.genericModel:
          break;
      }
    }

    final viewBox = '${_number(-halfWidth)} ${_number(-halfDepth)} '
        '${_number(width)} ${_number(depth)}';
    final pathMarkup = paths.map((path) => '<path d="${path.trim()}"/>').join();
    return '<svg viewBox="$viewBox" data-family-category="${category.name}">$pathMarkup</svg>';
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
      while (index < tokens.length) {
        final token = tokens[index++].toUpperCase();
        if (token == 'Z') {
          commands.add(const FamilyPlanSymbolCommand.close());
          continue;
        }
        if (token != 'M' && token != 'L' || index + 1 >= tokens.length) {
          commands.clear();
          break;
        }
        final x = double.tryParse(tokens[index++]);
        final y = double.tryParse(tokens[index++]);
        if (x == null || y == null || !x.isFinite || !y.isFinite) {
          commands.clear();
          break;
        }
        commands.add(FamilyPlanSymbolCommand.point(token, x, y));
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
