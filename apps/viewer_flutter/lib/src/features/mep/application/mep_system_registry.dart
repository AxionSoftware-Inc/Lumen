import '../domain/mep_system_domain.dart';

/// Extensible descriptor for a standardized MEP engineering system.
final class MepSystemDefinition {
  const MepSystemDefinition({
    required this.id,
    required this.name,
    required this.domain,
    required this.colorHex,
    this.aliases = const <String>{},
  });

  final String id;
  final String name;
  final MepSystemDomain domain;
  final String colorHex;
  final Set<String> aliases;
}

/// Self-contained registry of MEP systems (HVAC, Piping, Plumbing, Fire, Elec).
///
/// New project-specific or regional MEP standards can be registered by
/// composing an extended [MepSystemRegistry] without modifying core code.
final class MepSystemRegistry {
  const MepSystemRegistry(this.systems);

  static const List<MepSystemDefinition> standardSystems =
      <MepSystemDefinition>[
    MepSystemDefinition(
      id: 'supply_air',
      name: 'Supply Air (Kiruvchi havo)',
      domain: MepSystemDomain.hvac,
      colorHex: '#38BDF8',
      aliases: <String>{'supply air', 'supply'},
    ),
    MepSystemDefinition(
      id: 'return_air',
      name: 'Return Air (Qaytuvchi havo)',
      domain: MepSystemDomain.hvac,
      colorHex: '#EC4899',
      aliases: <String>{'return air', 'return'},
    ),
    MepSystemDefinition(
      id: 'exhaust_air',
      name: 'Exhaust Air (Chiqaruvchi havo)',
      domain: MepSystemDomain.hvac,
      colorHex: '#10B981',
      aliases: <String>{'exhaust air', 'exhaust'},
    ),
    MepSystemDefinition(
      id: 'domestic_cold_water',
      name: 'Sovuq suv (DCW)',
      domain: MepSystemDomain.plumbing,
      colorHex: '#0284C7',
      aliases: <String>{'domestic cold water', 'cold water'},
    ),
    MepSystemDefinition(
      id: 'domestic_hot_water',
      name: 'Issiq suv (DHW)',
      domain: MepSystemDomain.plumbing,
      colorHex: '#F97316',
      aliases: <String>{'domestic hot water', 'hot water'},
    ),
    MepSystemDefinition(
      id: 'sanitary',
      name: 'Kanalizatsiya (Sanitary)',
      domain: MepSystemDomain.plumbing,
      colorHex: '#84CC16',
      aliases: <String>{'sanitary', 'sewer', 'waste'},
    ),
    MepSystemDefinition(
      id: 'hydronic_supply',
      name: 'Isitish ta\'minoti (Hydronic Supply)',
      domain: MepSystemDomain.piping,
      colorHex: '#DC2626',
      aliases: <String>{'hydronic supply'},
    ),
    MepSystemDefinition(
      id: 'hydronic_return',
      name: 'Isitish qaytishi (Hydronic Return)',
      domain: MepSystemDomain.piping,
      colorHex: '#2563EB',
      aliases: <String>{'hydronic return'},
    ),
    MepSystemDefinition(
      id: 'fire_protection',
      name: "Yong'in o'chirish (Fire Protection)",
      domain: MepSystemDomain.fireProtection,
      colorHex: '#EF4444',
      aliases: <String>{'fire protection wet', 'fire protection', 'sprinkler'},
    ),
    MepSystemDefinition(
      id: 'power_distribution',
      name: 'Elektr ta\'minoti (Power)',
      domain: MepSystemDomain.electrical,
      colorHex: '#EA580C',
      aliases: <String>{
        'power',
        'powercircuit',
        'power distribution',
        'panel',
        'switchboard',
        'electrical',
      },
    ),
    MepSystemDefinition(
      id: 'lighting',
      name: 'Yoritish (Lighting)',
      domain: MepSystemDomain.electrical,
      colorHex: '#FACC15',
      aliases: <String>{'lighting', 'luminaire'},
    ),
    MepSystemDefinition(
      id: 'cable_tray_conduit',
      name: 'Kabel lotok va trubalar',
      domain: MepSystemDomain.electrical,
      colorHex: '#D97706',
      aliases: <String>{'cable tray', 'cable_tray', 'conduit'},
    ),
    MepSystemDefinition(
      id: 'low_voltage',
      name: 'Zaif tok (Data / Telecom / Security)',
      domain: MepSystemDomain.electrical,
      colorHex: '#7C3AED',
      aliases: <String>{
        'data',
        'comm',
        'communication',
        'security',
        'telephone',
        'nursecall',
        'nurse call',
        'low voltage',
        'controls',
      },
    ),
    MepSystemDefinition(
      id: 'fire_alarm',
      name: 'Yong\'in signalizatsiyasi (Fire Alarm)',
      domain: MepSystemDomain.fireProtection,
      colorHex: '#EF4444',
      aliases: <String>{'fire alarm', 'firealarm'},
    ),
  ];

  static const MepSystemRegistry standard =
      MepSystemRegistry(standardSystems);

  MepSystemDefinition? match(String? classificationOrName) {
    if (classificationOrName == null) return null;
    final needle = classificationOrName.trim().toLowerCase();
    if (needle.isEmpty) return null;
    for (final system in systems) {
      if (system.id == needle || system.name.toLowerCase() == needle) {
        return system;
      }
      for (final alias in system.aliases) {
        if (needle.contains(alias)) return system;
      }
    }
    return null;
  }

  final List<MepSystemDefinition> systems;
}
