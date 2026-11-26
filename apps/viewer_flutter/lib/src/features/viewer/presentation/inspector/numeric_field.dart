import 'package:flutter/material.dart';

/// Compact numeric text input with auto-select on tap and commit on focus loss.
class NumericField extends StatelessWidget {
  const NumericField({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.onEditingComplete,
  });

  final String label;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback? onEditingComplete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: controller,
        maxLines: 1,
        textInputAction: TextInputAction.done,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 13),
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onTap: () {
          if (controller.text.isNotEmpty) {
            controller.selection = TextSelection(
              baseOffset: 0,
              extentOffset: controller.text.length,
            );
          }
        },
        onChanged: onChanged,
        onEditingComplete: onEditingComplete,
        onTapOutside:
            onEditingComplete == null ? null : (_) => onEditingComplete!(),
      ),
    );
  }
}
