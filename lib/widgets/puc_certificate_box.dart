import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/vehicle_catalog.dart';
import '../theme/app_colors.dart';
import 'error_display.dart';

/// The customer's PUC (pollution) certificate on a pollution_booking card.
///
/// The delivery partner uploads it on the delivery dashboard (photo or PDF,
/// with its valid-till date) into the private `puc-certificates` storage
/// folder — see supabase/puc_certificate.sql. Here the customer can:
///  • View it     → opens in the in-app browser / PDF viewer
///  • Download it → saves the file (PDF stays PDF, a photo saves as JPG)
/// Both use a 10-minute private link, like the bill download.
///
/// Before it's uploaded (job still running) a short "will appear here" line
/// shows; on finished jobs without a certificate it shows nothing.
class PucCertificateBox extends StatefulWidget {
  const PucCertificateBox({
    super.key,
    required this.booking,
    required this.finished,
    this.plate,
  });

  final Map booking;
  final bool finished;

  /// Used in the downloaded file's name.
  final String? plate;

  @override
  State<PucCertificateBox> createState() => _PucCertificateBoxState();
}

class _PucCertificateBoxState extends State<PucCertificateBox> {
  static const Color _green = Color(0xFF1FAA59);
  static const Color _amber = Color(0xFFB7791F);
  static const Color _red = Color(0xFFD7263D);
  static const Color _yellow = Color(0xFFFDF003);
  static const Color _navy = Color(0xFF022B57);

  String? _busy; // 'view' | 'download'

  String get _path => (widget.booking['certificate_path'] ?? '').toString().trim();

  DateTime? get _validTill {
    final raw = (widget.booking['certificate_valid_till'] ?? '').toString();
    if (raw.length < 10) return null;
    return DateTime.tryParse(raw.substring(0, 10));
  }

  Future<void> _open({required bool download}) async {
    final path = _path;
    if (path.isEmpty || _busy != null) return;
    setState(() => _busy = download ? 'download' : 'view');
    try {
      final signed = await Supabase.instance.client.storage.from('puc-certificates').createSignedUrl(path, 600);
      var url = signed;
      if (download) {
        final ext = path.contains('.') ? path.split('.').last.toLowerCase() : 'jpg';
        final plate = PlateNumber.compact(widget.plate ?? '');
        final fileName = 'Reperi_PUC_Certificate${plate.isEmpty ? '' : '_$plate'}.$ext';
        // download=<file name> makes the browser save it as a file.
        final sep = signed.contains('?') ? '&' : '?';
        url = '$signed${sep}download=${Uri.encodeQueryComponent(fileName)}';
      }
      final ok = await launchUrl(
        Uri.parse(url),
        mode: download ? LaunchMode.externalApplication : LaunchMode.platformDefault,
      );
      if (!ok) throw Exception('Could not open the link');
    } catch (e) {
      if (mounted) {
        ErrorDisplay.showPremiumError(
          context,
          error: e,
          customMessage: "Couldn't open your PUC certificate. Please try again.",
        );
      }
      debugPrint('PUC certificate open failed: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_path.isEmpty) {
      if (widget.finished) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.description_outlined, size: 18, color: AppColors.mut),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Your PUC certificate will appear here once it\'s ready.',
                style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.mut),
              ),
            ),
          ],
        ),
      );
    }

    final till = _validTill;
    final today = DateUtils.dateOnly(DateTime.now());
    String validity;
    Color validityColor;
    if (till == null) {
      validity = 'Uploaded by your Reperi expert';
      validityColor = AppColors.mut;
    } else if (till.isBefore(today)) {
      validity = 'Expired on ${DateFormat('d MMM yyyy').format(till)}';
      validityColor = _red;
    } else if (till.difference(today).inDays <= 30) {
      validity = 'Valid till ${DateFormat('d MMM yyyy').format(till)} · renew soon';
      validityColor = _amber;
    } else {
      validity = 'Valid till ${DateFormat('d MMM yyyy').format(till)}';
      validityColor = _green;
    }

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: _green.withOpacity(0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _green.withOpacity(0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: _navy, borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.verified_outlined, color: _yellow, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your PUC certificate',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: AppColors.txt),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      validity,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: validityColor, height: 1.3),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton.icon(
                    onPressed: _busy != null ? null : () => _open(download: false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.txt,
                      side: BorderSide(color: AppColors.txt.withOpacity(0.5), width: 1.3),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                    ),
                    icon: _busy == 'view'
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.txt),
                          )
                        : const Icon(Icons.visibility_outlined, size: 20),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('View', maxLines: 1, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: _busy != null ? null : () => _open(download: true),
                    style: FilledButton.styleFrom(
                      backgroundColor: _yellow,
                      foregroundColor: _navy,
                      disabledBackgroundColor: _yellow.withOpacity(0.6),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                    ),
                    icon: _busy == 'download'
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.2, color: _navy),
                          )
                        : const Icon(Icons.download_rounded, size: 20),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Download', maxLines: 1, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
