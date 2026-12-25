// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded Invoicing / POS with Soft UI 2.0 SectionCard icons and recessed EOPT preview & transmission result wells.
import 'dart:convert';
// Gene - Dec, 25, 2026: import Random.secure for per-draft Idempotency-Key generation
import 'dart:math' show Random;
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 25, 2026: import counterparty model and invoice inspector dialog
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
  List<CounterpartyModel> _counterparties = const [];
  String? _selectedCounterpartyId;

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
    for (final ctrl in [
      _buyerNameCtrl,
      _buyerTinCtrl,
      _buyerBranchCdCtrl,
      _oscaIdCtrl,
      _refEisIdCtrl,
      _itemNameCtrl,
      _qtyCtrl,
      _unitPriceCtrl,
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
    _itemNameCtrl.dispose();
    _qtyCtrl.dispose();
    _unitPriceCtrl.dispose();
    super.dispose();
  }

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
      return 'Unit Price (PHP) must be greater than 0.';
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
              Wrap(
                spacing: 12,
                runSpacing: 12,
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
              const SizedBox(height: 10),
              // Gene - Dec, 25, 2026: quick PH tax presets inline above line item inputs
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.inventory_2_outlined, size: 16),
                    label: const Text('VATable Goods (12%)'),
                    onPressed: () => _applyPhPreset('VATABLE_GOODS'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.work_outline_rounded, size: 16),
                    label: const Text('Prof. Services + CWT (WC010)'),
                    onPressed: () => _applyPhPreset('PROF_SERVICES_WC010'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.restaurant_rounded, size: 16),
                    label: const Text('SC/PWD Meal (VAT-Incl)'),
                    onPressed: () => _applyPhPreset('SC_PWD_MEAL'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.flight_takeoff_rounded, size: 16),
                    label: const Text('Zero-Rated Export'),
                    onPressed: () => _applyPhPreset('ZERO_RATED_EXPORT'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: 215,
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
                    width: 105,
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
                    width: 135,
                    child: TextField(
                      controller: _unitPriceCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Unit Price (PHP)',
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
                  SizedBox(
                    width: 155,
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
                    width: 200,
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
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  FilterChip(
                    selected: _priceIncludesVat,
                    label: const Text('Unit Price is VAT-Inclusive'),
                    onSelected: (v) {
                      _invalidateDraftKey();
                      setState(() => _priceIncludesVat = v);
                    },
                  ),
                  FilterChip(
                    selected: _isPaid,
                    label: const Text('Paid Immediately (Cash / POS)'),
                    onSelected: (v) {
                      _invalidateDraftKey();
                      setState(() => _isPaid = v);
                    },
                  ),
                ],
              ),
              const Divider(height: 16),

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
              NeumorphicWell(
                borderRadius: 16,
                padding: const EdgeInsets.all(12),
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
                    _metricChip(
                      context,
                      'Net Amount Due',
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
              const SizedBox(height: 16),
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
                      onPressed: () => showInvoiceInspectorDialog(
                        context,
                        invoice: _lastCreated!,
                        api: widget.api,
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
