import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../theme/app_colors.dart';
import 'vehicle_card.dart' show VehicleCartoonAvatar;

/// Home screen, for guests and customers with no vehicle saved yet:
/// "What do you ride?  Car · Bike". The choice decides which packages
/// Home shows. Once a vehicle is added, Home shows the normal vehicle card
/// instead.
///
/// [value] is 'car' | 'bike'.
class RidePickerCard extends StatelessWidget {
  const RidePickerCard({
    super.key,
    required this.value,
    required this.onChanged,
    required this.onAddVehicle,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final VoidCallback onAddVehicle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 18),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceRaised,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.line),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 16, offset: const Offset(0, 6)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'What do you ride?',
            style: GoogleFonts.manrope(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.txt),
          ),
          const SizedBox(height: 2),
          Text(
            "We'll show the right services.",
            style: GoogleFonts.manrope(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.mut),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _option('car', 'Car', const VehicleCartoonAvatar(isBike: false, size: 44)),
              const SizedBox(width: 8),
              const SizedBox(width: 10),
              _option('bike', 'Bike / Scooter', const VehicleCartoonAvatar(isBike: true, size: 44)),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onAddVehicle,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.accent,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              ),
              icon: const Icon(Symbols.add_circle, size: 20),
              label: Text(
                'Add your vehicle',
                style: GoogleFonts.manrope(fontSize: 14.5, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _option(String key, String label, Widget art) {
    final selected = value == key;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: GestureDetector(
          onTap: () => onChanged(key),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: BoxDecoration(
              color: selected ? AppColors.accent.withOpacity(0.12) : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? AppColors.accent : AppColors.line,
                width: selected ? 1.6 : 1.2,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(fit: BoxFit.scaleDown, child: art),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: GoogleFonts.manrope(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.txt,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
