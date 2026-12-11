enum ProjectScheduleKind {
  rooms('Xonalar'),
  quantities('Miqdor va materiallar'),
  doors('Eshiklar'),
  windows('Derazalar'),
  walls('Devorlar');

  const ProjectScheduleKind(this.label);
  final String label;
}
