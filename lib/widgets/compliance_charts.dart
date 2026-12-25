// Gene - Dec, 25, 2026: pure-Flutter CustomPainter compliance charts (3-day SLA radar and VAT/status breakdown)
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../models/ies_models.dart';
import '../theme/eis_neumorphic_theme.dart';
import 'neumorphic_widgets.dart';
import 'shared_components.dart';

class ComplianceAnalyticsStrip extends StatelessWidget {
  final List<StoredInvoiceModel> invoices;
  final VoidCallback? onFlushRetryQueue;
  final bool canManageRetryQueue;

  const ComplianceAnalyticsStrip({
    super.key,
    required this.invoices,
    this.onFlushRetryQueue,
    this.canManageRetryQueue = true,
  });

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    final valid = invoices.where((i) => i.status != 'REJECTED').toList();

    double signFor(StoredInvoiceModel m) => m.docType == '03' ? -1.0 : 1.0;
    final outputVat = valid
        .where((i) => i.direction == 'SALES')
        .fold<double>(0.0, (s, i) => s + signFor(i) * i.summary.vatAmt);
    final inputVat = valid
        .where((i) => i.direction == 'PURCHASE')
        .fold<double>(0.0, (s, i) => s + signFor(i) * i.summary.vatAmt);
    final netVat = outputVat - inputVat;

    final transmitted = invoices.where((i) => i.status == 'TRANSMITTED').length;
    final queued = invoices.where((i) => i.status == 'QUEUED_RETRY').toList();
    final rejected = invoices.where((i) => i.status == 'REJECTED').length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 820;
        final vatCard = _VatAndStatusChartCard(
          outputVat: outputVat,
          inputVat: inputVat,
          netVat: netVat,
          transmitted: transmitted,
          queued: queued.length,
          rejected: rejected,
        );
        final slaCard = _SlaCountdownRadarCard(
          queuedInvoices: queued,
          onFlushRetryQueue: onFlushRetryQueue,
          canManageRetryQueue: canManageRetryQueue,
        );
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: vatCard),
              const SizedBox(width: 14),
              Expanded(flex: 5, child: slaCard),
            ],
          );
        }
        return Column(
          children: [
            vatCard,
            const SizedBox(height: 12),
            slaCard,
            SizedBox(height: t.borderSubtle.a > 0 ? 0 : 0),
          ],
        );
      },
    );
  }
}

class _VatAndStatusChartCard extends StatelessWidget {
  final double outputVat;
  final double inputVat;
  final double netVat;
  final int transmitted;
  final int queued;
  final int rejected;

  const _VatAndStatusChartCard({
    required this.outputVat,
    required this.inputVat,
    required this.netVat,
    required this.transmitted,
    required this.queued,
    required this.rejected,
  });

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    final total = transmitted + queued + rejected;
    final maxVat = [outputVat.abs(), inputVat.abs(), netVat.abs(), 1.0]
        .reduce(math.max);

    return SectionCard(
      title: 'VAT Position & Transmission Telemetry',
      subtitle: 'Output VAT vs Input VAT and BIR EIS v2.01 delivery health',
      child: LayoutBuilder(
        builder: (context, constraints) {
          // final stacked = constraints.maxWidth < 460;
          // Gene - Dec, 25, 2026: stack bar metrics above donut ring under 560px so PHP labels never overflow
          final stacked = constraints.maxWidth < 560;
          final barBlock = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _BarMetricRow(
                label: 'Output VAT (Sales)',
                value: formatPhp(outputVat),
                fraction: (outputVat.abs() / maxVat).clamp(0.0, 1.0),
                color: t.accentPrimary,
              ),
              const SizedBox(height: 10),
              _BarMetricRow(
                label: 'Input VAT (Purchases)',
                value: formatPhp(inputVat),
                fraction: (inputVat.abs() / maxVat).clamp(0.0, 1.0),
                color: t.accentSecondary,
              ),
              const SizedBox(height: 10),
              _BarMetricRow(
                label: netVat >= 0 ? 'Net VAT Payable' : 'Excess Input VAT',
                value: formatPhp(netVat),
                fraction: (netVat.abs() / maxVat).clamp(0.0, 1.0),
                color: netVat >= 0 ? t.warning : t.success,
              ),
            ],
          );

          final ringBlock = Semantics(
            label:
                'Transmission breakdown: $transmitted transmitted, $queued queued retry, $rejected rejected out of $total documents',
            // child: Row(
            //   mainAxisSize: MainAxisSize.min,
            //   children: [
            // Gene - Dec, 25, 2026: use Wrap so donut ring and legend never overflow at 375px with 1.5x-2.0x text scale
            child: Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 92,
                  height: 92,
                  child: CustomPaint(
                    painter: _DonutRingPainter(
                      segments: [
                        _RingSegment(transmitted.toDouble(), t.success),
                        _RingSegment(queued.toDouble(), t.warning),
                        _RingSegment(rejected.toDouble(), t.danger),
                      ],
                      trackColor: t.surfaceRecessed,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            total == 0
                                ? '0%'
                                : '${((transmitted * 100) / total).round()}%',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              color: t.textPrimary,
                            ),
                          ),
                          Text(
                            'ACK',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: t.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _LegendItem(
                      color: t.success,
                      label: 'Transmitted',
                      count: transmitted,
                    ),
                    const SizedBox(height: 5),
                    _LegendItem(
                      color: t.warning,
                      label: 'Queued',
                      count: queued,
                    ),
                    const SizedBox(height: 5),
                    _LegendItem(
                      color: t.danger,
                      label: 'Rejected',
                      count: rejected,
                    ),
                  ],
                ),
              ],
            ),
          );

          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                barBlock,
                const SizedBox(height: 14),
                ringBlock,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: barBlock),
              const SizedBox(width: 18),
              ringBlock,
            ],
          );
        },
      ),
    );
  }
}

class _BarMetricRow extends StatelessWidget {
  final String label;
  final String value;
  final double fraction;
  final Color color;

  const _BarMetricRow({
    required this.label,
    required this.value,
    required this.fraction,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        /*
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: t.textSecondary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              value,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: t.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        */
        // Gene - Dec, 25, 2026: constrain both label and PHP value with Flexible/ellipsis so narrow cards never overflow
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: t.textSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: t.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 8,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: t.surfaceRecessed),
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: fraction <= 0 ? 0.02 : fraction,
                  child: ColoredBox(color: color),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SlaCountdownRadarCard extends StatelessWidget {
  final List<StoredInvoiceModel> queuedInvoices;
  final VoidCallback? onFlushRetryQueue;
  final bool canManageRetryQueue;

  const _SlaCountdownRadarCard({
    required this.queuedInvoices,
    this.onFlushRetryQueue,
    required this.canManageRetryQueue,
  });

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    final now = DateTime.now().toUtc();

    final sorted = queuedInvoices.toList()
      ..sort((a, b) {
        final da = DateTime.tryParse(a.threeDayDeadlineAt) ??
            now.add(const Duration(days: 3));
        final db = DateTime.tryParse(b.threeDayDeadlineAt) ??
            now.add(const Duration(days: 3));
        return da.compareTo(db);
      });

    return SectionCard(
      title: '3-Day BIR SLA Countdown Radar',
      subtitle: 'RR 11-2025 mandatory 72-hour transmission window monitor',
      trailing: queuedInvoices.isNotEmpty && onFlushRetryQueue != null
          ? TextButton.icon(
              onPressed: canManageRetryQueue ? onFlushRetryQueue : null,
              icon: const Icon(Icons.sync_rounded, size: 16),
              label: const Text('Flush'),
            )
          : null,
      child: sorted.isEmpty
          ? NeumorphicWell(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.verified_rounded, color: t.success, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'All queued invoices are clear. Zero transmissions approaching the 72-hour BIR SLA deadline.',
                      style: TextStyle(fontSize: 12.5, color: t.textPrimary),
                    ),
                  ),
                ],
              ),
            )
          : Column(
              children: sorted.take(4).map((inv) {
                final dl = DateTime.tryParse(inv.threeDayDeadlineAt);
                final remMinutes = dl == null
                    ? 4320
                    : dl.difference(now).inMinutes;
                final remHours = (remMinutes / 60.0);
                final frac = (remMinutes / 4320.0).clamp(0.0, 1.0);
                final color = remHours <= 12
                    ? t.danger
                    : (remHours <= 24 ? t.warning : t.success);
                final label = remMinutes <= 0
                    ? 'SLA BREACHED'
                    : '${remHours.toStringAsFixed(1)}h left';

                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${inv.compInvoiceId} (${inv.counterpartyName})',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: t.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: color,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: SizedBox(
                          height: 7,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(color: t.surfaceRecessed),
                              FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: frac <= 0 ? 1.0 : frac,
                                child: ColoredBox(color: color),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;
  final int count;

  const _LegendItem({
    required this.color,
    required this.label,
    required this.count,
  });

  @override
  Widget build(BuildContext context) {
    final t = EisNeumorphicTokens.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          '$label: $count',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: t.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _RingSegment {
  final double value;
  final Color color;
  const _RingSegment(this.value, this.color);
}

class _DonutRingPainter extends CustomPainter {
  final List<_RingSegment> segments;
  final Color trackColor;

  const _DonutRingPainter({
    required this.segments,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final total = segments.fold<double>(0.0, (s, seg) => s + seg.value);
    final stroke = 11.0;
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: (size.shortestSide - stroke) / 2,
    );

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, trackPaint);

    if (total <= 0) return;
    var startAngle = -math.pi / 2;
    for (final seg in segments) {
      if (seg.value <= 0) continue;
      final sweep = (seg.value / total) * math.pi * 2;
      final paint = Paint()
        ..color = seg.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutRingPainter oldDelegate) => true;
}
