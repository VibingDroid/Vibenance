import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/addedit.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/theme.dart';

class BillSelectResult {
  final BillRead? bill;

  /// [bill] es `null` cuando se elige "Sin factura" (desvincular).
  /// Un valor `null` devuelto por [BillSelectPage.show] indica cancelación.
  const BillSelectResult(this.bill);
}

class BillSelectPage extends StatefulWidget {
  const BillSelectPage({
    super.key,
    this.selectedBillId,
    this.selectedBillName,
    this.createDraft,
  });

  final String? selectedBillId;
  final String? selectedBillName;

  /// Si se proporciona, muestra un botón destacado para crear una nueva
  /// factura pre-rellenada con los datos del movimiento y vincularla al instante.
  final BillInitialDraft? createDraft;

  static Future<BillSelectResult?> show(
    BuildContext context, {
    String? selectedBillId,
    String? selectedBillName,
    BillInitialDraft? createDraft,
  }) {
    return Navigator.push<BillSelectResult>(
      context,
      MaterialPageRoute<BillSelectResult>(
        builder: (BuildContext context) => BillSelectPage(
          selectedBillId: selectedBillId,
          selectedBillName: selectedBillName,
          createDraft: createDraft,
        ),
      ),
    );
  }

  @override
  State<BillSelectPage> createState() => _BillSelectPageState();
}

class _BillSelectPageState extends State<BillSelectPage> {
  final Logger log = Logger('Pages.Transaction.BillSelect');
  final TextEditingController _searchController = TextEditingController();

  List<BillRead> _allBills = <BillRead>[];
  bool _isLoading = true;
  String? _error;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      final String q = _searchController.text.trim().toLowerCase();
      if (_searchQuery != q) {
        setState(() => _searchQuery = q);
      }
    });
    _fetchBills();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchBills() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final List<BillRead> bills = <BillRead>[];
      int page = 1;
      int totalPages = 1;
      do {
        final Response<BillArray> resp = await api.v1BillsGet(
          page: page,
          limit: 100,
        );
        apiThrowErrorIfEmpty(resp, mounted ? context : null);
        bills.addAll(resp.body!.data);
        totalPages = resp.body!.meta.pagination?.totalPages ?? 1;
        page++;
      } while (page <= totalPages);

      bills.sort((BillRead a, BillRead b) {
        final bool activeA = a.attributes.active ?? true;
        final bool activeB = b.attributes.active ?? true;
        if (activeA != activeB) return activeA ? -1 : 1;
        return (a.attributes.name ?? '').toLowerCase().compareTo(
          (b.attributes.name ?? '').toLowerCase(),
        );
      });

      if (mounted) {
        setState(() {
          _allBills = bills;
          _isLoading = false;
        });
      }
    } catch (e, stackTrace) {
      log.severe('Error fetching bills for selector', e, stackTrace);
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _createNewBill() async {
    final BillRead? created = await showDialog<BillRead>(
      context: context,
      builder: (BuildContext ctx) =>
          BillAddEditDialog(initialDraft: widget.createDraft),
    );
    if (created != null && mounted) {
      Navigator.pop(context, BillSelectResult(created));
    }
  }

  bool _isBillSelected(BillRead bill) {
    if (widget.selectedBillId != null &&
        widget.selectedBillId!.isNotEmpty &&
        widget.selectedBillId != '0') {
      return bill.id == widget.selectedBillId;
    }
    if (widget.selectedBillName != null &&
        widget.selectedBillName!.isNotEmpty) {
      return (bill.attributes.name ?? '').toLowerCase() ==
          widget.selectedBillName!.toLowerCase();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final CurrencyRead defaultCurrency = context
        .read<FireflyService>()
        .defaultCurrency;
    final bool hasSelection =
        ((widget.selectedBillId?.isNotEmpty ?? false) &&
            widget.selectedBillId != '0') ||
        (widget.selectedBillName?.isNotEmpty ?? false);

    final List<BillRead> filtered = _allBills.where((BillRead b) {
      if (_searchQuery.isEmpty) return true;
      final String name = (b.attributes.name ?? '').toLowerCase();
      final String group = (b.attributes.objectGroupTitle ?? '').toLowerCase();
      return name.contains(_searchQuery) || group.contains(_searchQuery);
    }).toList();

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        title: Text(S.of(context).navigationBills),
        elevation: 0,
        backgroundColor: Colors.transparent,
        iconTheme: IconThemeData(color: cs.onSurface),
        actions: <Widget>[
          IconButton(
            tooltip: 'Nueva factura',
            icon: const Icon(Icons.add),
            onPressed: _createNewBill,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(Icons.error_outline, size: 48, color: cs.error),
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonalIcon(
                      onPressed: _fetchBills,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20.0,
                    vertical: 8.0,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(28.0),
                    ),
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        hintText: 'Buscar factura',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: _searchController.clear,
                              )
                            : null,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20.0,
                          vertical: 16.0,
                        ),
                        prefixIconColor: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                if (widget.createDraft != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: _createNewBill,
                        icon: const Icon(Icons.add_circle_outline),
                        label: const Text(
                          'Crear factura a partir de este movimiento',
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView(
                    children: <Widget>[
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20.0,
                          vertical: 6.0,
                        ),
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.link_off_outlined,
                            color: cs.onSurfaceVariant,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          S.of(context).transactionDialogBillNoBill,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(
                                fontWeight: hasSelection
                                    ? FontWeight.normal
                                    : FontWeight.bold,
                              ),
                        ),
                        trailing: !hasSelection
                            ? Icon(Icons.check, color: cs.secondary, size: 24)
                            : null,
                        onTap: () {
                          Navigator.pop(context, const BillSelectResult(null));
                        },
                      ),
                      const Divider(height: 1),
                      if (filtered.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Center(
                            child: Text(
                              _allBills.isEmpty
                                  ? 'No tienes facturas creadas todavía.'
                                  : 'No se encontraron facturas.',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                        )
                      else
                        ...filtered.map((BillRead bill) {
                          final bool isSelected = _isBillSelected(bill);
                          final bool active = bill.attributes.active ?? true;
                          final CurrencyRead curr = currencyForBill(
                            bill,
                            defaultCurrency,
                          );
                          final String freq = billFrequencyLabel(
                            bill.attributes.repeatFreq,
                            skip: bill.attributes.skip ?? 0,
                          );
                          final String amount = billAmountSummary(
                            bill,
                            curr,
                            context: context,
                          );
                          final String group =
                              (bill.attributes.objectGroupTitle ?? '').trim();
                          final String subtitle = group.isNotEmpty
                              ? '$freq · $amount · $group'
                              : '$freq · $amount';

                          return Column(
                            children: <Widget>[
                              ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 20.0,
                                  vertical: 6.0,
                                ),
                                leading: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: active
                                        ? FtColors.primaryOf(
                                            context,
                                          ).withValues(alpha: 0.14)
                                        : cs.surfaceContainerHighest,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    active
                                        ? Icons.event_repeat_outlined
                                        : Icons.pause_circle_outline,
                                    color: active
                                        ? FtColors.primaryOf(context)
                                        : cs.outline,
                                    size: 20,
                                  ),
                                ),
                                title: Text(
                                  bill.attributes.name ?? 'Factura',
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(
                                        fontWeight: isSelected
                                            ? FontWeight.bold
                                            : FontWeight.w500,
                                        color: active
                                            ? cs.onSurface
                                            : cs.outline,
                                      ),
                                ),
                                subtitle: Text(
                                  active ? subtitle : 'Pausada · $subtitle',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                                trailing: isSelected
                                    ? Icon(
                                        Icons.check,
                                        color: cs.secondary,
                                        size: 24,
                                      )
                                    : null,
                                onTap: () {
                                  Navigator.pop(
                                    context,
                                    BillSelectResult(bill),
                                  );
                                },
                              ),
                              const Divider(height: 1),
                            ],
                          );
                        }),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
