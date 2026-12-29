import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:syncfusion_flutter_charts/charts.dart';
import 'package:vibenance/animations.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/charts.dart';

class BillChart extends StatefulWidget {
  const BillChart({super.key, required this.billId, this.currency});

  final String billId;
  final CurrencyRead? currency;

  @override
  State<BillChart> createState() => BillChartState();
}

class BillChartState extends State<BillChart> {
  final SplayTreeMap<DateTime, double> _values =
      SplayTreeMap<DateTime, double>();
  bool loaded = false;

  @override
  void dispose() {
    _values.clear();
    super.dispose();
  }

  void reset() {
    setState(() {
      _values.clear();
      loaded = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool hideAmounts = context.watch<SettingsProvider>().hideAmounts;
    final ColorScheme cs = Theme.of(context).colorScheme;

    if (loaded && _values.length >= 2) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
        child: SizedBox(
          height: 150,
          child: SfCartesianChart(
            plotAreaBorderWidth: 0,
            tooltipBehavior: TooltipBehavior(
              enable: !hideAmounts,
              format: 'point.x : point.y',
            ),
            primaryXAxis: DateTimeCategoryAxis(
              dateFormat: DateFormat.yMMM(),
              majorGridLines: const MajorGridLines(width: 0),
              labelStyle: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              axisLine: AxisLine(color: cs.outlineVariant),
            ),
            primaryYAxis: NumericAxis(
              majorGridLines: MajorGridLines(
                color: cs.outlineVariant.withValues(alpha: 0.35),
                dashArray: const <double>[4, 4],
              ),
              labelStyle: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              axisLine: const AxisLine(width: 0),
              axisLabelFormatter: (AxisLabelRenderDetails args) {
                if (hideAmounts) {
                  return ChartAxisLabel('••', args.textStyle);
                }
                final double val = double.tryParse(args.text) ?? 0;
                final String label = widget.currency != null
                    ? widget.currency!.fmt(
                        val,
                        decimalDigits: 0,
                        obscure: false,
                      )
                    : NumberFormat.compact().format(val);
                return ChartAxisLabel(label, args.textStyle);
              },
            ),
            series: _buildSeries(context),
            enableAxisAnimation: false,
            enableSideBySideSeriesPlacement: false,
          ),
        ),
      );
    }

    if (loaded) {
      return const SizedBox.shrink();
    }

    return const SizedBox(
      height: 110,
      child: Center(child: CircularProgressIndicator.adaptive()),
    );
  }

  void addTransactions(List<TransactionRead> transactions) {
    if (!mounted) return;
    setState(() {
      for (final TransactionRead transaction in transactions.reversed) {
        for (final TransactionSplit split
            in transaction.attributes.transactions) {
          if (split.billId == widget.billId) {
            final DateTime day = DateTime(
              split.date.year,
              split.date.month,
              split.date.day,
            );
            final double prev = _values[day] ?? 0;
            _values[day] = prev + (double.tryParse(split.amount) ?? 0).abs();
          }
        }
      }
    });
  }

  void doneLoading() {
    if (loaded || !mounted) return;
    setState(() {
      loaded = true;
    });
  }

  List<CartesianSeries<TimeSeriesChart, DateTime>> _buildSeries(
    BuildContext context,
  ) {
    final List<TimeSeriesChart> chartData = <TimeSeriesChart>[];
    _values.forEach(
      (DateTime d, double v) => chartData.add(TimeSeriesChart(d, v)),
    );

    final Color chartColor = FtColors.primaryOf(context);

    return <CartesianSeries<TimeSeriesChart, DateTime>>[
      SplineAreaSeries<TimeSeriesChart, DateTime>(
        dataSource: chartData,
        xValueMapper: (TimeSeriesChart data, _) => data.time,
        yValueMapper: (TimeSeriesChart data, _) => data.value,
        animationDuration: animDurationEmphasized.inMilliseconds.toDouble(),
        borderColor: chartColor,
        borderWidth: 2.5,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            chartColor.withValues(alpha: 0.28),
            chartColor.withValues(alpha: 0.02),
          ],
        ),
        markerSettings: MarkerSettings(
          isVisible: true,
          height: 7,
          width: 7,
          borderWidth: 2,
          borderColor: chartColor,
          color: Theme.of(context).colorScheme.surface,
        ),
      ),
    ];
  }
}
