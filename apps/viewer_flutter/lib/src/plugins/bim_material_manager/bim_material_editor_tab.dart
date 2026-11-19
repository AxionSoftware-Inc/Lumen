// ignore_for_file: invalid_use_of_protected_member

part of 'bim_material_manager_dialog.dart';

extension _BimMaterialManagerEditorPart on _BimMaterialManagerDialogState {
  // =========================================================================
  // TAB 2: Yangi Yaratish & Tahrirlash (Live Editor with Sub-Tabs)
  // =========================================================================
  Widget _buildEditorTab(ThemeData theme) {
    final colors = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Left Panel: Realtime Visual Surface Preview & Identity
        SizedBox(
          width: 270,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: 0.25),
              border: Border(right: BorderSide(color: colors.outlineVariant)),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Real-Vaqt Namunasi (Live Preview):',
                    style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),

                  // Large Surface Preview Box
                  SizedBox(
                    height: 140,
                    child: BimMaterialPreviewWidget(
                      material: _selectedMaterial,
                      height: 140,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Material Name
                  TextField(
                    controller: _nameController,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                    decoration: const InputDecoration(
                      labelText: 'Material nomi',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (val) {
                      _selectedMaterial = _selectedMaterial.copyWith(name: val);
                      _saveCurrentMaterial();
                    },
                  ),
                  const SizedBox(height: 8),

                  // Discipline Dropdown
                  DropdownButtonFormField<BimMaterialDiscipline>(
                    isExpanded: true,
                    value: _selectedMaterial.discipline,
                    decoration: const InputDecoration(
                      labelText: 'Soha (Discipline)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: BimMaterialDiscipline.values.map((d) {
                      return DropdownMenuItem(
                        value: d,
                        child: Text(d.name.toUpperCase()),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _selectedMaterial = _selectedMaterial.copyWith(discipline: val);
                          _saveCurrentMaterial();
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 8),

                  // Category Dropdown
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    value: _registry.getAllCategories().contains(_selectedMaterial.category)
                        ? _selectedMaterial.category
                        : _registry.getAllCategories().first,
                    decoration: const InputDecoration(
                      labelText: 'Kategoriya',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: _registry.getAllCategories().map((cat) {
                      return DropdownMenuItem(value: cat, child: Text(cat));
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _selectedMaterial = _selectedMaterial.copyWith(category: val);
                          _saveCurrentMaterial();
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.copy, size: 13),
                          label: const Text('Dublikat', style: TextStyle(fontSize: 10.5)),
                          onPressed: () => _duplicateMaterial(_selectedMaterial),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.delete_outline, size: 13, color: Colors.red),
                          label: const Text('O‘chirish', style: TextStyle(fontSize: 10.5, color: Colors.red)),
                          onPressed: () => _deleteMaterial(_selectedMaterial),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),

        // Right Panel: 4 Sub-Tabs for complete parameter controls
        Expanded(
          child: Column(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border(bottom: BorderSide(color: colors.outlineVariant)),
                ),
                child: TabBar(
                  controller: _editorSubTabController,
                  isScrollable: true,
                  labelStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                  unselectedLabelStyle: const TextStyle(fontSize: 11.5),
                  tabs: const [
                    Tab(text: 'Grafika & Naqsh (Hatch)'),
                    Tab(text: 'Fizik & Issiqlik'),
                    Tab(text: 'Identifikatsiya & Smeta'),
                    Tab(text: 'Qo‘llanish (Usage)'),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _editorSubTabController,
                  children: [
                    _buildGraphicsTab(theme),
                    _buildThermalTab(theme),
                    _buildIdentityTab(theme),
                    _buildUsageTab(theme),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGraphicsTab(ThemeData theme) {
    final colors = theme.colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Surface Color Palette
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Asosiy sirt rangi (Surface Color):',
                  style: theme.textTheme.labelMedium),
              Text(
                '#${_selectedMaterial.color.toARGB32().toRadixString(16).toUpperCase().padLeft(8, '0').substring(2)}',
                style: const TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: kArchitecturalColorPalette.map((item) {
                final isSelected =
                    _selectedMaterial.color.toARGB32() == item.color.toARGB32();
                return Tooltip(
                  message: item.name,
                  child: InkWell(
                    onTap: () {
                      setState(() {
                        _selectedMaterial =
                            _selectedMaterial.copyWith(color: item.color);
                        _saveCurrentMaterial();
                      });
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 28,
                      height: 28,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: item.color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected
                              ? colors.primary
                              : const Color(0x44888888),
                          width: isSelected ? 2.5 : 1.0,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),

          // 2. Opacity Slider
          Row(
            children: [
              Text('Shaffoflik (Opacity):', style: theme.textTheme.bodySmall),
              Expanded(
                child: Slider(
                  value: _selectedMaterial.opacity.clamp(0.05, 1.0),
                  min: 0.05,
                  max: 1.0,
                  divisions: 19,
                  label: '${(_selectedMaterial.opacity * 100).round()}%',
                  onChanged: (val) {
                    setState(() {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(opacity: val);
                      _saveCurrentMaterial();
                    });
                  },
                ),
              ),
              Text(
                '${(_selectedMaterial.opacity * 100).round()}%',
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
            ],
          ),
          const Divider(height: 20),

          // 3. Pattern / Hatching Type Dropdown
          Text('Arxitektura shtrixi / Naqsh turi (Hatch Pattern):',
              style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          DropdownButtonFormField<ArchitecturalPatternType>(
            isExpanded: true,
            value: _selectedMaterial.patternType,
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            items: ArchitecturalPatternType.values.map((pt) {
              return DropdownMenuItem(
                value: pt,
                child: Row(
                  children: [
                    Icon(pt.icon, size: 16),
                    const SizedBox(width: 8),
                    Text(pt.label, style: const TextStyle(fontSize: 12)),
                  ],
                ),
              );
            }).toList(),
            onChanged: (val) {
              if (val != null) {
                setState(() {
                  _selectedMaterial =
                      _selectedMaterial.copyWith(patternType: val);
                  _saveCurrentMaterial();
                });
              }
            },
          ),

          if (_selectedMaterial.patternType != ArchitecturalPatternType.none) ...[
            const SizedBox(height: 12),

            // Pattern Color Row
            Row(
              children: [
                const Text('Naqsh rangi:', style: TextStyle(fontSize: 11.5)),
                const SizedBox(width: 8),
                ActionChip(
                  avatar: _selectedMaterial.patternColor == null
                      ? const Icon(Icons.check, size: 13)
                      : null,
                  label: const Text('Avto kontrast', style: TextStyle(fontSize: 10)),
                  onPressed: () {
                    setState(() {
                      _selectedMaterial = _selectedMaterial.copyWith(patternColor: null);
                      _saveCurrentMaterial();
                    });
                  },
                ),
                const SizedBox(width: 6),
                ..._BimMaterialManagerDialogState._kPatternColors.map((c) {
                  final isSel = _selectedMaterial.patternColor?.toARGB32() == c.toARGB32();
                  return InkWell(
                    onTap: () {
                      setState(() {
                        _selectedMaterial = _selectedMaterial.copyWith(patternColor: c);
                        _saveCurrentMaterial();
                      });
                    },
                    borderRadius: BorderRadius.circular(11),
                    child: Container(
                      width: 22,
                      height: 22,
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSel ? colors.primary : Colors.black26,
                          width: isSel ? 2.5 : 1.0,
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
            const SizedBox(height: 10),

            // Pattern Angle Rotation Slider & Quick Presets
            Row(
              children: [
                Text('Burchak (${_selectedMaterial.patternAngle.round()}°):',
                    style: const TextStyle(fontSize: 11.5)),
                Expanded(
                  child: Slider(
                    value: _selectedMaterial.patternAngle.clamp(0.0, 180.0),
                    min: 0.0,
                    max: 180.0,
                    divisions: 36,
                    label: '${_selectedMaterial.patternAngle.round()}°',
                    onChanged: (val) {
                      setState(() {
                        _selectedMaterial =
                            _selectedMaterial.copyWith(patternAngle: val);
                        _saveCurrentMaterial();
                      });
                    },
                  ),
                ),
                ...[0, 45, 90, 135].map((angle) {
                  return Padding(
                    padding: const EdgeInsets.only(left: 3),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                      ),
                      onPressed: () {
                        setState(() {
                          _selectedMaterial = _selectedMaterial.copyWith(
                              patternAngle: angle.toDouble());
                          _saveCurrentMaterial();
                        });
                      },
                      child: Text('$angle°', style: const TextStyle(fontSize: 10)),
                    ),
                  );
                }),
              ],
            ),

            // Pattern Scale Slider
            Row(
              children: [
                Text('Naqsh zichligi (Scale): ${_selectedMaterial.patternScale.toStringAsFixed(1)}x',
                    style: theme.textTheme.bodySmall),
                Expanded(
                  child: Slider(
                    value: _selectedMaterial.patternScale.clamp(0.4, 2.5),
                    min: 0.4,
                    max: 2.5,
                    divisions: 14,
                    label: '${_selectedMaterial.patternScale.toStringAsFixed(1)}x',
                    onChanged: (val) {
                      setState(() {
                        _selectedMaterial =
                            _selectedMaterial.copyWith(patternScale: val);
                        _saveCurrentMaterial();
                      });
                    },
                  ),
                ),
              ],
            ),
          ],
          const Divider(height: 20),

          // PBR Roughness & Metallic
          Row(
            children: [
              const SizedBox(
                width: 120,
                child: Text('G‘adir-budurlik:', style: TextStyle(fontSize: 11)),
              ),
              Expanded(
                child: Slider(
                  value: _selectedMaterial.roughness.clamp(0.0, 1.0),
                  min: 0.0,
                  max: 1.0,
                  divisions: 10,
                  onChanged: (val) {
                    setState(() {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(roughness: val);
                      _saveCurrentMaterial();
                    });
                  },
                ),
              ),
              Text(_selectedMaterial.roughness.toStringAsFixed(1),
                  style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace')),
            ],
          ),
          Row(
            children: [
              const SizedBox(
                width: 120,
                child: Text('Metallik (Metallic):', style: TextStyle(fontSize: 11)),
              ),
              Expanded(
                child: Slider(
                  value: _selectedMaterial.metallic.clamp(0.0, 1.0),
                  min: 0.0,
                  max: 1.0,
                  divisions: 10,
                  onChanged: (val) {
                    setState(() {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(metallic: val);
                      _saveCurrentMaterial();
                    });
                  },
                ),
              ),
              Text(_selectedMaterial.metallic.toStringAsFixed(1),
                  style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildThermalTab(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _densityController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Zichligi (Density, kg/m³)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final d = double.tryParse(val);
                    if (d != null && d > 0) {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(densityKgM3: d);
                      _saveCurrentMaterial();
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _thermalController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Issiqlik o‘tkazuvchanligi (λ, W/m·K)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final t = double.tryParse(val);
                    if (t != null && t > 0) {
                      _selectedMaterial = _selectedMaterial.copyWith(
                          thermalConductivityW_mK: t);
                      _saveCurrentMaterial();
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _compressiveStrengthController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Siqilish mustahkamligi (f_ck, MPa)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final s = double.tryParse(val);
                    _selectedMaterial =
                        _selectedMaterial.copyWith(compressiveStrengthMpa: s);
                    _saveCurrentMaterial();
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _elasticModulusController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Elastiklik moduli (E, GPa)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final e = double.tryParse(val);
                    _selectedMaterial =
                        _selectedMaterial.copyWith(elasticModulusGpa: e);
                    _saveCurrentMaterial();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          TextField(
            controller: _fireRatingController,
            decoration: const InputDecoration(
              labelText: 'Yong‘inga chidamlilik klassi (Fire Resistance)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (val) {
              _selectedMaterial =
                  _selectedMaterial.copyWith(fireResistanceClass: val);
              _saveCurrentMaterial();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildIdentityTab(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _manufacturerController,
                  decoration: const InputDecoration(
                    labelText: 'Ishlab chiqaruvchi (Brand / Manufacturer)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    _selectedMaterial =
                        _selectedMaterial.copyWith(manufacturer: val);
                    _saveCurrentMaterial();
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _mepSystemTypeController,
                  decoration: const InputDecoration(
                    labelText: 'MEP Tizim turi (System Type)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    _selectedMaterial =
                        _selectedMaterial.copyWith(mepSystemType: val);
                    _saveCurrentMaterial();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _costController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Smeta narxi (so‘m/${_selectedMaterial.unitType})',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final c = double.tryParse(val);
                    if (c != null) {
                      _selectedMaterial =
                          _selectedMaterial.copyWith(costPerUnit: c);
                      _saveCurrentMaterial();
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _nominalDiameterController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Nominal diametr (Ø, mm)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (val) {
                    final dia = double.tryParse(val);
                    _selectedMaterial =
                        _selectedMaterial.copyWith(nominalDiameterMm: dia);
                    _saveCurrentMaterial();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          TextField(
            controller: _descriptionController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Tavsif va spetsifikatsiya izohlari',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (val) {
              _selectedMaterial =
                  _selectedMaterial.copyWith(description: val);
              _saveCurrentMaterial();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildUsageTab(ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Materialdan foydalanuvchi konstruksiyalar:',
            style:
                theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                _usageRow('Devor konstruksiyalari (Wall assemblies):',
                    '3 ta devor turida'),
                const Divider(height: 12),
                _usageRow('Pol va plitalar (Floor & slabs):',
                    '1 ta pol turida'),
                const Divider(height: 12),
                _usageRow('MEP Quvurlar va havovodlar:',
                    'Trassa elementlarida integratsiyalashgan'),
                const Divider(height: 12),
                _usageRow('Parametrik Family instancelar:',
                    '2 ta instanceda bog‘langan'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _usageRow(String title, String count) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(title, style: const TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 8),
        Text(count,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
