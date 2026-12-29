import 'package:flutter/material.dart';

/// Barra de progreso lineal para indicar el consumo de presupuesto,
/// con soporte opcional para un segundo tramo (p. ej. gasto comprometido en facturas).
class ProgressBar extends StatelessWidget {
  final double progress; // 0.0 to 1.0
  final double secondaryProgress; // 0.0 to 1.0 (adicional sobre progress)
  final Color color;
  final Color? secondaryColor;
  final double height;
  final Color? backgroundColor;

  const ProgressBar({
    super.key,
    required this.progress,
    this.secondaryProgress = 0.0,
    required this.color,
    this.secondaryColor,
    this.height = 4.0,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    // Clamp progress between 0 and 1 just in case
    final double safeProgress = progress.clamp(0.0, 1.0);
    final double safeSecondary = secondaryProgress.clamp(
      0.0,
      (1.0 - safeProgress).clamp(0.0, 1.0),
    );
    final Color bgColor =
        backgroundColor ??
        Theme.of(context).colorScheme.surfaceContainerHighest;
    final Color secColor = secondaryColor ?? color.withValues(alpha: 0.35);

    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: Container(
        height: height,
        width: double.infinity,
        color: bgColor,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double primaryWidth = constraints.maxWidth * safeProgress;
            final double secondaryWidth = constraints.maxWidth * safeSecondary;
            return Stack(
              children: <Widget>[
                if (secondaryWidth > 0)
                  Positioned(
                    left: primaryWidth,
                    top: 0,
                    bottom: 0,
                    width: secondaryWidth,
                    child: Container(color: secColor),
                  ),
                if (primaryWidth > 0)
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: primaryWidth,
                    child: Container(
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: secondaryWidth > 0
                            ? null
                            : BorderRadius.circular(height / 2),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
