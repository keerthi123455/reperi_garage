import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/vehicle_catalog.dart';
import '../theme/app_colors.dart';

/// What the customer picked in the vehicle sheet. [number] is saved without
/// spaces ("KA05NH3827").
class VehicleFormResult {
  const VehicleFormResult({
    required this.vehicleType,
    required this.brand,
    required this.model,
    required this.number,
  });

  final String vehicleType; // 'four_wheeler' | 'two_wheeler'
  final String brand;
  final String model;
  final String number;

  /// The columns of the `vehicles` table this sheet fills.
  Map<String, dynamic> toRow() => {
        'vehicle_type': vehicleType,
        'car_brand': brand,
        'car_model': model,
        'car_number': number,
      };
}

/// Saves the vehicle. Return null when it worked, or a short message to
/// show inside the sheet when it didn't (the sheet stays open to retry).
typedef VehicleSaver = Future<String?> Function(VehicleFormResult result);

/// The "Add vehicle" / "Edit vehicle" sheet: 3 quick steps —
/// brand (tap a tile) → model (tap a chip) → number plate.
///
/// Pass [existing] (a `vehicles` row) to edit; it opens on the number step
/// with everything filled in, and "Change" goes back to brand or model.
/// [onSave] does the database write. Returns the result when saved, or null
/// when the sheet was closed — callers should still refresh after a save
/// that happened (the customer can swipe the sheet away mid-save).
Future<VehicleFormResult?> showVehicleFormSheet(
  BuildContext context, {
  Map<String, dynamic>? existing,
  String initialType = VehicleCatalog.car,
  required VehicleSaver onSave,
}) {
  return showModalBottomSheet<VehicleFormResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _VehicleFormSheet(
      existing: existing,
      initialType: initialType,
      onSave: onSave,
    ),
  );
}

class _VehicleFormSheet extends StatefulWidget {
  const _VehicleFormSheet({
    required this.existing,
    required this.initialType,
    required this.onSave,
  });

  final Map<String, dynamic>? existing;
  final String initialType;
  final VehicleSaver onSave;

  @override
  State<_VehicleFormSheet> createState() => _VehicleFormSheetState();
}

class _VehicleFormSheetState extends State<_VehicleFormSheet> {
  static const List<String> _stepLabels = ['Brand', 'Model', 'Number'];
  static const Color _plateInk = Color(0xFF12100B);
  static const Color _plateBlue = Color(0xFF1F4AA8);
  static const Color _okGreen = Color(0xFF2E7D46);

  late String _type;
  String? _brand;
  String? _model;
  int _step = 0;
  int _entryStep = 0; // back from here closes the sheet

  bool _showAllBrands = false;
  bool _typingBrand = false;
  bool _typingModel = false;
  String? _customError;

  final _search = TextEditingController();
  final _brandCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _plateCtrl = TextEditingController();
  final _plateFocus = FocusNode();
  bool _plateTouched = false;

  bool _saving = false;
  bool _success = false;
  String? _error;

  bool get _isEdit => widget.existing != null;
  bool get _isBike => _type == VehicleCatalog.bike;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    final rawType = (ex?['vehicle_type'] ?? widget.initialType).toString();
    _type = rawType == VehicleCatalog.bike ? VehicleCatalog.bike : VehicleCatalog.car;
    if (ex != null) {
      final brand = (ex['car_brand'] ?? '').toString().trim();
      final model = (ex['car_model'] ?? '').toString().trim();
      if (brand.isNotEmpty) _brand = VehicleCatalog.canonicalBrand(_type, brand);
      if (model.isNotEmpty) _model = model;
      _plateCtrl.text = PlateNumber.format((ex['car_number'] ?? '').toString());
      _step = _brand == null ? 0 : (_model == null ? 1 : 2);
      _entryStep = _step;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _brandCtrl.dispose();
    _modelCtrl.dispose();
    _plateCtrl.dispose();
    _plateFocus.dispose();
    super.dispose();
  }

  // ── Moving between steps ──────────────────────────────────────────────

  void _goTo(int step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = step.clamp(0, 2);
      _search.clear();
      _typingBrand = false;
      _typingModel = false;
      _customError = null;
      _error = null;
    });
  }

  void _pickType(String type) {
    if (type == _type || _saving) return;
    HapticFeedback.selectionClick();
    setState(() {
      _type = type;
      _brand = null;
      _model = null;
      _showAllBrands = false;
      _typingBrand = false;
      _search.clear();
    });
  }

  void _pickBrand(String brand) {
    final b = brand.trim();
    if (b.isEmpty) return;
    HapticFeedback.selectionClick();
    if (b != _brand) _model = null;
    _brand = b;
    _goTo(1);
  }

  void _pickModel(String model) {
    final m = model.trim();
    if (m.isEmpty) return;
    HapticFeedback.selectionClick();
    _model = m;
    _goTo(2);
    // New vehicle: open the keyboard on the plate once the step has slid in.
    if (_plateCtrl.text.isEmpty) {
      Future.delayed(const Duration(milliseconds: 320), () {
        if (mounted && _step == 2) _plateFocus.requestFocus();
      });
    }
  }

  void _submitCustom({required bool brand}) {
    final text = (brand ? _brandCtrl : _modelCtrl).text.trim();
    if (text.isEmpty) {
      setState(() => _customError = brand ? 'Type the brand name' : 'Type the model name');
      return;
    }
    if (brand) {
      _pickBrand(VehicleCatalog.canonicalBrand(_type, text));
    } else {
      _pickModel(text);
    }
  }

  Future<void> _save() async {
    if (_saving || _success) return;
    final brand = _brand;
    final model = _model;
    if (brand == null || brand.isEmpty) {
      _goTo(0);
      return;
    }
    if (model == null || model.isEmpty) {
      _goTo(1);
      return;
    }

    final number = PlateNumber.compact(_plateCtrl.text);
    if (!PlateNumber.isValid(number)) {
      HapticFeedback.mediumImpact();
      setState(() => _plateTouched = true);
      _plateFocus.requestFocus();
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });

    final result = VehicleFormResult(vehicleType: _type, brand: brand, model: model, number: number);
    String? error;
    try {
      error = await widget.onSave(result);
    } catch (_) {
      error = "Couldn't save your vehicle. Please try again.";
    }
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _saving = false;
        _error = error;
      });
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _saving = false;
      _success = true;
    });
    // Let the tick register before the sheet closes.
    await Future.delayed(const Duration(milliseconds: 550));
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isCurrent) Navigator.of(context).pop(result);
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    final room = mq.size.height - keyboard - mq.padding.top - 12;
    final height = math.max(0.0, math.min(math.min(mq.size.height * 0.86, 720.0), room));

    return PopScope(
      canPop: _step <= _entryStep && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving && _step > _entryStep) _goTo(_step - 1);
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.25,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: AppColors.line,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  _header(),
                  _progress(),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(anim),
                          child: child,
                        ),
                      ),
                      child: KeyedSubtree(
                        key: ValueKey('step-$_step-$_typingBrand-$_typingModel'),
                        child: switch (_step) {
                          0 => _brandStep(),
                          1 => _modelStep(),
                          _ => _numberStep(),
                        },
                      ),
                    ),
                  ),
                  if (_step == 2) _footer(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final title = switch (_step) {
      0 => _isEdit ? 'Edit vehicle' : 'Add your vehicle',
      1 => 'Choose model',
      _ => 'Number plate',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
      child: Row(
        children: [
          SizedBox(
            width: 48,
            height: 48,
            child: _step > 0
                ? IconButton(
                    tooltip: 'Back',
                    onPressed: _saving ? null : () => _goTo(_step - 1),
                    icon: Icon(Icons.arrow_back_rounded, color: AppColors.txt),
                  )
                : null,
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: AppColors.txt),
            ),
          ),
          SizedBox(
            width: 48,
            height: 48,
            child: IconButton(
              tooltip: 'Close',
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              icon: Icon(Icons.close_rounded, color: AppColors.mut),
            ),
          ),
        ],
      ),
    );
  }

  Widget _progress() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 22, 2),
      child: Column(
        children: [
          Row(
            children: [
              for (int i = 0; i < 3; i++)
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 260),
                    height: 4,
                    margin: EdgeInsets.only(right: i < 2 ? 6 : 0),
                    decoration: BoxDecoration(
                      color: i <= _step ? AppColors.accent : AppColors.line,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (int i = 0; i < 3; i++)
                Expanded(
                  child: Text(
                    _stepLabels[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: i == _step ? FontWeight.w800 : FontWeight.w600,
                      color: i == _step ? AppColors.txt : AppColors.mut,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Step 1: brand ─────────────────────────────────────────────────────

  Widget _brandStep() {
    final query = _search.text.trim();
    final q = query.toLowerCase();
    final all = VehicleCatalog.allBrands(_type);
    final matches = q.isEmpty ? const <String>[] : all.where((b) => b.toLowerCase().contains(q)).toList();
    final noMatch = q.isNotEmpty && matches.isEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        _typeSwitch(),
        const SizedBox(height: 16),
        if (_typingBrand)
          ..._customEntry(
            controller: _brandCtrl,
            label: 'Brand name',
            hint: _isBike ? 'Bike brand' : 'Car brand',
            onBack: () => setState(() {
              _typingBrand = false;
              _customError = null;
            }),
            onDone: () => _submitCustom(brand: true),
          )
        else ...[
          _searchBox(hint: 'Search brand'),
          const SizedBox(height: 16),
          if (q.isNotEmpty) ...[
            if (noMatch) _note('"$query" isn\'t in our list. You can still use it.'),
            if (!noMatch) _brandGrid(matches),
          ] else ...[
            _label('Popular'),
            _brandGrid(
              VehicleCatalog.popularBrands(_type),
              trailing: _showAllBrands ? null : _allBrandsTile(),
            ),
            if (_showAllBrands) ...[
              const SizedBox(height: 20),
              _label('All brands'),
              _brandGrid(all),
            ],
          ],
          const SizedBox(height: 16),
          _dashedButton(
            icon: noMatch ? Icons.check_rounded : Icons.edit_outlined,
            label: noMatch ? 'Use "$query"' : 'Other brand',
            onTap: () {
              if (noMatch) {
                _pickBrand(VehicleCatalog.canonicalBrand(_type, query));
              } else {
                setState(() {
                  _typingBrand = true;
                  _brandCtrl.text = query;
                  _customError = null;
                });
              }
            },
          ),
        ],
      ],
    );
  }

  Widget _typeSwitch() {
    Widget option(String type, IconData icon, String label) {
      final on = _type == type;
      return Expanded(
        child: GestureDetector(
          onTap: () => _pickType(type),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: on ? AppColors.surfaceRaised : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: on ? AppColors.accent : Colors.transparent, width: 1.6),
            ),
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: on ? AppColors.txt : AppColors.mut),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: on ? AppColors.txt : AppColors.mut,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          option(VehicleCatalog.car, Icons.directions_car_rounded, 'Car'),
          const SizedBox(width: 4),
          option(VehicleCatalog.bike, Icons.two_wheeler_rounded, 'Bike / Scooter'),
        ],
      ),
    );
  }

  /// 3 tiles a row (2 on very narrow phones). Tiles grow with their text,
  /// so long names or big system fonts never overflow.
  Widget _brandGrid(List<String> brands, {Widget? trailing}) {
    return LayoutBuilder(
      builder: (context, c) {
        const gap = 10.0;
        final cols = c.maxWidth < 300 ? 2 : 3;
        final width = ((c.maxWidth - gap * (cols - 1)) / cols).floorToDouble();
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final b in brands) SizedBox(width: width, child: _brandTile(b)),
            if (trailing != null) SizedBox(width: width, child: trailing),
          ],
        );
      },
    );
  }

  Widget _brandTile(String brand) {
    final on = brand == _brand;
    return _Tappable(
      onTap: () => _pickBrand(brand),
      color: on ? AppColors.accent.withOpacity(0.16) : AppColors.surfaceSunken,
      borderColor: on ? AppColors.accent : Colors.transparent,
      radius: 16,
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        alignment: Alignment.center,
        child: Text(
          brand,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.txt),
        ),
      ),
    );
  }

  Widget _allBrandsTile() {
    return _Tappable(
      onTap: () => setState(() => _showAllBrands = true),
      color: Colors.transparent,
      borderColor: AppColors.line,
      radius: 16,
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.expand_more_rounded, size: 20, color: AppColors.txt),
            Text(
              'All brands',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.txt),
            ),
          ],
        ),
      ),
    );
  }

  // ── Step 2: model ─────────────────────────────────────────────────────

  Widget _modelStep() {
    final brand = _brand ?? '';
    final models = VehicleCatalog.models(_type, brand);
    final typing = _typingModel || models.isEmpty;
    final query = _search.text.trim();
    final q = query.toLowerCase();
    final shown = q.isEmpty ? models : models.where((m) => m.toLowerCase().contains(q)).toList();
    final noMatch = q.isNotEmpty && shown.isEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        _crumb(
          icon: _isBike ? Icons.two_wheeler_rounded : Icons.directions_car_rounded,
          text: '${_isBike ? 'Bike' : 'Car'} · $brand',
          onChange: () => _goTo(0),
        ),
        const SizedBox(height: 16),
        if (typing)
          ..._customEntry(
            controller: _modelCtrl,
            label: models.isEmpty ? 'Which $brand model?' : 'Type your model',
            hint: 'Model name',
            onBack: models.isEmpty
                ? null
                : () => setState(() {
                      _typingModel = false;
                      _customError = null;
                    }),
            onDone: () => _submitCustom(brand: false),
          )
        else ...[
          _searchBox(hint: 'Search $brand models'),
          const SizedBox(height: 16),
          if (noMatch) _note('"$query" isn\'t in our list. You can still use it.'),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            children: [for (final m in shown) _modelChip(m)],
          ),
          const SizedBox(height: 20),
          _dashedButton(
            icon: noMatch ? Icons.check_rounded : Icons.edit_outlined,
            label: noMatch ? 'Use "$query"' : "My model isn't listed",
            onTap: () {
              if (noMatch) {
                _pickModel(query);
              } else {
                setState(() {
                  _typingModel = true;
                  _modelCtrl.text = query;
                  _customError = null;
                });
              }
            },
          ),
        ],
      ],
    );
  }

  Widget _modelChip(String model) {
    final on = model.toLowerCase() == (_model ?? '').toLowerCase();
    return _Tappable(
      onTap: () => _pickModel(model),
      color: on ? AppColors.accent : AppColors.surfaceSunken,
      borderColor: on ? AppColors.accent : Colors.transparent,
      radius: 30,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Text(
          model,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: on ? AppColors.onAccentDark : AppColors.txt,
          ),
        ),
      ),
    );
  }

  // ── Step 3: number plate ──────────────────────────────────────────────

  Widget _numberStep() {
    final valid = PlateNumber.isValid(_plateCtrl.text);
    final showError = _plateTouched && !valid;
    final name = '${_brand ?? ''} ${_model ?? ''}'.trim();

    final Widget hint;
    if (showError) {
      hint = Text(
        'Enter a number like KA 05 NH 3827',
        key: const ValueKey('plate-error'),
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.red.shade400),
      );
    } else if (valid) {
      hint = Row(
        key: const ValueKey('plate-ok'),
        children: [
          const Icon(Icons.check_circle_rounded, size: 16, color: _okGreen),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Looks right',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _okGreen.withOpacity(0.95)),
            ),
          ),
        ],
      );
    } else {
      hint = Text(
        'Type it as it is on your number plate. Spaces are added for you.',
        key: const ValueKey('plate-help'),
        style: TextStyle(fontSize: 13, color: AppColors.mut),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        _crumb(
          icon: _isBike ? Icons.two_wheeler_rounded : Icons.directions_car_rounded,
          text: name.isEmpty ? (_isBike ? 'Your bike' : 'Your car') : name,
          onChange: () => _goTo(1),
        ),
        const SizedBox(height: 24),
        _label(_isBike ? 'Bike number' : 'Car number'),
        _plateField(showError),
        const SizedBox(height: 10),
        AnimatedSwitcher(duration: const Duration(milliseconds: 180), child: hint),
      ],
    );
  }

  /// Looks like a real Indian plate (white, dark border, blue IND strip).
  Widget _plateField(bool error) {
    return LayoutBuilder(
      builder: (context, c) {
        final fontSize = ((c.maxWidth - 60) / 10.5).clamp(17.0, 26.0);
        return Container(
          height: 66,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: error ? Colors.red.shade400 : _plateInk, width: 2.2),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                color: _plateBlue,
                alignment: Alignment.bottomCenter,
                padding: const EdgeInsets.only(bottom: 9),
                child: const Text(
                  'IND',
                  style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _plateCtrl,
                  focusNode: _plateFocus,
                  textAlign: TextAlign.center,
                  textCapitalization: TextCapitalization.characters,
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.done,
                  autocorrect: false,
                  enableSuggestions: false,
                  inputFormatters: [_PlateFormatter()],
                  cursorColor: _plateInk,
                  style: TextStyle(
                    color: _plateInk,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.5,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isCollapsed: true,
                    hintText: 'KA 05 NH 3827',
                    hintStyle: TextStyle(
                      color: _plateInk.withOpacity(0.25),
                      fontSize: fontSize,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.5,
                    ),
                  ),
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _save(),
                ),
              ),
              const SizedBox(width: 12),
            ],
          ),
        );
      },
    );
  }

  Widget _footer() {
    final label = _isEdit ? 'Save changes' : 'Save vehicle';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_error != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.red.withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline_rounded, color: Colors.red.shade400, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _error!,
                      style: TextStyle(color: Colors.red.shade400, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          GestureDetector(
            onTap: _saving || _success ? null : _save,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: double.infinity,
              height: 56,
              decoration: BoxDecoration(
                color: _success
                    ? Colors.green.shade600
                    : (_saving ? AppColors.accent.withOpacity(0.6) : AppColors.accent),
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: _success
                    ? const Icon(Icons.check_rounded, key: ValueKey('ok'), color: Colors.white, size: 28)
                    : _saving
                        ? const SizedBox(
                            key: ValueKey('busy'),
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(color: AppColors.onAccentDark, strokeWidth: 2.5),
                          )
                        : FittedBox(
                            key: const ValueKey('label'),
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              maxLines: 1,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: AppColors.onAccentDark,
                              ),
                            ),
                          ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Small shared pieces ───────────────────────────────────────────────

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 10),
        child: Text(
          text,
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.mut),
        ),
      );

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: TextStyle(fontSize: 13.5, color: AppColors.mut)),
      );

  Widget _searchBox({required String hint}) {
    return TextField(
      controller: _search,
      textInputAction: TextInputAction.search,
      textCapitalization: TextCapitalization.words,
      autocorrect: false,
      onChanged: (_) => setState(() {}),
      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.txt),
      cursorColor: AppColors.accent,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: AppColors.mut, fontWeight: FontWeight.w500),
        prefixIcon: Icon(Icons.search_rounded, color: AppColors.mut),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear',
                icon: Icon(Icons.close_rounded, color: AppColors.mut, size: 20),
                onPressed: () => setState(_search.clear),
              ),
        filled: true,
        fillColor: AppColors.surfaceSunken,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.accent, width: 1.4),
        ),
      ),
    );
  }

  Widget _crumb({required IconData icon, required String text, required VoidCallback onChange}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
      decoration: BoxDecoration(
        color: AppColors.accent.withOpacity(0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.accent.withOpacity(0.45)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: AppColors.txt),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.txt),
            ),
          ),
          TextButton(
            onPressed: _saving ? null : onChange,
            style: TextButton.styleFrom(foregroundColor: AppColors.txt),
            child: const Text('Change', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  Widget _dashedButton({required IconData icon, required String label, required VoidCallback onTap}) {
    return _Tappable(
      onTap: onTap,
      color: Colors.transparent,
      borderColor: AppColors.mut.withOpacity(0.5),
      radius: 14,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: AppColors.txt),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.txt),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _customEntry({
    required TextEditingController controller,
    required String label,
    required String hint,
    required VoidCallback? onBack,
    required VoidCallback onDone,
  }) {
    return [
      _label(label),
      TextField(
        controller: controller,
        autofocus: true,
        maxLength: 40,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_customError != null) setState(() => _customError = null);
        },
        onSubmitted: (_) => onDone(),
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.txt),
        cursorColor: AppColors.accent,
        decoration: InputDecoration(
          counterText: '',
          hintText: hint,
          hintStyle: TextStyle(color: AppColors.mut, fontWeight: FontWeight.w500),
          errorText: _customError,
          filled: true,
          fillColor: AppColors.surfaceSunken,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: AppColors.accent, width: 1.4),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          if (onBack != null) ...[
            Expanded(
              child: OutlinedButton(
                onPressed: onBack,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.txt,
                  side: BorderSide(color: AppColors.line, width: 1.4),
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Back to list', maxLines: 1, style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: ElevatedButton(
              onPressed: onDone,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccentDark,
                elevation: 0,
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Continue', maxLines: 1, style: TextStyle(fontWeight: FontWeight.w900)),
              ),
            ),
          ),
        ],
      ),
    ];
  }
}

/// A rounded, tappable surface with a ripple.
class _Tappable extends StatelessWidget {
  const _Tappable({
    required this.onTap,
    required this.color,
    required this.borderColor,
    required this.radius,
    required this.child,
  });

  final VoidCallback onTap;
  final Color color;
  final Color borderColor;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(color: borderColor, width: 1.6),
    );
    return Material(
      color: color,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, customBorder: shape, child: child),
    );
  }
}

/// Upper-cases and spaces the plate as it's typed: ka05nh3827 → KA 05 NH 3827.
class _PlateFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var compact = PlateNumber.compact(newValue.text);
    if (compact.length > PlateNumber.maxLength) {
      compact = compact.substring(0, PlateNumber.maxLength);
    }
    final text = PlateNumber.format(compact);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
