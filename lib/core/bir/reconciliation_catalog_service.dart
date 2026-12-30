// Gene - Dec, 30, 2026: workspace SKU catalog seeds, ERP control register parser, and 3-way centavo reconciliation
import 'dart:convert';

import '../../models/middleware_models.dart';
import 'bir_eis_schema.dart';
import 'cas_books_service.dart';
import 'centavo_math.dart';

class ReconciliationCatalogService {
  const ReconciliationCatalogService._();

  static List<ProductCatalogItemModel> defaultSeedCatalog({
    String workspaceId = 'ws-local',
  }) {
    final ws = workspaceId.trim().isEmpty ? 'ws-local' : workspaceId.trim();
    return [
      ProductCatalogItemModel(
        id: 'SKU-SEED-01',
        workspaceId: ws,
        itemCode: 'SKU-RETAIL-01',
        itemName: 'Enterprise POS Terminal Bundle',
        unit: 'UNIT',
        unitPrice: 28000.00,
        currencyCode: 'PHP',
        priceIncludesVat: false,
        taxClassification: 'VATABLE',
        defaultAtcCode: 'WC158',
        category: 'GOODS',
        isActive: true,
      ),
      ProductCatalogItemModel(
        id: 'SKU-SEED-02',
        workspaceId: ws,
        itemCode: 'SKU-SAAS-01',
        itemName: 'Cloud ERP Annual Subscription',
        unit: 'SEAT',
        unitPrice: 15000.00,
        currencyCode: 'PHP',
        priceIncludesVat: false,
        taxClassification: 'VATABLE',
        defaultAtcCode: 'WC160',
        category: 'SERVICES',
        isActive: true,
      ),
      ProductCatalogItemModel(
        id: 'SKU-SEED-03',
        workspaceId: ws,
        itemCode: 'SKU-PROF-01',
        itemName: 'BIR CAS Implementation & Advisory',
        unit: 'LOT',
        unitPrice: 45000.00,
        currencyCode: 'PHP',
        priceIncludesVat: false,
        taxClassification: 'VATABLE',
        defaultAtcCode: 'WC010',
        category: 'SERVICES',
        isActive: true,
      ),
      ProductCatalogItemModel(
        id: 'SKU-SEED-04',
        workspaceId: ws,
        itemCode: 'SKU-MEAL-SC',
        itemName: 'Restaurant Set Meal (VAT-Inclusive)',
        unit: 'ORDER',
        unitPrice: 560.00,
        currencyCode: 'PHP',
        priceIncludesVat: true,
        taxClassification: 'VATABLE',
        defaultAtcCode: null,
        category: 'GOODS',
        isActive: true,
      ),
      ProductCatalogItemModel(
        id: 'SKU-SEED-05',
        workspaceId: ws,
        itemCode: 'SKU-EXP-USD',
        itemName: 'Offshore BPO Software Engineering',
        unit: 'HR',
        unitPrice: 85.00,
        currencyCode: 'USD',
        priceIncludesVat: false,
        taxClassification: 'ZERO_RATED',
        defaultAtcCode: null,
        category: 'SERVICES',
        isActive: true,
      ),
    ];
  }

  static String _normKey(String key) =>
      key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static double? _parseMoney(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    final cleaned = raw
        .toString()
        .trim()
        .replaceAll(RegExp(r'(PHP|USD|EUR|JPY|\u20B1|\$)', caseSensitive: false), '')
        .replaceAll(',', '')
        .trim();
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  static List<List<String>> _parseCsvRows(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          row.add(cell.toString().trim());
          cell.clear();
        } else if (ch == '\r' || ch == '\n') {
          if (ch == '\r' && i + 1 < input.length && input[i + 1] == '\n') {
            i++;
          }
          row.add(cell.toString().trim());
          cell.clear();
          if (row.any((c) => c.isNotEmpty)) {
            rows.add(row);
          }
          row = <String>[];
        } else {
          cell.write(ch);
        }
      }
    }

    row.add(cell.toString().trim());
    if (row.any((c) => c.isNotEmpty)) {
      rows.add(row);
    }
    return rows;
  }

  static ErpControlInvoiceRow? _rowFromNormalizedMap(Map<String, dynamic> rawMap) {
    final norm = <String, dynamic>{};
    for (final entry in rawMap.entries) {
      norm[_normKey(entry.key)] = entry.value;
    }

    String? pickStr(List<String> keys) {
      for (final k in keys) {
        final v = norm[k]?.toString().trim();
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    double? pickNum(List<String> keys) {
      for (final k in keys) {
        if (!norm.containsKey(k)) continue;
        final v = _parseMoney(norm[k]);
        if (v != null) return v;
      }
      return null;
    }

    final invoiceNo = pickStr(const [
      'invoiceno',
      'compinvoiceid',
      'docnum',
      'externalrefid',
      'invoicenumber',
      'docno',
      'invno',
      'referenceno',
    ]);
    if (invoiceNo == null) return null;

    final issueDate = pickStr(const [
          'issuedate',
          'issuedtm',
          'date',
          'docdate',
          'postingdate',
          'txndate',
        ]) ??
        '';
    final parsedNet = pickNum(const [
      'netsales',
      'net',
      'netamount',
      'subtotal',
      'taxablesales',
    ]);
    final parsedVat = pickNum(const [
      'vatamt',
      'vat',
      'vatamount',
      'taxamt',
      'tax',
    ]);
    final parsedTotal = pickNum(const [
      'totaldue',
      'totalamountdue',
      'total',
      'gross',
      'grossamount',
      'amountdue',
      'grandtotal',
    ]);

    if (parsedNet == null && parsedTotal == null) return null;

    final vatAmt = parsedVat ?? -1.0;
    final netSales = parsedNet ??
        (vatAmt >= 0
            ? fromCentavos(toCentavos(parsedTotal!) - toCentavos(vatAmt))
            : parsedTotal!);
    final totalDue = parsedTotal ??
        (vatAmt >= 0
            ? fromCentavos(toCentavos(netSales) + toCentavos(vatAmt))
            : netSales);
    final currency = (pickStr(const [
              'currency',
              'currencycode',
              'curcd',
            ]) ??
            'PHP')
        .toUpperCase();

    return ErpControlInvoiceRow(
      invoiceNo: invoiceNo,
      issueDate: issueDate.length >= 10 ? issueDate.substring(0, 10) : issueDate,
      netSales: netSales,
      vatAmt: vatAmt,
      totalAmountDue: totalDue,
      currencyCode: currency,
    );
  }

  static List<ErpControlInvoiceRow> parseErpControlRegister(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return const [];

    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      dynamic decoded;
      try {
        decoded = jsonDecode(trimmed);
      } catch (e) {
        throw FormatException('Invalid ERP control JSON payload: $e');
      }

      List<dynamic>? items;
      if (decoded is List) {
        items = decoded;
      } else if (decoded is Map) {
        for (final key in const ['rows', 'data', 'invoices', 'items']) {
          if (decoded[key] is List) {
            items = decoded[key] as List<dynamic>;
            break;
          }
        }
      }

      if (items == null) {
        throw const FormatException(
          'ERP control JSON must be an array or an object with a rows list.',
        );
      }

      final parsed = <ErpControlInvoiceRow>[];
      for (final item in items) {
        if (item is! Map) continue;
        final row = _rowFromNormalizedMap(Map<String, dynamic>.from(item));
        if (row != null) parsed.add(row);
      }
      if (parsed.isEmpty) {
        throw const FormatException(
          'No recognizable ERP control invoice rows found in JSON payload.',
        );
      }
      return parsed;
    }

    final csvRows = _parseCsvRows(trimmed);
    if (csvRows.length < 2) {
      throw const FormatException(
        'ERP control CSV requires a header row and at least one invoice row.',
      );
    }

    final headers = csvRows.first;
    final parsed = <ErpControlInvoiceRow>[];
    for (var i = 1; i < csvRows.length; i++) {
      final cells = csvRows[i];
      final rowMap = <String, dynamic>{};
      for (var c = 0; c < headers.length && c < cells.length; c++) {
        rowMap[headers[c]] = cells[c];
      }
      final row = _rowFromNormalizedMap(rowMap);
      if (row != null) parsed.add(row);
    }

    if (parsed.isEmpty) {
      throw const FormatException(
        'No recognizable ERP control invoice rows found in CSV payload.',
      );
    }
    return parsed;
  }

  static List<ReconciliationExceptionModel> matchThreeWayExceptions({
    required List<StoredInvoiceRecord> eisInvoices,
    required List<CasJournalEntry> casEntries,
    List<ErpControlInvoiceRow>? erpControlRows,
  }) {
    final exceptions = <ReconciliationExceptionModel>[];

    // Index primary CAS invoice recognition entries (SJ, PJ, GJ) by eisUniqueId.
    final casByEisId = <String, List<CasJournalEntry>>{};
    for (final entry in casEntries) {
      if (entry.eisUniqueId.isEmpty) continue;
      if (entry.bookType != 'SJ' &&
          entry.bookType != 'PJ' &&
          entry.bookType != 'GJ') {
        continue;
      }
      casByEisId.putIfAbsent(entry.eisUniqueId, () => []).add(entry);
    }

    bool hasBalancedCas(String eisUniqueId) {
      final entries = casByEisId[eisUniqueId];
      if (entries == null || entries.isEmpty) return false;
      var hasPositiveEntry = false;
      for (final e in entries) {
        final debitCents = toCentavos(e.totalDebit);
        final creditCents = toCentavos(e.totalCredit);
        if (debitCents != creditCents) return false;
        if (debitCents > 0) hasPositiveEntry = true;
      }
      return hasPositiveEntry;
    }

    void checkBirAndCas(
      StoredInvoiceRecord inv, {
      required double erpNet,
      required double erpVat,
      required double erpTotal,
    }) {
      final s = inv.payload.summary;
      if (inv.status != 'TRANSMITTED') {
        exceptions.add(
          ReconciliationExceptionModel(
            invoiceNo: inv.payload.compInvoiceId,
            eisUniqueId: inv.payload.eisUniqueId,
            category: 'BIR_ACK_PENDING_OR_REJECTED',
            erpNetSales: erpNet,
            eisNetSales: s.netSales,
            erpVatAmt: erpVat,
            eisVatAmt: s.vatAmt,
            erpTotalDue: erpTotal,
            eisTotalDue: s.totalAmountDue,
            variancePhp: fromCentavos(
              toCentavos(s.totalAmountDue) - toCentavos(erpTotal),
            ),
            detail:
                'Invoice ${inv.payload.compInvoiceId} has BIR status ${inv.status} (ACK missing or rejected).',
          ),
        );
      }

      if (inv.status != 'REJECTED' && !hasBalancedCas(inv.payload.eisUniqueId)) {
        exceptions.add(
          ReconciliationExceptionModel(
            invoiceNo: inv.payload.compInvoiceId,
            eisUniqueId: inv.payload.eisUniqueId,
            category: 'CAS_JOURNAL_MISSING_OR_UNBALANCED',
            erpNetSales: erpNet,
            eisNetSales: s.netSales,
            erpVatAmt: erpVat,
            eisVatAmt: s.vatAmt,
            erpTotalDue: erpTotal,
            eisTotalDue: s.totalAmountDue,
            variancePhp: fromCentavos(
              toCentavos(s.totalAmountDue) - toCentavos(erpTotal),
            ),
            detail:
                'Invoice ${inv.payload.compInvoiceId} (${inv.payload.eisUniqueId}) lacks a balanced SJ/PJ/GJ CAS journal entry.',
          ),
        );
      }
    }

    if (erpControlRows == null || erpControlRows.isEmpty) {
      for (final inv in eisInvoices) {
        final s = inv.payload.summary;
        checkBirAndCas(
          inv,
          erpNet: s.netSales,
          erpVat: s.vatAmt,
          erpTotal: s.totalAmountDue,
        );
      }
      return exceptions;
    }

    final byCompId = <String, StoredInvoiceRecord>{};
    final byExtRef = <String, StoredInvoiceRecord>{};
    for (final inv in eisInvoices) {
      final compKey = inv.payload.compInvoiceId.trim().toUpperCase();
      if (compKey.isNotEmpty) {
        byCompId[compKey] = inv;
      }
      final extKey = inv.externalRefId?.trim().toUpperCase() ?? '';
      if (extKey.isNotEmpty) {
        byExtRef[extKey] = inv;
      }
    }

    final matchedIds = <String>{};
    for (final row in erpControlRows) {
      final key = row.invoiceNo.trim().toUpperCase();
      final inv = byCompId[key] ?? byExtRef[key];
      final erpVatForDisplay = row.vatAmt >= 0 ? row.vatAmt : 0.0;

      if (inv == null) {
        exceptions.add(
          ReconciliationExceptionModel(
            invoiceNo: row.invoiceNo,
            eisUniqueId: null,
            category: 'MISSING_IN_EIS',
            erpNetSales: row.netSales,
            eisNetSales: 0.0,
            erpVatAmt: erpVatForDisplay,
            eisVatAmt: 0.0,
            erpTotalDue: row.totalAmountDue,
            eisTotalDue: 0.0,
            variancePhp: fromCentavos(-toCentavos(row.totalAmountDue)),
            detail:
                'ERP invoice ${row.invoiceNo} (${row.issueDate}) was not found in the EIS ledger.',
          ),
        );
        continue;
      }

      matchedIds.add(inv.id);
      final s = inv.payload.summary;
      final netDiffCents =
          (toCentavos(row.netSales) - toCentavos(s.netSales)).abs();
      final vatDiffCents = row.vatAmt >= 0
          ? (toCentavos(row.vatAmt) - toCentavos(s.vatAmt)).abs()
          : 0;
      final totalDiffCents =
          (toCentavos(row.totalAmountDue) - toCentavos(s.totalAmountDue)).abs();

      if (netDiffCents >= 1 || vatDiffCents >= 1 || totalDiffCents >= 1) {
        final variancePhp = fromCentavos(
          toCentavos(s.totalAmountDue) - toCentavos(row.totalAmountDue),
        );
        exceptions.add(
          ReconciliationExceptionModel(
            invoiceNo: inv.payload.compInvoiceId,
            eisUniqueId: inv.payload.eisUniqueId,
            category: 'CENTAVO_VARIANCE',
            erpNetSales: row.netSales,
            eisNetSales: s.netSales,
            erpVatAmt: erpVatForDisplay,
            eisVatAmt: s.vatAmt,
            erpTotalDue: row.totalAmountDue,
            eisTotalDue: s.totalAmountDue,
            variancePhp: variancePhp,
            detail:
                'Centavo mismatch on ${inv.payload.compInvoiceId}: ERP total ${row.totalAmountDue.toStringAsFixed(2)} vs EIS total ${s.totalAmountDue.toStringAsFixed(2)} (diff ${variancePhp.toStringAsFixed(2)} PHP).',
          ),
        );
      }

      checkBirAndCas(
        inv,
        erpNet: row.netSales,
        erpVat: row.vatAmt >= 0 ? row.vatAmt : s.vatAmt,
        erpTotal: row.totalAmountDue,
      );
    }

    for (final inv in eisInvoices) {
      if (matchedIds.contains(inv.id)) continue;
      final s = inv.payload.summary;
      exceptions.add(
        ReconciliationExceptionModel(
          invoiceNo: inv.payload.compInvoiceId,
          eisUniqueId: inv.payload.eisUniqueId,
          category: 'UNMATCHED_IN_ERP',
          erpNetSales: 0.0,
          eisNetSales: s.netSales,
          erpVatAmt: 0.0,
          eisVatAmt: s.vatAmt,
          erpTotalDue: 0.0,
          eisTotalDue: s.totalAmountDue,
          variancePhp: fromCentavos(toCentavos(s.totalAmountDue)),
          detail:
              'EIS invoice ${inv.payload.compInvoiceId} (${inv.payload.eisUniqueId}) is missing from the ERP control extract.',
        ),
      );
    }

    return exceptions;
  }
}
