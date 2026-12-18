import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/services/financial_recap_service.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/recap_illustrations.dart';

class _RecapSlideSpec {
  const _RecapSlideSpec({
    required this.id,
    required this.gradientColors,
    required this.illustration,
    required this.kicker,
    required this.titleSpans,
    required this.bodySpans,
    this.extra,
  });

  final String id;
  final List<Color> gradientColors;
  final Widget illustration;
  final String kicker;
  final List<InlineSpan> titleSpans;
  final List<InlineSpan> bodySpans;
  final Widget? extra;
}

/// Pantalla completa estilo Stories con el Recap financiero anual de Vibenance.
class FinancialRecapPage extends StatefulWidget {
  const FinancialRecapPage({super.key, this.initialYear});

  final int? initialYear;

  /// Abre el Recap con transición vertical suave.
  static Future<void> open(BuildContext context, {int? year}) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder:
            (
              BuildContext context,
              Animation<double> anim,
              Animation<double> secondaryAnim,
            ) => FinancialRecapPage(initialYear: year),
        transitionsBuilder:
            (
              BuildContext context,
              Animation<double> anim,
              Animation<double> secondaryAnim,
              Widget child,
            ) {
              final Animation<double> curved = CurvedAnimation(
                parent: anim,
                curve: Curves.easeOutCubic,
              );
              return FadeTransition(
                opacity: curved,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.04),
                    end: Offset.zero,
                  ).animate(curved),
                  child: child,
                ),
              );
            },
      ),
    );
  }

  @override
  State<FinancialRecapPage> createState() => _FinancialRecapPageState();
}

class _FinancialRecapPageState extends State<FinancialRecapPage>
    with SingleTickerProviderStateMixin {
  static const Duration _slideDuration = Duration(milliseconds: 7000);

  late int _year;
  late AnimationController _progressController;
  final GlobalKey _captureKey = GlobalKey();

  FinancialRecapData? _data;
  bool _loading = true;
  bool _refreshingInBg = false;
  String? _error;
  int _slideIndex = 0;
  bool _paused = false;
  bool _sharing = false;
  double _dragDx = 0;

  @override
  void initState() {
    super.initState();
    _year = widget.initialYear ?? recapTargetYear();
    _progressController = AnimationController(
      vsync: this,
      duration: _slideDuration,
    )..addStatusListener(_onProgressStatus);
    _loadYear(_year);
  }

  @override
  void dispose() {
    _progressController.removeStatusListener(_onProgressStatus);
    _progressController.dispose();
    super.dispose();
  }

  void _onProgressStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted || _data == null) {
      return;
    }
    final int count = _slideCountFor(_data!);
    if (_slideIndex < count - 1) {
      setState(() => _slideIndex++);
      _restartProgress();
    } else {
      setState(() => _paused = true);
    }
  }

  Future<void> _loadYear(int year, {bool forceRefresh = false}) async {
    final FinancialRecapData? cached = forceRefresh
        ? null
        : FinancialRecapService.getCachedSync(year);

    setState(() {
      _year = year;
      _slideIndex = 0;
      _paused = false;
      _error = null;
      if (cached != null) {
        _data = cached;
        _loading = false;
        _refreshingInBg = true;
      } else {
        _data = null;
        _loading = true;
        _refreshingInBg = false;
      }
    });

    if (cached != null && cached.hasAnyData) {
      _restartProgress();
    } else {
      _progressController.stop();
      _progressController.value = 0;
    }

    try {
      final FireflyService ff = context.read<FireflyService>();
      final FinancialRecapData fresh = await FinancialRecapService.fetch(
        api: ff.api,
        currency: ff.defaultCurrency,
        year: year,
      );
      if (!mounted || _year != year) return;
      final bool hadData = _data?.hasAnyData ?? false;
      setState(() {
        _data = fresh;
        _loading = false;
        _refreshingInBg = false;
        final int maxIdx = (_slideCountFor(fresh) - 1).clamp(0, 99);
        if (_slideIndex > maxIdx) _slideIndex = maxIdx;
      });
      if (!hadData && fresh.hasAnyData) {
        _restartProgress();
      }
    } catch (e) {
      if (!mounted || _year != year) return;
      if (_data != null) {
        setState(() => _refreshingInBg = false);
      } else {
        setState(() {
          _loading = false;
          _refreshingInBg = false;
          _error = e.toString();
        });
      }
    }
  }

  void _restartProgress() {
    _progressController.stop();
    _progressController.value = 0;
    if (!_paused) {
      _progressController.forward();
    }
  }

  void _togglePause() {
    setState(() => _paused = !_paused);
    if (_paused) {
      _progressController.stop();
    } else {
      if (_progressController.value >= 1.0) {
        _progressController.value = 0;
      }
      _progressController.forward();
    }
  }

  void _goNext(int totalSlides) {
    if (totalSlides <= 0) return;
    if (_slideIndex < totalSlides - 1) {
      setState(() => _slideIndex++);
      _restartProgress();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _goPrev() {
    if (_slideIndex > 0) {
      setState(() => _slideIndex--);
      _restartProgress();
    } else {
      _restartProgress();
    }
  }

  Future<void> _shareCurrentSlide() async {
    if (_sharing) return;
    final bool wasPaused = _paused;
    if (!wasPaused) {
      _progressController.stop();
    }
    setState(() => _sharing = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final RenderRepaintBoundary? boundary =
          _captureKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('No se pudo capturar la tarjeta.');
      }
      final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
      final ByteData? byteData = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      image.dispose();
      if (byteData == null) {
        throw StateError('No se pudo codificar la imagen.');
      }
      final Directory tmp = await getTemporaryDirectory();
      final File file = File(
        '${tmp.path}/vibenance_recap_${_year}_${_slideIndex + 1}.png',
      );
      await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile(file.path)],
          subject: 'Mi Recap Financiero $_year · Vibenance',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('No se pudo compartir: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _sharing = false);
        if (!wasPaused && !_paused) {
          _progressController.forward();
        }
      }
    }
  }

  String _cap(String s) {
    if (s.isEmpty) return s;
    return s[0].toUpperCase() + s.substring(1);
  }

  int _slideCountFor(FinancialRecapData d) {
    if (!d.hasAnyData) return 0;
    int c = 2; // Portada + Balance
    if (d.bestSavingsMonth != null && d.bestSavingsMonth!.netSavings > 0) c++;
    if (d.lowestSpendMonth != null && d.highestSpendMonth != null) c++;
    if (d.topCategories.isNotEmpty) c++;
    if (d.peakWeekday != null) c++;
    if (d.topMerchantByVisits != null || d.biggestExpense != null) c++;
    if (d.withdrawalCount > 0) c++;
    c++; // Perfil final
    return c;
  }

  List<_RecapSlideSpec> _buildSlides(
    BuildContext context,
    FinancialRecapData d,
    CurrencyRead currency,
  ) {
    if (!d.hasAnyData) return const <_RecapSlideSpec>[];

    final bool obscure = context.watch<SettingsProvider>().hideAmounts;
    String fmtAmt(double v, {bool signed = false, int? decimals}) {
      if (obscure) return CurrencyFormat.hiddenAmountPlaceholder;
      final String formatted = currency.fmt(
        v.abs(),
        decimalDigits: decimals,
        obscure: false,
      );
      if (!signed) return formatted;
      if (v > 0) return '+$formatted';
      if (v < 0) return '-$formatted';
      return formatted;
    }

    String fmtPct(double v) => '${v.toStringAsFixed(1).replaceAll('.', ',')} %';

    final TextStyle titleAccent = GoogleFonts.playfairDisplay(
      fontStyle: FontStyle.italic,
      fontWeight: FontWeight.w700,
      color: const Color(0xFF67E8F9),
    );
    const TextStyle bodyBold = TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.w700,
    );

    final List<_RecapSlideSpec> slides = <_RecapSlideSpec>[];

    // 1. Portada (paleta logo Vibenance: cian -> azul -> violeta)
    slides.add(
      _RecapSlideSpec(
        id: 'intro_${d.year}',
        gradientColors: const <Color>[
          Color(0xFF054A5E),
          Color(0xFF1F42B8),
          Color(0xFF531F9E),
        ],
        illustration: RecapIllustrations.yearHero(d.year),
        kicker: 'RECAP FINANCIERO · ${d.year}',
        titleSpans: <InlineSpan>[
          TextSpan(
            text: d.userName.isNotEmpty ? d.userName : 'Tu año en Vibenance',
          ),
        ],
        bodySpans: <InlineSpan>[
          const TextSpan(text: 'Este es tu resumen de '),
          TextSpan(text: '${d.year}', style: bodyBold),
          const TextSpan(
            text:
                '. Hecho con tus datos reales, mucho cariño y un toque de humor.',
          ),
        ],
        extra: _RecapBadgesRow(
          badges: <String>[
            '⚡ ${d.withdrawalCount} gastos',
            '📅 ${d.noSpendDays} días a 0 €',
          ],
        ),
      ),
    );

    // 2. Balance general del año
    final bool isPositive = d.netSavings >= 0;
    slides.add(
      _RecapSlideSpec(
        id: 'balance_${d.year}',
        gradientColors: isPositive
            ? const <Color>[
                Color(0xFF006D77),
                Color(0xFF1D4ED8),
                Color(0xFF0B132B),
              ]
            : const <Color>[
                Color(0xFF4C1D95),
                Color(0xFF1E3A8A),
                Color(0xFF090D16),
              ],
        illustration: RecapIllustrations.balanceRocket(),
        kicker: 'BALANCE DEL AÑO',
        titleSpans: isPositive
            ? <InlineSpan>[
                const TextSpan(text: 'Tu bolsillo '),
                TextSpan(text: 'en positivo', style: titleAccent),
              ]
            : <InlineSpan>[
                const TextSpan(text: 'Un año de '),
                TextSpan(text: 'mucho movimiento', style: titleAccent),
              ],
        bodySpans: <InlineSpan>[
          const TextSpan(text: 'Entre ingresos y gastos en '),
          TextSpan(text: '${d.year}', style: bodyBold),
          const TextSpan(text: ', tu ahorro neto acumulado es de:'),
        ],
        extra: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 14),
            Text(
              fmtAmt(d.netSavings, signed: true),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 38,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.0,
                color: isPositive
                    ? const Color(0xFF4ADE80)
                    : const Color(0xFFFDA4AF),
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            if (d.totalIncome > 0) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Tasa de ahorro: ${fmtPct(d.savingsRatePct)}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.78),
                ),
              ),
            ],
            const SizedBox(height: 16),
            _RecapTwoColStats(
              leftLabel: 'Ingresos',
              leftValue: fmtAmt(d.totalIncome),
              leftColor: const Color(0xFF4ADE80),
              rightLabel: 'Gastos',
              rightValue: fmtAmt(d.totalExpense),
              rightColor: const Color(0xFFFDA4AF),
            ),
          ],
        ),
      ),
    );

    // 3. Mes de mayor ahorro (guiño directo captura 4: "Se escribe julio, se dice ahorro")
    if (d.bestSavingsMonth != null && d.bestSavingsMonth!.netSavings > 0) {
      final RecapMonthSummary best = d.bestSavingsMonth!;
      slides.add(
        _RecapSlideSpec(
          id: 'best_savings_${d.year}',
          gradientColors: const <Color>[
            Color(0xFF04687A),
            Color(0xFF2850D6),
            Color(0xFF141838),
          ],
          illustration: RecapIllustrations.savingsCalendar(),
          kicker: 'TU MES RÉCORD',
          titleSpans: <InlineSpan>[
            TextSpan(text: 'Se escribe ${best.monthName}, se dice '),
            TextSpan(text: 'ahorro', style: titleAccent),
          ],
          bodySpans: <InlineSpan>[
            TextSpan(text: _cap(best.monthName), style: bodyBold),
            const TextSpan(
              text: ' ha sido el mes en que más has ahorrado, con un total de ',
            ),
            TextSpan(text: fmtAmt(best.netSavings), style: bodyBold),
            const TextSpan(text: '.'),
          ],
          extra: d.positiveSavingsStreak >= 2
              ? _RecapNote(
                  '🔥 Mejor racha: ${d.positiveSavingsStreak} meses seguidos ahorrando.',
                )
              : null,
        ),
      );
    }

    // 4. Mes de menor vs mayor gasto (guiño directo captura 3: "Marzo, tu mes de menor gasto")
    if (d.lowestSpendMonth != null && d.highestSpendMonth != null) {
      final RecapMonthSummary low = d.lowestSpendMonth!;
      final RecapMonthSummary high = d.highestSpendMonth!;
      final bool sameMonth = low.month == high.month;
      slides.add(
        _RecapSlideSpec(
          id: 'spend_extremes_${d.year}',
          gradientColors: const <Color>[
            Color(0xFF1C3FAA),
            Color(0xFF5821B8),
            Color(0xFF0B1024),
          ],
          illustration: RecapIllustrations.lowestSpendCart(),
          kicker: 'EXTREMOS DE GASTO',
          titleSpans: <InlineSpan>[
            TextSpan(text: '${_cap(low.monthName)}, tu mes '),
            TextSpan(text: 'de menor gasto', style: titleAccent),
          ],
          bodySpans: sameMonth
              ? <InlineSpan>[
                  const TextSpan(text: 'Con un gasto total de '),
                  TextSpan(text: fmtAmt(low.expense), style: bodyBold),
                  const TextSpan(text: '.'),
                ]
              : <InlineSpan>[
                  const TextSpan(text: 'Frente a '),
                  TextSpan(text: high.monthName, style: bodyBold),
                  const TextSpan(
                    text: ', que es el mes en que más has gastado.',
                  ),
                ],
          extra: sameMonth
              ? null
              : Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: _RecapTwoColStats(
                    leftLabel: 'Menor · ${_cap(low.monthName)}',
                    leftValue: fmtAmt(low.expense),
                    leftColor: const Color(0xFF4ADE80),
                    rightLabel: 'Mayor · ${_cap(high.monthName)}',
                    rightValue: fmtAmt(high.expense),
                    rightColor: const Color(0xFFFDA4AF),
                  ),
                ),
        ),
      );
    }

    // 5. Podio de categorías (guiño directo captura 2: "Oro, plata y bronce de tus gastos")
    if (d.topCategories.isNotEmpty) {
      final List<RecapCategoryRank> top3 = d.topCategories.take(3).toList();
      final List<InlineSpan> catSentence = <InlineSpan>[
        const TextSpan(text: 'En lo que más has gastado este año ha sido en '),
      ];
      for (int i = 0; i < top3.length; i++) {
        if (i > 0) {
          catSentence.add(TextSpan(text: i == top3.length - 1 ? ' y ' : ', '));
        }
        catSentence.add(TextSpan(text: top3[i].name, style: bodyBold));
      }
      catSentence.add(const TextSpan(text: '.'));

      slides.add(
        _RecapSlideSpec(
          id: 'podium_${d.year}',
          gradientColors: const <Color>[
            Color(0xFF0A5673),
            Color(0xFF3256DC),
            Color(0xFF6123BF),
          ],
          illustration: RecapIllustrations.podium(),
          kicker: 'TOP CATEGORÍAS',
          titleSpans: <InlineSpan>[
            const TextSpan(text: 'Oro, plata y bronce de '),
            TextSpan(text: 'tus gastos', style: titleAccent),
          ],
          bodySpans: catSentence,
          extra: Padding(
            padding: const EdgeInsets.only(top: 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (int i = 0; i < top3.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _RecapPodiumRow(
                      rank: i + 1,
                      icon: CategoryIcon.forName(top3[i].name),
                      label: top3[i].name,
                      trailing: fmtAmt(top3[i].amount),
                      subTrailing: fmtPct(top3[i].sharePct),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    // 6. Día de la semana con más gasto (guiño directo captura 1: "Viernes, día de sacar a pasear a tu tarjeta")
    if (d.peakWeekday != null) {
      final RecapWeekdayStat peak = d.peakWeekday!;
      slides.add(
        _RecapSlideSpec(
          id: 'weekday_${d.year}',
          gradientColors: const <Color>[
            Color(0xFF00778A),
            Color(0xFF3B66E8),
            Color(0xFF6D28D9),
          ],
          illustration: RecapIllustrations.cardShopping(),
          kicker: 'TU RITUAL SEMANAL',
          titleSpans: <InlineSpan>[
            TextSpan(text: '${_cap(peak.name)}, día de sacar a pasear a '),
            TextSpan(text: 'tu tarjeta', style: titleAccent),
          ],
          bodySpans: <InlineSpan>[
            const TextSpan(
              text:
                  'Es el día de la semana en que más has gastado a lo largo del año: ',
            ),
            TextSpan(text: fmtAmt(peak.amount), style: bodyBold),
            TextSpan(text: ' en ${peak.count} compras.'),
          ],
          extra: Padding(
            padding: const EdgeInsets.only(top: 18),
            child: _RecapWeekdayBars(
              stats: d.weekdayStats,
              peakWeekday: peak.weekday,
            ),
          ),
        ),
      );
    }

    // 7. Comercio favorito y mayor compra
    if (d.topMerchantByVisits != null || d.biggestExpense != null) {
      final RecapMerchantStat? fav = d.topMerchantByVisits;
      final RecapHighlightTx? big = d.biggestExpense;
      slides.add(
        _RecapSlideSpec(
          id: 'merchants_${d.year}',
          gradientColors: const <Color>[
            Color(0xFF3E1F8C),
            Color(0xFF1E3FA8),
            Color(0xFF090D16),
          ],
          illustration: RecapIllustrations.storeReceipt(),
          kicker: 'TUS HITOS DE COMPRA',
          titleSpans: fav != null
              ? <InlineSpan>[
                  const TextSpan(text: 'Donde más '),
                  TextSpan(text: 'te conocen', style: titleAccent),
                ]
              : <InlineSpan>[
                  const TextSpan(text: 'Tu mayor '),
                  TextSpan(text: 'movimiento', style: titleAccent),
                ],
          bodySpans: fav != null
              ? <InlineSpan>[
                  TextSpan(text: fav.name, style: bodyBold),
                  const TextSpan(
                    text: ' se lleva el premio a tu sitio habitual con ',
                  ),
                  TextSpan(text: '${fav.count} visitas', style: bodyBold),
                  const TextSpan(text: ' y '),
                  TextSpan(text: fmtAmt(fav.amount), style: bodyBold),
                  const TextSpan(text: ' acumulados.'),
                ]
              : <InlineSpan>[
                  const TextSpan(text: 'El gasto individual más alto de '),
                  TextSpan(text: '${d.year}', style: bodyBold),
                  const TextSpan(text: ' fue este:'),
                ],
          extra: big != null
              ? Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: _RecapGlassCard(
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFFFDE047,
                            ).withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.local_fire_department_rounded,
                            color: Color(0xFFFDE047),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                'Mayor gasto · ${DateFormat('d MMM', 'es').format(big.date)}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                big.description,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          fmtAmt(big.amount),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFFDE047),
                            fontFeatures: <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : null,
        ),
      );
    }

    // 8. Tu ritmo diario y días sin gastar
    if (d.withdrawalCount > 0) {
      final double noSpendPct = d.elapsedDays > 0
          ? (d.noSpendDays / d.elapsedDays) * 100.0
          : 0.0;
      slides.add(
        _RecapSlideSpec(
          id: 'daily_pace_${d.year}',
          gradientColors: const <Color>[
            Color(0xFF056173),
            Color(0xFF2347BA),
            Color(0xFF1A1446),
          ],
          illustration: RecapIllustrations.dailyPulse(),
          kicker: 'TU RITMO DIARIO',
          titleSpans: <InlineSpan>[
            const TextSpan(text: 'Tu día a día '),
            TextSpan(text: 'en perspectiva', style: titleAccent),
          ],
          bodySpans: <InlineSpan>[
            const TextSpan(text: 'Has gastado una media de '),
            TextSpan(text: '${fmtAmt(d.avgDailySpend)}/día', style: bodyBold),
            const TextSpan(text: ' con un ticket medio de '),
            TextSpan(text: fmtAmt(d.avgTicket), style: bodyBold),
            const TextSpan(text: '.'),
          ],
          extra: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const SizedBox(height: 16),
              Text(
                '${d.noSpendDays} días',
                style: const TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFFDE047),
                  letterSpacing: -1.0,
                ),
              ),
              Text(
                'sin gastar ni un céntimo (${fmtPct(noSpendPct)} del año)',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.white.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 9. Perfil financiero + resumen 2x2
    slides.add(
      _RecapSlideSpec(
        id: 'persona_${d.year}',
        gradientColors: const <Color>[
          Color(0xFF007E8E),
          Color(0xFF3B66E8),
          Color(0xFF7B2CBF),
        ],
        illustration: RecapIllustrations.shieldPersona(),
        kicker: 'TU PERFIL EN ${d.year}',
        titleSpans: <InlineSpan>[TextSpan(text: d.persona.title)],
        bodySpans: <InlineSpan>[TextSpan(text: d.persona.subtitle)],
        extra: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (d.persona.badges.isNotEmpty)
              _RecapBadgesRow(
                badges: d.persona.badges.map((String b) => '✦ $b').toList(),
              ),
            const SizedBox(height: 14),
            _RecapGrid4(
              items: <({String label, String value})>[
                (
                  label: 'Ahorro neto',
                  value: fmtAmt(d.netSavings, signed: true),
                ),
                (
                  label: 'Tasa ahorro',
                  value: d.totalIncome > 0 ? fmtPct(d.savingsRatePct) : '—',
                ),
                (
                  label: 'Top categoría',
                  value: d.topCategories.isNotEmpty
                      ? d.topCategories.first.name
                      : '—',
                ),
                (label: 'Gastos', value: '${d.withdrawalCount}'),
              ],
            ),
          ],
        ),
      ),
    );

    return slides;
  }

  @override
  Widget build(BuildContext context) {
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final List<_RecapSlideSpec> slides = _data != null
        ? _buildSlides(context, _data!, currency)
        : const <_RecapSlideSpec>[];
    final _RecapSlideSpec? current = slides.isNotEmpty
        ? slides[_slideIndex.clamp(0, slides.length - 1)]
        : null;
    final List<Color> bgColors =
        current?.gradientColors ??
        const <Color>[Color(0xFF054A5E), Color(0xFF1F42B8), Color(0xFF531F9E)];

    final int currentYear = DateTime.now().year;
    final List<int> selectableYears = <int>[
      currentYear,
      currentYear - 1,
      currentYear - 2,
    ];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: bgColors.last,
        body: AnimatedContainer(
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: bgColors,
            ),
          ),
          child: SafeArea(
            child: Column(
              children: <Widget>[
                // Barra superior: progreso + controles
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                  child: Column(
                    children: <Widget>[
                      if (slides.isNotEmpty)
                        AnimatedBuilder(
                          animation: _progressController,
                          builder: (BuildContext context, _) {
                            return Row(
                              children: List<Widget>.generate(slides.length, (
                                int i,
                              ) {
                                final double value = i < _slideIndex
                                    ? 1.0
                                    : (i == _slideIndex
                                          ? _progressController.value
                                          : 0.0);
                                return Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(
                                      right: i < slides.length - 1 ? 4 : 0,
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(999),
                                      child: Container(
                                        height: 3,
                                        color: Colors.white.withValues(
                                          alpha: 0.24,
                                        ),
                                        alignment: Alignment.centerLeft,
                                        child: FractionallySizedBox(
                                          widthFactor: value.clamp(0.0, 1.0),
                                          child: Container(color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            );
                          },
                        ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          if (slides.isNotEmpty) ...<Widget>[
                            _RecapCircleButton(
                              icon: _paused
                                  ? Icons.play_arrow_rounded
                                  : Icons.pause_rounded,
                              tooltip: _paused ? 'Reanudar' : 'Pausar',
                              onTap: _togglePause,
                            ),
                            const SizedBox(width: 8),
                            _RecapCircleButton(
                              icon: Icons.chevron_left_rounded,
                              tooltip: 'Anterior',
                              onTap: _goPrev,
                            ),
                            const SizedBox(width: 8),
                            _RecapCircleButton(
                              icon: Icons.chevron_right_rounded,
                              tooltip: 'Siguiente',
                              onTap: () => _goNext(slides.length),
                            ),
                          ],
                          const Spacer(),
                          // Selector de año
                          PopupMenuButton<int>(
                            initialValue: _year,
                            tooltip: 'Cambiar año',
                            onOpened: () {
                              if (!_paused) _progressController.stop();
                            },
                            onCanceled: () {
                              if (!_paused && slides.isNotEmpty) {
                                _progressController.forward();
                              }
                            },
                            onSelected: (int yr) {
                              if (yr != _year) {
                                _loadYear(yr);
                              } else if (!_paused && slides.isNotEmpty) {
                                _progressController.forward();
                              }
                            },
                            itemBuilder: (BuildContext context) =>
                                selectableYears
                                    .map(
                                      (int yr) => PopupMenuItem<int>(
                                        value: yr,
                                        child: Row(
                                          children: <Widget>[
                                            if (yr == _year)
                                              const Icon(Icons.check, size: 18)
                                            else
                                              const SizedBox(width: 18),
                                            const SizedBox(width: 8),
                                            Text('Recap $yr'),
                                          ],
                                        ),
                                      ),
                                    )
                                    .toList(),
                            child: Container(
                              height: 36,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.28),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  if (_refreshingInBg)
                                    const Padding(
                                      padding: EdgeInsets.only(right: 6),
                                      child: SizedBox(
                                        width: 12,
                                        height: 12,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ),
                                  Text(
                                    '$_year',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  const Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    color: Colors.white70,
                                    size: 18,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _RecapCircleButton(
                            icon: Icons.close_rounded,
                            tooltip: 'Cerrar',
                            onTap: () => Navigator.of(context).maybePop(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Escenario central
                Expanded(child: _buildStage(slides, current, currentYear)),

                // Botón inferior Compartir
                if (current != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: TextButton.icon(
                      onPressed: _sharing ? null : _shareCurrentSlide,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white.withValues(alpha: 0.92),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 10,
                        ),
                        shape: const StadiumBorder(),
                      ),
                      icon: _sharing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.ios_share_rounded, size: 18),
                      label: Text(
                        _sharing ? 'Preparando tarjeta…' : 'Compartir',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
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

  Widget _buildStage(
    List<_RecapSlideSpec> slides,
    _RecapSlideSpec? current,
    int currentYear,
  ) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(
              width: 34,
              height: 34,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 3,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Preparando tu Recap $_year…',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Analizando movimientos y categorías',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.72),
                fontSize: 13,
              ),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.cloud_off_rounded,
                color: Colors.white70,
                size: 48,
              ),
              const SizedBox(height: 14),
              const Text(
                'No se pudo cargar tu Recap',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.tonal(
                onPressed: () => _loadYear(_year, forceRefresh: true),
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    if (current == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              RecapIllustrations.yearHero(_year, size: 136),
              const SizedBox(height: 18),
              Text(
                'Aún no hay movimientos en $_year',
                textAlign: TextAlign.center,
                style: GoogleFonts.playfairDisplay(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'En cuanto registres ingresos o gastos en $_year podrás ver aquí tu resumen anual.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 15,
                ),
              ),
              if (_year == currentYear) ...<Widget>[
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => _loadYear(currentYear - 1),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF00107A),
                  ),
                  child: Text('Ver Recap ${currentYear - 1}'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (TapUpDetails details) {
        final double width = MediaQuery.sizeOf(context).width;
        if (details.localPosition.dx < width * 0.32) {
          _goPrev();
        } else {
          _goNext(slides.length);
        }
      },
      onLongPressStart: (_) {
        if (!_paused) _progressController.stop();
      },
      onLongPressEnd: (_) {
        if (!_paused) _progressController.forward();
      },
      onHorizontalDragStart: (_) => _dragDx = 0,
      onHorizontalDragUpdate: (DragUpdateDetails d) => _dragDx += d.delta.dx,
      onHorizontalDragEnd: (_) {
        if (_dragDx.abs() > 42) {
          if (_dragDx < 0) {
            _goNext(slides.length);
          } else {
            _goPrev();
          }
        }
      },
      child: RepaintBoundary(
        key: _captureKey,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: current.gradientColors,
            ),
          ),
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 320),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (Widget child, Animation<double> anim) {
                    return FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.04),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    );
                  },
                  child: Column(
                    key: ValueKey<String>(current.id),
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      current.illustration,
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.13),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          current.kicker,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      RichText(
                        textAlign: TextAlign.center,
                        text: TextSpan(
                          style: GoogleFonts.playfairDisplay(
                            fontSize: 32,
                            fontWeight: FontWeight.w700,
                            height: 1.14,
                            letterSpacing: -0.4,
                            color: Colors.white,
                          ),
                          children: current.titleSpans,
                        ),
                      ),
                      const SizedBox(height: 14),
                      RichText(
                        textAlign: TextAlign.center,
                        text: TextSpan(
                          style: TextStyle(
                            fontSize: 15.5,
                            height: 1.48,
                            color: Colors.white.withValues(alpha: 0.88),
                          ),
                          children: current.bodySpans,
                        ),
                      ),
                      if (current.extra != null) current.extra!,
                      if (_sharing) ...<Widget>[
                        const SizedBox(height: 24),
                        Text(
                          'Vibenance · Recap $_year',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RecapCircleButton extends StatelessWidget {
  const _RecapCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.28),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }
}

class _RecapGlassCard extends StatelessWidget {
  const _RecapGlassCard({required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
      ),
      child: child,
    );
  }
}

class _RecapBadgesRow extends StatelessWidget {
  const _RecapBadgesRow({required this.badges});
  final List<String> badges;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: badges
            .map(
              (String b) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.22),
                  ),
                ),
                child: Text(
                  b,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }
}

class _RecapNote extends StatelessWidget {
  const _RecapNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: Colors.white.withValues(alpha: 0.78),
        ),
      ),
    );
  }
}

class _RecapTwoColStats extends StatelessWidget {
  const _RecapTwoColStats({
    required this.leftLabel,
    required this.leftValue,
    required this.leftColor,
    required this.rightLabel,
    required this.rightValue,
    required this.rightColor,
  });

  final String leftLabel;
  final String leftValue;
  final Color leftColor;
  final String rightLabel;
  final String rightValue;
  final Color rightColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _RecapGlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  leftLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  leftValue,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: leftColor,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _RecapGlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  rightLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  rightValue,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: rightColor,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RecapPodiumRow extends StatelessWidget {
  const _RecapPodiumRow({
    required this.rank,
    required this.icon,
    required this.label,
    required this.trailing,
    required this.subTrailing,
  });

  final int rank;
  final IconData icon;
  final String label;
  final String trailing;
  final String subTrailing;

  @override
  Widget build(BuildContext context) {
    final Color medalColor = switch (rank) {
      1 => const Color(0xFFFDE047),
      2 => const Color(0xFFE2E8F0),
      _ => const Color(0xFFFDBA74),
    };
    return _RecapGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: <Widget>[
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: medalColor,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              '$rank',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Icon(icon, color: Colors.white.withValues(alpha: 0.86), size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                trailing,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
              Text(
                subTrailing,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.68),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecapWeekdayBars extends StatelessWidget {
  const _RecapWeekdayBars({required this.stats, required this.peakWeekday});

  final List<RecapWeekdayStat> stats;
  final int peakWeekday;

  @override
  Widget build(BuildContext context) {
    final double maxVal = stats.fold<double>(
      0.0,
      (double m, RecapWeekdayStat s) => s.amount > m ? s.amount : m,
    );
    return _RecapGlassCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
      child: SizedBox(
        height: 82,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: stats.map((RecapWeekdayStat s) {
            final bool isPeak = s.weekday == peakWeekday;
            final double ratio = maxVal > 0 ? (s.amount / maxVal) : 0.0;
            return Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: FractionallySizedBox(
                        heightFactor: (ratio.clamp(0.08, 1.0)),
                        child: Container(
                          width: 18,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            color: isPeak
                                ? const Color(0xFFFDE047)
                                : Colors.white.withValues(alpha: 0.32),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.shortLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: isPeak ? FontWeight.w800 : FontWeight.w500,
                      color: isPeak
                          ? const Color(0xFFFDE047)
                          : Colors.white.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _RecapGrid4 extends StatelessWidget {
  const _RecapGrid4({required this.items});
  final List<({String label, String value})> items;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      childAspectRatio: 2.35,
      children: items.map((({String label, String value}) item) {
        return _RecapGlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                item.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}
