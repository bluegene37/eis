// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded Invoicing / POS with Soft UI 2.0 SectionCard icons and recessed EOPT preview & transmission result wells.
import 'dart:convert';
// Gene - Dec, 25, 2026: import Random.secure for per-draft Idempotency-Key generation
import 'dart:math' show Random;
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 25, 2026: import counterparty model and invoice inspector dialog
// Gene - Dec, 30, 2026: import BSP default FX rates for multi-currency POS billing
import '../core/bir/annual_returns_fx_service.dart';
import '../core/bir/tax_calculator_service.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
import '../widgets/invoice_inspector_sheet.dart';
import '../widgets/neumorphic_widgets.dart';
import '../widgets/shared_components.dart';

class InvoicingPosScreen extends StatefulWidget {
  final TaxpayerProfileModel? activeTaxpayer;
  final IesApiClient api;
  final VoidCallback onInvoiceCreated;

  const InvoicingPosScreen({
    super.key,
    required this.activeTaxpayer,
    required this.api,
    required this.onInvoiceCreated,
  });

  @override
  State<InvoicingPosScreen> createState() => _InvoicingPosScreenState();
}

class _InvoicingPosScreenState extends State<InvoicingPosScreen> {
  final _buyerNameCtrl = TextEditingController(text: 'Manila Enterprise Corp.');
  final _buyerTinCtrl = TextEditingController(text: '008222333');
  // Gene - Dec, 25, 2026: buyer branch code controller, saved counterparties state, and dedicated scroll controller
  final _scrollCtrl = ScrollController();
  final _buyerBranchCdCtrl = TextEditingController(text: '0000');
  final _oscaIdCtrl = TextEditingController();
  final _refEisIdCtrl = TextEditingController();
  final _itemNameCtrl = TextEditingController(text: 'Enterprise Cloud POS License');
  final _qtyCtrl = TextEditingController(text: '1');
  final _unitPriceCtrl = TextEditingController(text: '50000');
  // Gene - Dec, 30, 2026: SKU catalog, currency/FX, and due date state for enterprise POS
  final _itemCodeCtrl = TextEditingController();
  final _fxRateCtrl = TextEditingController(text: '1.0');
  final _dueDateCtrl = TextEditingController();
  List<CounterpartyModel> _counterparties = const [];
  String? _selectedCounterpartyId;
  List<ProductCatalogItemModel> _catalog = const [];
  String? _selectedSkuId;
  String _itemUnit = 'PCS';
  String _curCd = 'PHP';

  String _systemType = 'CAS';
  String _docType = '01';
  String _correctionCd = '01';
  String _transClass = 'B2B';
  String _buyerCategory = 'REGULAR';
  String _taxClassification = 'VATABLE';
  String? _atcCode = 'WC160';
  String _branchCd = '0000';
  bool _priceIncludesVat = false;
  bool _isPaid = false;
  String? _validationError;
  bool _submitting = false;
  StoredInvoiceModel? _lastCreated;
  // Gene - Dec, 25, 2026: keep a per-draft Idempotency-Key across retries until fields change or submit succeeds
  String? _draftIdempotencyKey;

  bool get _canIssueInvoice =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canIssueInvoice ?? false);

  String _nextIdempotencyKey() {
    final rng = Random.secure();
    final hex = List.generate(
      16,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'ui-$hex';
  }

  void _invalidateDraftKey() {
    _draftIdempotencyKey = null;
  }

  @override
  void initState() {
    super.initState();
    _syncBranchWithTaxpayer();
    _loadCounterparties();
    // Gene - Dec, 30, 2026: load workspace SKU catalog and watch FX/due date edits
    _loadCatalog();
    for (final ctrl in [
      _buyerNameCtrl,
      _buyerTinCtrl,
      _buyerBranchCdCtrl,
      _oscaIdCtrl,
      _refEisIdCtrl,
      _itemCodeCtrl,
      _itemNameCtrl,
      _qtyCtrl,
      _unitPriceCtrl,
      _fxRateCtrl,
      _dueDateCtrl,
    ]) {
      ctrl.addListener(_invalidateDraftKey);
    }
  }

  // Gene - Dec, 25, 2026: load saved counterparties and ignore failures on legacy servers
  Future<void> _loadCounterparties() async {
    try {
      final list = await widget.api.fetchCounterparties();
      if (!mounted) return;
      setState(() {
        _counterparties = list;
        if (_selectedCounterpartyId != null &&
            !list.any((c) => c.id == _selectedCounterpartyId)) {
          _selectedCounterpartyId = null;
        }
      });
    } catch (_) {
      // Ignore on legacy servers without counterparties endpoint.
    }
  }

  // Gene - Dec, 30, 2026: load SKU catalog items and apply selected SKU to POS line and currency
  Future<void> _loadCatalog() async {
    try {
      final items = await widget.api.fetchProductCatalog(activeOnly: true);
      if (!mounted) return;
      setState(() {
        _catalog = items;
        if (_selectedSkuId != null &&
            !items.any((s) => s.id == _selectedSkuId)) {
          _selectedSkuId = null;
        }
      });
    } catch (_) {
      // Ignore on legacy servers without catalog endpoint.
    }
  }

  void _applyCatalogSku(ProductCatalogItemModel sku) {
    _invalidateDraftKey();
    const validTax = {'VATABLE', 'VAT_EXEMPT', 'ZERO_RATED'};
    setState(() {
      _selectedSkuId = sku.id;
      _itemCodeCtrl.text = sku.itemCode;
      _itemNameCtrl.text = sku.itemName;
      _itemUnit = sku.unit.trim().isEmpty ? 'UNIT' : sku.unit.trim();
      _unitPriceCtrl.text = sku.unitPrice.toStringAsFixed(2);
      _priceIncludesVat = sku.priceIncludesVat;
      _taxClassification = validTax.contains(sku.taxClassification)
          ? sku.taxClassification
          : 'VATABLE';
      _atcCode = (sku.defaultAtcCode != null &&
              birAtcCatalog.containsKey(sku.defaultAtcCode))
          ? sku.defaultAtcCode
          : null;
      final nextCur = sku.currencyCode.trim().toUpperCase();
      _curCd = nextCur.isEmpty ? 'PHP' : nextCur;
      _fxRateCtrl.text = _curCd == 'PHP'
          ? '1.0'
          : (defaultBspFxRates[_curCd] ?? 1.0).toString();
      _validationError = null;
    });
  }

  Future<void> _openManageSkusDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _ManageSkusDialog(api: widget.api),
    );
    await _loadCatalog();
  }

  void _applyCounterparty(String? id) {
    _invalidateDraftKey();
    if (id == null || id.isEmpty) {
      setState(() => _selectedCounterpartyId = null);
      return;
    }
    final cp = _counterparties.where((c) => c.id == id).firstOrNull;
    if (cp == null) return;
    const validCats = {'REGULAR', 'SENIOR_CITIZEN', 'PWD', 'SOLO_PARENT'};
    setState(() {
      _selectedCounterpartyId = cp.id;
      _buyerNameCtrl.text = cp.registeredName;
      _buyerTinCtrl.text = cp.tin ?? '';
      _buyerBranchCdCtrl.text = cp.branchCd.isEmpty ? '0000' : cp.branchCd;
      _buyerCategory = validCats.contains(cp.buyerCategory)
          ? cp.buyerCategory
          : 'REGULAR';
      if ((_atcCode == null || _atcCode!.isEmpty) &&
          cp.defaultAtcCode != null &&
          cp.defaultAtcCode!.isNotEmpty &&
          birAtcCatalog.containsKey(cp.defaultAtcCode)) {
        _atcCode = cp.defaultAtcCode;
      }
      _validationError = null;
    });
  }

  void _applyPhPreset(String preset) {
    _invalidateDraftKey();
    setState(() {
      _validationError = null;
      switch (preset) {
        case 'VATABLE_GOODS':
          _docType = '01';
          _transClass = 'B2B';
          _buyerCategory = 'REGULAR';
          _itemNameCtrl.text = 'Commercial Goods (12% VAT)';
          _qtyCtrl.text = '1';
          _unitPriceCtrl.text = '10000';
          _taxClassification = 'VATABLE';
          _priceIncludesVat = false;
          _atcCode = null;
        case 'PROF_SERVICES_WC010':
          _docType = '02';
          _transClass = 'B2B';
          _buyerCategory = 'REGULAR';
          _itemNameCtrl.text = 'Professional & Consultancy Services';
          _qtyCtrl.text = '1';
          _unitPriceCtrl.text = '25000';
          _taxClassification = 'VATABLE';
          _priceIncludesVat = false;
          _atcCode = 'WC010';
        case 'SC_PWD_MEAL':
          _docType = '01';
          _transClass = 'B2C';
          _buyerCategory = 'SENIOR_CITIZEN';
          if (_oscaIdCtrl.text.trim().isEmpty) {
            _oscaIdCtrl.text = 'OSCA-2026-0001';
          }
          _itemNameCtrl.text = 'Restaurant Meal (SC/PWD VAT-Exempt 20%)';
          _qtyCtrl.text = '1';
          _unitPriceCtrl.text = '1120';
          _taxClassification = 'VATABLE';
          _priceIncludesVat = true;
          _atcCode = null;
        case 'ZERO_RATED_EXPORT':
          _docType = '01';
          _transClass = 'EXPORT';
          _buyerCategory = 'REGULAR';
          _itemNameCtrl.text = 'Zero-Rated Export Goods / Services';
          _qtyCtrl.text = '1';
          _unitPriceCtrl.text = '50000';
          _taxClassification = 'ZERO_RATED';
          _priceIncludesVat = false;
          _atcCode = null;
      }
    });
  }

  void _syncBranchWithTaxpayer() {
    final branches = widget.activeTaxpayer?.branches ?? const [];
    if (branches.isEmpty) {
      _branchCd = '0000';
      return;
    }
    if (!branches.any((b) => b.branchCd == _branchCd)) {
      _branchCd = branches.first.branchCd;
    }
  }

  // Gene - Dec, 25, 2026: clamp selected branch, reload counterparties on api change, and reset draft idempotency key
  @override
  void didUpdateWidget(covariant InvoicingPosScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTaxpayer?.id != widget.activeTaxpayer?.id) {
      _syncBranchWithTaxpayer();
      _invalidateDraftKey();
    }
    if (oldWidget.api != widget.api) {
      _loadCounterparties();
      // Gene - Dec, 30, 2026: reload SKU catalog when API backend changes
      _loadCatalog();
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _buyerNameCtrl.dispose();
    _buyerTinCtrl.dispose();
    _buyerBranchCdCtrl.dispose();
    _oscaIdCtrl.dispose();
    _refEisIdCtrl.dispose();
    _itemCodeCtrl.dispose();
    _itemNameCtrl.dispose();
    _qtyCtrl.dispose();
    _unitPriceCtrl.dispose();
    _fxRateCtrl.dispose();
    _dueDateCtrl.dispose();
    super.dispose();
  }

  double get _effectiveFxRate {
    if (_curCd == 'PHP') return 1.0;
    final parsed = double.tryParse(_fxRateCtrl.text.trim());
    return (parsed != null && parsed.isFinite && parsed > 0) ? parsed : 1.0;
  }

  /*
  Map<String, double> get _preview {
    return EoptPreviewCalculator.compute(
      qty: double.tryParse(_qtyCtrl.text) ?? 1,
      unitPrice: double.tryParse(_unitPriceCtrl.text) ?? 0,
      priceIncludesVat: _priceIncludesVat,
      taxClassification: _taxClassification,
      buyerCategory: _buyerCategory,
      atcCode: _atcCode,
      // Gene - Dec, 23, 2026: pass seller tax type so NON_VAT previews show 0% VAT
      sellerTaxType: widget.activeTaxpayer?.taxType ?? 'VAT',
    );
  }
  */
  // Gene - Dec, 30, 2026: convert foreign currency unit price to PHP for statutory preview
  Map<String, double> get _preview {
    final unitInput = double.tryParse(_unitPriceCtrl.text) ?? 0;
    return EoptPreviewCalculator.compute(
      qty: double.tryParse(_qtyCtrl.text) ?? 1,
      unitPrice: unitInput * _effectiveFxRate,
      priceIncludesVat: _priceIncludesVat,
      taxClassification: _taxClassification,
      buyerCategory: _buyerCategory,
      atcCode: _atcCode,
      sellerTaxType: widget.activeTaxpayer?.taxType ?? 'VAT',
    );
  }

  // Gene - Dec, 23, 2026: validate buyer name, item name, positive amounts, B2B TIN, and memo RefEisUniqueId before submit
  String? _validateForm() {
    if (_buyerNameCtrl.text.trim().isEmpty) {
      return 'Buyer Registered Name is required.';
    }
    if (_itemNameCtrl.text.trim().isEmpty) {
      return 'Item / Service Description is required.';
    }
    final qty = double.tryParse(_qtyCtrl.text.trim());
    if (qty == null || !qty.isFinite || qty <= 0) {
      return 'Qty must be a positive number.';
    }
    final unitPrice = double.tryParse(_unitPriceCtrl.text.trim());
    if (unitPrice == null || !unitPrice.isFinite || unitPrice <= 0) {
      // return 'Unit Price (PHP) must be greater than 0.';
      return 'Unit Price ($_curCd) must be greater than 0.';
    }
    // Gene - Dec, 30, 2026: validate BSP FX rate and optional due date
    if (_curCd != 'PHP') {
      final fx = double.tryParse(_fxRateCtrl.text.trim());
      if (fx == null || !fx.isFinite || fx <= 0) {
        return 'BSP FX Rate must be greater than 0 for $_curCd.';
      }
    }
    final due = _dueDateCtrl.text.trim();
    if (due.isNotEmpty && !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(due)) {
      return 'Due Date must follow YYYY-MM-DD format.';
    }
    if (_transClass == 'B2B') {
      final tinDigits = _buyerTinCtrl.text.replaceAll(RegExp(r'[\s-]+'), '');
      if (!RegExp(r'^\d{9}(\d{3,4})?$').hasMatch(tinDigits)) {
        return 'B2B Buyer TIN must be 9 numeric digits (optionally with 3-4 digit branch code).';
      }
    }
    if (_docType == '03' || _docType == '04') {
      final ref = _refEisIdCtrl.text.trim().toUpperCase();
      if (!RegExp(r'^\d{8}[A-Z0-9]{8}\d{8}$').hasMatch(ref)) {
        return 'Credit/Debit Memo requires a 24-character Ref EisUniqueId.';
      }
    }
    return null;
  }

  Future<void> _submit({bool forceInvalid = false}) async {
    if (_submitting) return;
    if (!forceInvalid) {
      final err = _validateForm();
      if (err != null) {
        setState(() => _validationError = err);
        return;
      }
    }
    setState(() {
      _submitting = true;
      _validationError = null;
    });
    final idempotencyKey = _draftIdempotencyKey ??= _nextIdempotencyKey();
    final branches = widget.activeTaxpayer?.branches ?? const [];
    final effectiveBranchCd =
        branches.isEmpty || branches.any((b) => b.branchCd == _branchCd)
            ? _branchCd
            : branches.first.branchCd;
    try {
      /*
      final created = await widget.api.createInvoice(
        {
          if (widget.activeTaxpayer != null) 'taxpayerId': widget.activeTaxpayer!.id,
          'branchCd': effectiveBranchCd,
          'sourceSystem': 'IES_UI',
          'systemType': _systemType,
          'docType': _docType,
          // Gene - Dec, 5, 2026: send CorrectionCd and RefEisUniqueId for Credit/Debit Memos
          if (_docType == '03' || _docType == '04') ...{
            'corrYN': 'Y',
            'correctionCd': _correctionCd,
            if (_refEisIdCtrl.text.trim().isNotEmpty)
              'refEisUniqueId': _refEisIdCtrl.text.trim().toUpperCase(),
          },
          'transClass': _transClass,
          'isPaid': _isPaid,
          'buyerName': _buyerNameCtrl.text.trim(),
          'buyerTin': _buyerTinCtrl.text.trim().isEmpty ? null : _buyerTinCtrl.text.trim(),
          'buyerBranchCd': _buyerBranchCdCtrl.text.trim().isEmpty
              ? null
              : _buyerBranchCdCtrl.text.trim(),
          'buyerCategory': _buyerCategory,
          'osacaPwdId': _oscaIdCtrl.text.trim().isEmpty ? null : _oscaIdCtrl.text.trim(),
          'forceInvalidPayload': forceInvalid,
          'items': [
            {
              'itemNm': _itemNameCtrl.text.trim(),
              'qty': double.tryParse(_qtyCtrl.text.trim()) ?? 1,
              'unitPrice': double.tryParse(_unitPriceCtrl.text.trim()) ?? 0,
              'priceIncludesVat': _priceIncludesVat,
              'taxClassification': _taxClassification,
              'atcCode': _atcCode,
            },
          ],
        },
        idempotencyKey: idempotencyKey,
      );
      */
      // Gene - Dec, 30, 2026: submit invoice with SKU itemCd/unit, currency FX rate, and dueDate
      final fxRate = _curCd == 'PHP'
          ? 1.0
          : (double.tryParse(_fxRateCtrl.text.trim()) ?? 1.0);
      final dueDate = _dueDateCtrl.text.trim();
      final created = await widget.api.submitInvoice(
        {
          if (widget.activeTaxpayer != null) 'taxpayerId': widget.activeTaxpayer!.id,
          'branchCd': effectiveBranchCd,
          'sourceSystem': 'IES_UI',
          'systemType': _systemType,
          'docType': _docType,
          if (_docType == '03' || _docType == '04') ...{
            'corrYN': 'Y',
            'correctionCd': _correctionCd,
            if (_refEisIdCtrl.text.trim().isNotEmpty)
              'refEisUniqueId': _refEisIdCtrl.text.trim().toUpperCase(),
          },
          'transClass': _transClass,
          'isPaid': _isPaid,
          'buyerName': _buyerNameCtrl.text.trim(),
          'buyerTin': _buyerTinCtrl.text.trim().isEmpty ? null : _buyerTinCtrl.text.trim(),
          'buyerBranchCd': _buyerBranchCdCtrl.text.trim().isEmpty
              ? null
              : _buyerBranchCdCtrl.text.trim(),
          'buyerCategory': _buyerCategory,
          'osacaPwdId': _oscaIdCtrl.text.trim().isEmpty ? null : _oscaIdCtrl.text.trim(),
          'forceInvalidPayload': forceInvalid,
          'items': [
            {
              if (_itemCodeCtrl.text.trim().isNotEmpty)
                'itemCd': _itemCodeCtrl.text.trim(),
              'unit': _itemUnit,
              'itemNm': _itemNameCtrl.text.trim(),
              'qty': double.tryParse(_qtyCtrl.text.trim()) ?? 1,
              'unitPrice': double.tryParse(_unitPriceCtrl.text.trim()) ?? 0,
              'priceIncludesVat': _priceIncludesVat,
              'taxClassification': _taxClassification,
              'atcCode': _atcCode,
            },
          ],
        },
        idempotencyKey: idempotencyKey,
        curCd: _curCd,
        fxRate: fxRate,
        dueDate: dueDate.isEmpty ? null : dueDate,
      );
      _draftIdempotencyKey = null;
      if (!mounted) return;
      setState(() => _lastCreated = created);
      widget.onInvoiceCreated();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'BIR EIS Response: ${created.ackCode} (${created.eisUniqueId})',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final branches = widget.activeTaxpayer?.branches ?? const [];
    final preview = _preview;

    return ListView(
      controller: _scrollCtrl,
      padding: const EdgeInsets.all(16),
      children: [
        // SectionCard(
        //   title: 'EOPT (RR 7-2024) Sales / Service Invoice & POS Builder',
        SectionCard(
          icon: Icons.point_of_sale_rounded,
          title: 'EOPT (RR 7-2024) Sales / Service Invoice & POS Builder',
          subtitle:
              'Automatically computes 12% VAT, Senior Citizen / PWD 20% VAT-Exempt discounts, Zero-Rated, and RR 6-2026 CWT ATC.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Gene - Dec, 30, 2026: keep metadata dropdowns dense so submit button stays above fold on 1280x860
              // Wrap(
              //   spacing: 12,
              //   runSpacing: 12,
              //   ...
              // ),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  // Gene - Nov, 20, 2026: Added isExpanded: true and ellipsis overflow so DropdownButtonFormField never overflows inside SizedBox constraints.
                  // SizedBox(
                  //   width: 180,
                  //   child: DropdownButtonFormField<String>(
                  //     initialValue: _systemType,
                  //     decoration: const InputDecoration(
                  //       labelText: 'BIR Profile',
                  //       border: OutlineInputBorder(),
                  //     ),
                  //     items: const [
                  //       DropdownMenuItem(value: 'CAS', child: Text('CAS v2.01')),
                  //       DropdownMenuItem(value: 'POS', child: Text('CRM / POS v2.01')),
                  //     ],
                  //     onChanged: (v) => setState(() => _systemType = v ?? 'CAS'),
                  //   ),
                  // ),
                  SizedBox(
                    width: 165,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _systemType,
                      decoration: const InputDecoration(
                        labelText: 'BIR Profile',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'CAS',
                          child: Text('CAS v2.01', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'POS',
                          child: Text('CRM / POS v2.01', overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      onChanged: (v) {
                        _invalidateDraftKey();
                        setState(() => _systemType = v ?? 'CAS');
                      },
                    ),
                  ),
                  // SizedBox(
                  //   width: 210,
                  //   child: DropdownButtonFormField<String>(
                  //     initialValue: _docType,
                  //     decoration: const InputDecoration(
                  //       labelText: 'Document Type (RR 7-2024)',
                  //       border: OutlineInputBorder(),
                  //     ),
                  //     items: const [
                  //       DropdownMenuItem(value: '01', child: Text('01 - Sales Invoice')),
                  //       DropdownMenuItem(value: '02', child: Text('02 - Service Invoice')),
                  //     ],
                  //     onChanged: (v) => setState(() => _docType = v ?? '01'),
                  //   ),
                  // ),
                  /*
                  SizedBox(
                    width: 210,
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _docType,
                      decoration: const InputDecoration(
                        labelText: 'Document Type (RR 7-2024)',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: '01',
                          child: Text('01 - Sales Invoice', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: '02',
                          child: Text('02 - Service Invoice', overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      onChanged: (v) => setState(() => _docType = v ?? '01'),
                    ),
                  ),
                  */
                  // Gene - Dec, 5, 2026: add Credit Memo (03) and Debit Memo (04) document types
                  SizedBox(
                    width: 200,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('docType-$_docType'),
                      isExpanded: true,
                      initialValue: _docType,
                      decoration: const InputDecoration(
                        labelText: 'Document Type (RR 7-2024)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: '01',
                          child: Text('01 - Sales Invoice', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: '02',
                          child: Text('02 - Service Invoice', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: '03',
                          child: Text('03 - Credit Memo', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: '04',
                          child: Text('04 - Debit Memo', overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      onChanged: (v) {
                        _invalidateDraftKey();
                        setState(() => _docType = v ?? '01');
                      },
                    ),
                  ),
                  // Gene - Dec, 25, 2026: widen transaction class field so label stays legible at 2.0x text scale
                  SizedBox(
                    width: 185,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('transClass-$_transClass'),
                      isExpanded: true,
                      initialValue: _transClass,
                      decoration: const InputDecoration(
                        labelText: 'Transaction Class',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 'B2B', child: Text('B2B')),
                        DropdownMenuItem(value: 'B2C', child: Text('B2C')),
                        DropdownMenuItem(value: 'EXPORT', child: Text('EXPORT')),
                        DropdownMenuItem(value: 'GOVT', child: Text('GOVT')),
                      ],
                      onChanged: (v) {
                        _invalidateDraftKey();
                        setState(() => _transClass = v ?? 'B2B');
                      },
                    ),
                  ),
                  if (branches.isNotEmpty)
                    SizedBox(
                      width: 220,
                      // Gene - Dec, 25, 2026: key branch dropdown on activeTaxpayer id so switching taxpayers resets internal FormField state
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('branch-${widget.activeTaxpayer?.id}'),
                        isExpanded: true,
                        initialValue: branches.any((b) => b.branchCd == _branchCd)
                            ? _branchCd
                            : branches.first.branchCd,
                        decoration: const InputDecoration(
                          labelText: 'Issuing Branch Code',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: branches
                            .map((b) => DropdownMenuItem(
                                  value: b.branchCd,
                                  child: Text(
                                    '${b.branchCd} - ${b.branchName}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          _invalidateDraftKey();
                          setState(() => _branchCd = v ?? '0000');
                        },
                      ),
                    ),
                  // Gene - Dec, 5, 2026: show reference EisUniqueId and CorrectionCd for Credit/Debit Memos
                  if (_docType == '03' || _docType == '04') ...[
                    SizedBox(
                      width: 230,
                      child: TextField(
                        controller: _refEisIdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Ref EisUniqueId (24 chars)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _correctionCd,
                        decoration: const InputDecoration(
                          labelText: 'CorrectionCd',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: '01',
                            child: Text('01 - Return / Cancellation', overflow: TextOverflow.ellipsis),
                          ),
                          DropdownMenuItem(
                            value: '02',
                            child: Text('02 - Price Adjustment', overflow: TextOverflow.ellipsis),
                          ),
                          DropdownMenuItem(
                            value: '03',
                            child: Text('03 - Tax Rate / Class Fix', overflow: TextOverflow.ellipsis),
                          ),
                          DropdownMenuItem(
                            value: '04',
                            child: Text('04 - Error / Re-issue', overflow: TextOverflow.ellipsis),
                          ),
                        ],
                        onChanged: (v) =>
                            setState(() => _correctionCd = v ?? '01'),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              // Gene - Dec, 25, 2026: include saved counterparty quick-fill inside buyer wrap so form stays compact
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: 195,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('cp-$_selectedCounterpartyId-${_counterparties.length}'),
                      isExpanded: true,
                      initialValue: _selectedCounterpartyId ?? '',
                      decoration: const InputDecoration(
                        labelText: 'Saved Counterparty Quick-Fill',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        DropdownMenuItem<String>(
                          value: '',
                          child: Text(
                            _counterparties.isEmpty
                                ? 'Manual Entry (No saved)'
                                : 'Manual Entry / Custom Buyer',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        ..._counterparties.map(
                          (cp) => DropdownMenuItem<String>(
                            value: cp.id,
                            child: Text(
                              '${cp.registeredName}${cp.tin != null && cp.tin!.isNotEmpty ? ' (${cp.tin}-${cp.branchCd})' : ''}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: _applyCounterparty,
                    ),
                  ),
                  SizedBox(
                    width: 195,
                    child: TextField(
                      controller: _buyerNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Buyer Registered Name',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 135,
                    child: TextField(
                      controller: _buyerTinCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Buyer TIN (9 digits)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  // Gene - Dec, 25, 2026: editable buyer branch code filled by counterparty quick-fill
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _buyerBranchCdCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Buyer BranchCd',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 175,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('buyerCat-$_buyerCategory'),
                      isExpanded: true,
                      initialValue: _buyerCategory,
                      decoration: const InputDecoration(
                        labelText: 'Buyer Category',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'REGULAR',
                          child: Text('Regular', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'SENIOR_CITIZEN',
                          child: Text('Senior Citizen (20% Off)', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'PWD',
                          child: Text('PWD (20% Off)', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'SOLO_PARENT',
                          child: Text('Solo Parent', overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      onChanged: (v) {
                        _invalidateDraftKey();
                        setState(() => _buyerCategory = v ?? 'REGULAR');
                      },
                    ),
                  ),
                  if (_buyerCategory == 'SENIOR_CITIZEN' || _buyerCategory == 'PWD')
                    SizedBox(
                      width: 200,
                      child: TextField(
                        controller: _oscaIdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'OSCA / PWD ID #',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              // Gene - Dec, 30, 2026: compact SKU quick-ring row + inline horizontal SKU chips so CTA fits above fold on 1280x860
              LayoutBuilder(
                builder: (context, constraints) {
                  final picker = SizedBox(
                    width: 210,
                    child: DropdownButtonFormField<String>(
                      key: const Key('pos_sku_catalog_picker'),
                      isExpanded: true,
                      initialValue: _selectedSkuId ?? '',
                      decoration: const InputDecoration(
                        labelText: 'SKU Catalog Quick-Ring',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        DropdownMenuItem<String>(
                          value: '',
                          child: Text(
                            _catalog.isEmpty
                                ? 'Custom Line Item (No SKUs)'
                                : 'Select a catalog SKU...',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        ..._catalog.map(
                          (sku) => DropdownMenuItem<String>(
                            value: sku.id,
                            child: Text(
                              '${sku.itemCode} · ${sku.itemName} (${sku.currencyCode} ${sku.unitPrice.toStringAsFixed(2)})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (id) {
                        if (id == null || id.isEmpty) {
                          setState(() => _selectedSkuId = null);
                          return;
                        }
                        final match =
                            _catalog.where((s) => s.id == id).firstOrNull;
                        if (match != null) _applyCatalogSku(match);
                      },
                    ),
                  );
                  final manageBtn = OutlinedButton.icon(
                    key: const Key('pos_manage_skus_btn'),
                    onPressed: _openManageSkusDialog,
                    icon: const Icon(Icons.inventory_rounded, size: 16),
                    label: const Text('Manage SKUs'),
                  );
                  final chipRow = _catalog.isEmpty
                      ? null
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: _catalog.map((sku) {
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(
                                    Icons.sell_outlined,
                                    size: 14,
                                  ),
                                  label: Text(
                                    '${sku.itemCode} · ${sku.itemName} (${sku.currencyCode} ${sku.unitPrice.toStringAsFixed(2)})',
                                  ),
                                  onPressed: () => _applyCatalogSku(sku),
                                ),
                              );
                            }).toList(),
                          ),
                        );
                  if (constraints.maxWidth >= 680 && chipRow != null) {
                    return Row(
                      children: [
                        picker,
                        const SizedBox(width: 8),
                        manageBtn,
                        const SizedBox(width: 8),
                        Expanded(child: chipRow),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [picker, manageBtn],
                      ),
                      if (chipRow != null) ...[
                        const SizedBox(height: 6),
                        chipRow,
                      ],
                    ],
                  );
                },
              ),
              // Gene - Dec, 25, 2026: quick PH tax presets inline above line item inputs
              // const SizedBox(height: 10),
              // Wrap(spacing: 10, runSpacing: 10, ...),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    // avatar: const Icon(Icons.inventory_2_outlined, size: 16),
                    avatar: const Icon(Icons.inventory_2_outlined, size: 15),
                    label: const Text('VATable Goods (12%)'),
                    onPressed: () => _applyPhPreset('VATABLE_GOODS'),
                  ),
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    // avatar: const Icon(Icons.work_outline_rounded, size: 16),
                    avatar: const Icon(Icons.work_outline_rounded, size: 15),
                    label: const Text('Prof. Services + CWT (WC010)'),
                    onPressed: () => _applyPhPreset('PROF_SERVICES_WC010'),
                  ),
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    // avatar: const Icon(Icons.restaurant_rounded, size: 16),
                    avatar: const Icon(Icons.restaurant_rounded, size: 15),
                    label: const Text('SC/PWD Meal (VAT-Incl)'),
                    onPressed: () => _applyPhPreset('SC_PWD_MEAL'),
                  ),
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    // avatar: const Icon(Icons.flight_takeoff_rounded, size: 16),
                    avatar: const Icon(Icons.flight_takeoff_rounded, size: 15),
                    label: const Text('Zero-Rated Export'),
                    onPressed: () => _applyPhPreset('ZERO_RATED_EXPORT'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  // SizedBox(width: 215, ...), SizedBox(width: 105, ...), SizedBox(width: 135, ...),
                  SizedBox(
                    width: 175,
                    child: TextField(
                      controller: _itemNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Item / Service Description',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  // SizedBox(
                  //   width: 100,
                  // Gene - Dec, 25, 2026: compact Qty field so line item row fits cleanly on 1280px
                  SizedBox(
                    width: 68,
                    child: TextField(
                      controller: _qtyCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Qty',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _unitPriceCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      // decoration: const InputDecoration(labelText: 'Unit Price (PHP)', ...),
                      decoration: InputDecoration(
                        labelText: 'Unit Price ($_curCd)',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  // Gene - Dec, 30, 2026: add multi-currency dropdown, BSP FX rate field, and due date input
                  SizedBox(
                    width: 90,
                    child: DropdownButtonFormField<String>(
                      key: const Key('pos_currency_dropdown'),
                      isExpanded: true,
                      initialValue: _curCd,
                      decoration: const InputDecoration(
                        labelText: 'Currency',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: defaultBspFxRates.keys
                          .map(
                            (code) => DropdownMenuItem<String>(
                              value: code,
                              child: Text(code),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        _invalidateDraftKey();
                        final next = v ?? 'PHP';
                        setState(() {
                          _curCd = next;
                          _fxRateCtrl.text =
                              (defaultBspFxRates[next] ?? 1.0).toString();
                        });
                      },
                    ),
                  ),
                  if (_curCd != 'PHP')
                    SizedBox(
                      width: 120,
                      child: TextField(
                        key: const Key('pos_fx_rate_field'),
                        controller: _fxRateCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'BSP FX ($_curCd)',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  SizedBox(
                    width: 140,
                    child: TextField(
                      key: const Key('pos_due_date_field'),
                      controller: _dueDateCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Due Date (YYYY-MM-DD)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  // Gene - Nov, 20, 2026: Added isExpanded: true and ellipsis overflow to VAT Classification & CWT ATC DropdownButtonFormFields.
                  // SizedBox(
                  //   width: 180,
                  //   child: DropdownButtonFormField<String>(
                  //     initialValue: _taxClassification,
                  //     decoration: const InputDecoration(
                  //       labelText: 'VAT Classification',
                  //       border: OutlineInputBorder(),
                  //     ),
                  //     items: const [
                  //       DropdownMenuItem(value: 'VATABLE', child: Text('12% VATable')),
                  //       DropdownMenuItem(value: 'VAT_EXEMPT', child: Text('VAT-Exempt')),
                  //       DropdownMenuItem(value: 'ZERO_RATED', child: Text('Zero-Rated (0%)')),
                  //     ],
                  //     onChanged: (v) => setState(() => _taxClassification = v ?? 'VATABLE'),
                  //   ),
                  // ),
                  // SizedBox(
                  //   width: 210,
                  //   child: DropdownButtonFormField<String?>(
                  //     initialValue: _atcCode,
                  //     decoration: const InputDecoration(
                  //       labelText: 'CWT ATC (RR 6-2026)',
                  //       border: OutlineInputBorder(),
                  //     ),
                  //     items: const [
                  //       DropdownMenuItem(value: null, child: Text('None (No CWT)')),
                  //       DropdownMenuItem(value: 'WC160', child: Text('WC160 - Services (2%)')),
                  //       DropdownMenuItem(value: 'WC158', child: Text('WC158 - Goods (1%)')),
                  //       DropdownMenuItem(value: 'WI010', child: Text('WI010 - Prof Ind (5%)')),
                  //       DropdownMenuItem(value: 'WC010', child: Text('WC010 - Prof Corp (10%)')),
                  //       DropdownMenuItem(value: 'WC100', child: Text('WC100 - Rentals (5%)')),
                  //     ],
                  //     onChanged: (v) => setState(() => _atcCode = v),
                  //   ),
                  // ),
                  // SizedBox(width: 155, ...), SizedBox(width: 200, ...),
                  SizedBox(
                    width: 130,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('taxClass-$_taxClassification'),
                      isExpanded: true,
                      initialValue: _taxClassification,
                      decoration: const InputDecoration(
                        labelText: 'VAT Classification',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'VATABLE',
                          child: Text('12% VATable', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'VAT_EXEMPT',
                          child: Text('VAT-Exempt', overflow: TextOverflow.ellipsis),
                        ),
                        DropdownMenuItem(
                          value: 'ZERO_RATED',
                          child: Text('Zero-Rated (0%)', overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      onChanged: (v) {
                        _invalidateDraftKey();
                        setState(() => _taxClassification = v ?? 'VATABLE');
                      },
                    ),
                  ),
                  // Gene - Dec, 5, 2026: expose all 16 PH EWT ATC codes from birAtcCatalog
                  SizedBox(
                    width: 165,
                    child: DropdownButtonFormField<String?>(
                      key: ValueKey('atc-$_atcCode'),
                      isExpanded: true,
                      initialValue: _atcCode,
                      decoration: const InputDecoration(
                        labelText: 'CWT ATC (RR 6-2026)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None (No CWT)', overflow: TextOverflow.ellipsis),
                        ),
                        ...birAtcCatalog.values.map(
                          (atc) => DropdownMenuItem<String?>(
                            value: atc.code,
                            child: Text(
                              '${atc.code} - ${(atc.rate * 100).toStringAsFixed(0)}% (${atc.nature})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) {
                        _invalidateDraftKey();
                        setState(() => _atcCode = v);
                      },
                    ),
                  ),
                ],
              ),
              // const SizedBox(height: 10),
              // Wrap(spacing: 16, ...),
              // const Divider(height: 16),
              // Live EOPT Calculation Preview Bar
              // Wrap(
              //   spacing: 24,
              //   runSpacing: 8,
              //   children: [
              //     _metricChip('Gross Sales', formatPhp(preview['gross'] ?? 0)),
              //     _metricChip('SC/PWD Discount', formatPhp(preview['discount'] ?? 0)),
              //     _metricChip('Net Sales', formatPhp(preview['netSales'] ?? 0)),
              //     _metricChip('12% VAT', formatPhp(preview['vat'] ?? 0)),
              //     _metricChip('CWT Withheld', formatPhp(preview['cwt'] ?? 0)),
              //     _metricChip('Net Amount Due', formatPhp(preview['totalDue'] ?? 0),
              //         bold: true),
              //   ],
              // ),
              // Gene - Nov, 20, 2026: Recessed NeumorphicWell EOPT calculation bar with accent Net Amount Due pill.
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  FilterChip(
                    visualDensity: VisualDensity.compact,
                    selected: _priceIncludesVat,
                    label: const Text('Unit Price is VAT-Inclusive'),
                    onSelected: (v) {
                      _invalidateDraftKey();
                      setState(() => _priceIncludesVat = v);
                    },
                  ),
                  FilterChip(
                    visualDensity: VisualDensity.compact,
                    selected: _isPaid,
                    label: const Text('Paid Immediately (Cash / POS)'),
                    onSelected: (v) {
                      _invalidateDraftKey();
                      setState(() => _isPaid = v);
                    },
                  ),
                ],
              ),
              const Divider(height: 10),
              NeumorphicWell(
                // borderRadius: 16,
                // padding: const EdgeInsets.all(12),
                borderRadius: 14,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _metricChip(context, 'Gross Sales', formatPhp(preview['gross'] ?? 0)),
                    _metricChip(context, 'SC/PWD Discount', formatPhp(preview['discount'] ?? 0)),
                    _metricChip(context, 'Net Sales', formatPhp(preview['netSales'] ?? 0)),
                    _metricChip(context, '12% VAT', formatPhp(preview['vat'] ?? 0)),
                    _metricChip(context, 'CWT Withheld', formatPhp(preview['cwt'] ?? 0)),
                    // Gene - Dec, 30, 2026: show foreign currency total alongside converted PHP total when curCd != PHP
                    if (_curCd != 'PHP')
                      _metricChip(
                        context,
                        'Foreign Total ($_curCd)',
                        '$_curCd ${((preview['totalDue'] ?? 0) / _effectiveFxRate).toStringAsFixed(2)}',
                      ),
                    _metricChip(
                      context,
                      // 'Net Amount Due',
                      _curCd == 'PHP'
                          ? 'Net Amount Due'
                          : 'PHP Statutory Total',
                      formatPhp(preview['totalDue'] ?? 0),
                      bold: true,
                    ),
                  ],
                ),
              ),
              if (_validationError != null) ...[
                const SizedBox(height: 12),
                // Gene - Dec, 25, 2026: announce form validation errors to screen readers via liveRegion
                Semantics(
                  container: true,
                  liveRegion: true,
                  child: NeumorphicWell(
                    borderRadius: 12,
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      _validationError!,
                      style: TextStyle(
                        color: EisNeumorphicTokens.of(context).danger,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
              // const SizedBox(height: 16),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: (_submitting || !_canIssueInvoice)
                        ? null
                        : () => _submit(),
                    icon: const Icon(Icons.send_rounded),
                    label: Text(
                      !_canIssueInvoice
                          ? 'View-only role (cannot issue invoices)'
                          : (_submitting
                              ? 'Signing JWS & Encrypting...'
                              : 'Sign JWS, Encrypt AES-256 & Transmit to BIR EIS'),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: (_submitting || !_canIssueInvoice)
                        ? null
                        : () => _submit(forceInvalid: true),
                    icon: const Icon(Icons.bug_report_outlined),
                    label: const Text('Test SYN004 Validation Rejection'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_lastCreated != null) ...[
          const SizedBox(height: 16),
          // SectionCard(
          //   title: 'Last BIR EIS Transmission Result (${_lastCreated!.ackCode})',
          //   subtitle: 'EisUniqueId: ${_lastCreated!.eisUniqueId}',
          //   trailing: StatusBadge(
          //     label: _lastCreated!.ackCode,
          //     color: statusColor(context, _lastCreated!.status),
          //   ),
          //   child: SelectableText(
          //     const JsonEncoder.withIndent('  ').convert({
          //       'receipt': _lastCreated!.lastReceipt,
          //       'payload': _lastCreated!.payload,
          //     }),
          //     style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          //   ),
          // ),
          // Gene - Nov, 20, 2026: Added icon and recessed NeumorphicWell for last transmission JSON.
          // Gene - Dec, 25, 2026: add Inspect Receipt & QR button for newly submitted invoice
          SectionCard(
            icon: Icons.receipt_rounded,
            title: 'Last BIR EIS Transmission Result (${_lastCreated!.ackCode})',
            subtitle: 'EisUniqueId: ${_lastCreated!.eisUniqueId}',
            trailing: StatusBadge(
              label: _lastCreated!.ackCode,
              color: statusColor(context, _lastCreated!.status),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      /*
                      onPressed: () => showInvoiceInspectorDialog(
                        context,
                        invoice: _lastCreated!,
                        api: widget.api,
                      ),
                      */
                      // Gene - Dec, 30, 2026: refresh parent shell when settlement updates the inspected invoice
                      onPressed: () => showInvoiceInspectorDialog(
                        context,
                        invoice: _lastCreated!,
                        api: widget.api,
                        onInvoiceUpdated: widget.onInvoiceCreated,
                      ),
                      icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                      label: const Text('Inspect Receipt & QR'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                NeumorphicWell(
                  borderRadius: 14,
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(
                    const JsonEncoder.withIndent('  ').convert({
                      'receipt': _lastCreated!.lastReceipt,
                      'payload': _lastCreated!.payload,
                    }),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  // Widget _metricChip(String label, String val, {bool bold = false}) {
  //   return Column(
  //     crossAxisAlignment: CrossAxisAlignment.start,
  //     children: [
  //       Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
  //       Text(
  //         val,
  //         style: TextStyle(
  //           fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
  //           fontSize: bold ? 15 : 13,
  //           fontFeatures: const [FontFeature.tabularFigures()],
  //         ),
  //       ),
  //     ],
  //   );
  // }
  Widget _metricChip(
    BuildContext context,
    String label,
    String val, {
    bool bold = false,
  }) {
    final tokens = EisNeumorphicTokens.of(context);
    final content = Semantics(
      container: true,
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              val,
              style: TextStyle(
                color: bold ? tokens.accentPrimary : tokens.textPrimary,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                fontSize: bold ? 16 : 13.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );

    if (!bold) return content;
    return NeumorphicSurface(
      depth: NeumorphicDepth.subtle,
      borderRadius: 12,
      tintColor: tokens.accentPrimary,
      borderColor: tokens.accentPrimary.withValues(alpha: 0.3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: content,
    );
  }
}

// Gene - Dec, 30, 2026: dialog to view, add, and delete workspace product/service SKUs
class _ManageSkusDialog extends StatefulWidget {
  final IesApiClient api;

  const _ManageSkusDialog({required this.api});

  @override
  State<_ManageSkusDialog> createState() => _ManageSkusDialogState();
}

class _ManageSkusDialogState extends State<_ManageSkusDialog> {
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _unitCtrl = TextEditingController(text: 'UNIT');
  final _priceCtrl = TextEditingController(text: '1000.00');
  String _currency = 'PHP';
  String _taxClass = 'VATABLE';
  String? _atcCode;
  bool _priceIncludesVat = false;
  List<ProductCatalogItemModel> _items = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _unitCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final list = await widget.api.fetchProductCatalog();
      if (mounted) {
        setState(() {
          _items = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _saveSku() async {
    final code = _codeCtrl.text.trim().toUpperCase();
    final name = _nameCtrl.text.trim();
    final price = double.tryParse(_priceCtrl.text.trim());
    if (code.isEmpty || name.isEmpty || price == null || price <= 0) {
      setState(() {
        _error = 'SKU Code, Name, and positive Unit Price are required.';
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.upsertProductCatalogItem(
        itemCode: code,
        itemName: name,
        unit: _unitCtrl.text.trim().isEmpty ? 'UNIT' : _unitCtrl.text.trim(),
        unitPrice: price,
        currencyCode: _currency,
        priceIncludesVat: _priceIncludesVat,
        taxClassification: _taxClass,
        defaultAtcCode: _atcCode,
      );
      _codeCtrl.clear();
      _nameCtrl.clear();
      await _reload();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteSku(String id) async {
    setState(() => _saving = true);
    try {
      await widget.api.deleteProductCatalogItem(id);
      await _reload();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _saving = false;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    return AlertDialog(
      title: const Text('Manage Product & Service SKUs'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  // Gene - Nov, 20, 2026: Added isExpanded: true and ellipsis overflow to VAT Classification & CWT ATC DropdownButtonFormFields.
                  // SizedBox(
                  //   width: 180,
                  //   child: DropdownButtonFormField<String>(
                  //     initialValue: _taxClassification,
                  //     decoration: const InputDecoration(
                  //       labelText: 'VAT Classification',
                  //       border: OutlineInputBorder(),
                  //     ),
                  //     items: const [
                  //       DropdownMenuItem(value: 'VATABLE', child: Text('12% VATable')),
                  //       DropdownMenuItem(value: 'VAT_EXEMPT', child: Text('VAT-Exempt')),
                  //       DropdownMenuItem(value: 'ZERO_RATED', child: Text('Zero-Rated (0%)')),
                  //     ],
                  //     onChanged: (v) => setState(() => _taxClassification = v ?? 'VATABLE'),
                  //   ),
                  // ),
                  // SizedBox(
                  //   width: 210,
                  //   child: DropdownButtonFormField<String?>(
                  //     initialValue: _atcCode,
                  //     decoration: const InputDecoration(
                  //       labelText: 'CWT ATC (RR 6-2026)',
                  //       border: OutlineInputBorder(),
                  //     ),
                  //     items: const [
                  //       DropdownMenuItem(value: null, child: Text('None (No CWT)')),
                  //       DropdownMenuItem(value: 'WC160', child: Text('WC160 - Services (2%)')),
                  //       DropdownMenuItem(value: 'WC158', child: Text('WC158 - Goods (1%)')),
                  //       DropdownMenuItem(value: 'WI010', child: Text('WI010 - Prof Ind (5%)')),
                  //       DropdownMenuItem(value: 'WC010', child: Text('WC010 - Prof Corp (10%)')),
                  //       DropdownMenuItem(value: 'WC100', child: Text('WC100 - Rentals (5%)')),
                  //     ],
                  //     onChanged: (v) => setState(() => _atcCode = v),
                  //   ),
                  // ),
                  // SizedBox(width: 155, ...), SizedBox(width: 200, ...),
                  SizedBox(
                    width: 130,
                    child: TextField(
                      controller: _codeCtrl,
                      decoration: const InputDecoration(
                        labelText: 'SKU Code',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 220,
                    child: TextField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Item / Service Name',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 90,
                    child: TextField(
                      controller: _unitCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Unit',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 120,
                    child: TextField(
                      controller: _priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Unit Price',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 110,
                    child: DropdownButtonFormField<String>(
                      initialValue: _currency,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Currency',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: defaultBspFxRates.keys
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (v) => setState(() => _currency = v ?? 'PHP'),
                    ),
                  ),
                  SizedBox(
                    width: 145,
                    child: DropdownButtonFormField<String>(
                      initialValue: _taxClass,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Tax Class',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 'VATABLE', child: Text('VATABLE')),
                        DropdownMenuItem(
                          value: 'VAT_EXEMPT',
                          child: Text('VAT_EXEMPT'),
                        ),
                        DropdownMenuItem(
                          value: 'ZERO_RATED',
                          child: Text('ZERO_RATED'),
                        ),
                      ],
                      onChanged: (v) =>
                          setState(() => _taxClass = v ?? 'VATABLE'),
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: DropdownButtonFormField<String?>(
                      initialValue: _atcCode,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Default ATC',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None'),
                        ),
                        ...birAtcCatalog.values.map(
                          (atc) => DropdownMenuItem<String?>(
                            value: atc.code,
                            child: Text(
                              '${atc.code} (${(atc.rate * 100).toStringAsFixed(0)}%)',
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) => setState(() => _atcCode = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    selected: _priceIncludesVat,
                    label: const Text('Price Includes VAT'),
                    onSelected: (v) => setState(() => _priceIncludesVat = v),
                  ),
                  FilledButton.icon(
                    onPressed: _saving ? null : _saveSku,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: Text(_saving ? 'Saving...' : 'Save SKU'),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: tokens.danger, fontSize: 12),
                ),
              ],
              const Divider(height: 20),
              if (_loading)
                const Center(child: CircularProgressIndicator())
              else if (_items.isEmpty)
                Text(
                  'No catalog SKUs saved yet.',
                  style: TextStyle(color: tokens.textSecondary, fontSize: 12.5),
                )
              else
                ..._items.map(
                  (sku) => NeumorphicWell(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${sku.itemCode} · ${sku.itemName}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                              Text(
                                '${sku.currencyCode} ${sku.unitPrice.toStringAsFixed(2)} / ${sku.unit} · ${sku.taxClassification}'
                                '${sku.defaultAtcCode != null ? ' · ATC ${sku.defaultAtcCode}' : ''}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete SKU ${sku.itemCode}',
                          onPressed: _saving ? null : () => _deleteSku(sku.id),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            color: tokens.danger,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
