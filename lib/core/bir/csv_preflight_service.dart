// Gene - Dec, 25, 2026: CSV batch pre-flight parser and per-row BIR compliance validator
import 'bir_eis_schema.dart';
import 'tax_calculator_service.dart';

class CsvPreflightRow {
  final int rowNumber;
  final String rawLine;
  final String compInvoiceId;
  final String buyerName;
  final String buyerTin;
  final String docType;
  final String transClass;
  final String itemNm;
  final double qty;
  final double unitPrice;
  final String taxClass;
  final String? atcCode;
  final String? branchCd;
  final String direction;
  final List<String> errors;
  final List<String> warnings;

  const CsvPreflightRow({
    required this.rowNumber,
    required this.rawLine,
    required this.compInvoiceId,
    required this.buyerName,
    required this.buyerTin,
    required this.docType,
    required this.transClass,
    required this.itemNm,
    required this.qty,
    required this.unitPrice,
    required this.taxClass,
    required this.atcCode,
    required this.branchCd,
    required this.direction,
    required this.errors,
    required this.warnings,
  });

  bool get isValid => errors.isEmpty;
}

class CsvPreflightResult {
  final String headerLine;
  final List<CsvPreflightRow> rows;

  const CsvPreflightResult({
    required this.headerLine,
    required this.rows,
  });

  int get validCount => rows.where((r) => r.isValid).length;
  int get errorCount => rows.where((r) => !r.isValid).length;
  int get uniqueInvoiceCount =>
      rows.where((r) => r.isValid).map((r) => r.compInvoiceId).toSet().length;
}

List<String> _splitCsvLine(String line) {
  final cols = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        buf.write('"');
        i++;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (ch == ',' && !inQuotes) {
      cols.add(buf.toString().trim());
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  cols.add(buf.toString().trim());
  return cols;
}

CsvPreflightResult analyzeCsvBatch(
  String rawCsv, {
  Set<String> existingRefs = const {},
}) {
  final lines = rawCsv
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) {
    return const CsvPreflightResult(headerLine: '', rows: []);
  }
  final headerLine = lines.first;
  if (lines.length < 2) {
    return CsvPreflightResult(headerLine: headerLine, rows: const []);
  }

  final normalizedExisting =
      existingRefs.map((e) => e.trim().toUpperCase()).toSet();
  final distinctInvoiceIds = <String>{};
  final rows = <CsvPreflightRow>[];

  for (var idx = 1; idx < lines.length; idx++) {
    final rawLine = lines[idx];
    final cols = _splitCsvLine(rawLine);
    final errors = <String>[];
    final warnings = <String>[];

    if (cols.length < 8) {
      rows.add(
        CsvPreflightRow(
          rowNumber: idx + 1,
          rawLine: rawLine,
          compInvoiceId: cols.isNotEmpty ? cols[0] : '',
          buyerName: cols.length > 1 ? cols[1] : '',
          buyerTin: cols.length > 2 ? cols[2] : '',
          docType: '01',
          transClass: 'B2B',
          itemNm: '',
          qty: 0,
          unitPrice: 0,
          taxClass: 'VATABLE',
          atcCode: null,
          branchCd: null,
          direction: 'SALES',
          errors: ['Expected at least 8 columns, got ${cols.length}.'],
          warnings: const [],
        ),
      );
      continue;
    }

    final compInvoiceId = cols[0];
    final buyerName = cols[1];
    final buyerTinRaw = cols[2];
    final docType = cols[3].isNotEmpty ? cols[3] : '01';
    final transClass = cols[4].isNotEmpty
        ? cols[4].toUpperCase()
        : (buyerTinRaw.isNotEmpty ? 'B2B' : 'B2C');
    final itemNm = cols[5];
    final qtyParsed = double.tryParse(cols[6]);
    final priceParsed = double.tryParse(cols[7]);
    final taxClass =
        cols.length > 8 && cols[8].isNotEmpty ? cols[8].toUpperCase() : 'VATABLE';
    final atcCode =
        cols.length > 9 && cols[9].isNotEmpty ? cols[9].toUpperCase() : null;
    final branchCd = cols.length > 10 && cols[10].isNotEmpty ? cols[10] : null;
    final direction = (cols.length > 11 && cols[11].toUpperCase() == 'PURCHASE')
        ? 'PURCHASE'
        : 'SALES';

    if (compInvoiceId.isEmpty) errors.add('Missing InvoiceNo.');
    if (buyerName.isEmpty) errors.add('Missing BuyerName.');
    if (itemNm.isEmpty) errors.add('Missing ItemName.');
    if (qtyParsed == null || qtyParsed <= 0) {
      errors.add('Qty must be greater than 0.');
    }
    if (priceParsed == null || priceParsed <= 0) {
      errors.add('UnitPrice must be greater than 0.');
    }
    if (!const {'01', '02', '03', '04'}.contains(docType)) {
      errors.add('Unsupported DocType "$docType" (use 01, 02, 03, or 04).');
    }
    if (!const {'B2B', 'B2C', 'EXPORT', 'GOVT'}.contains(transClass)) {
      errors.add('Unsupported TransClass "$transClass".');
    }
    if (!const {'VATABLE', 'VAT_EXEMPT', 'ZERO_RATED'}.contains(taxClass)) {
      errors.add('Unsupported TaxClass "$taxClass".');
    }

    final digitsTin = buyerTinRaw.replaceAll(RegExp(r'\D'), '');
    if (transClass == 'B2B' || transClass == 'GOVT') {
      if (digitsTin.length < 9) {
        errors.add('$transClass transaction requires a 9-digit Buyer TIN.');
      }
    } else if (buyerTinRaw.isNotEmpty && digitsTin.length < 9) {
      errors.add('Buyer TIN must contain at least 9 digits.');
    }

    if (atcCode != null && !birAtcCatalog.containsKey(atcCode)) {
      errors.add('Unknown BIR ATC code "$atcCode".');
    }

    if (compInvoiceId.isNotEmpty) {
      if (normalizedExisting.contains(compInvoiceId.toUpperCase())) {
        errors.add('Duplicate InvoiceNo "$compInvoiceId" already exists in ledger.');
      }
      distinctInvoiceIds.add(compInvoiceId);
      if (distinctInvoiceIds.length > 100) {
        errors.add('Exceeds BIR CSV batch cap of 100 unique invoices.');
      }
    }

    if (docType == '03' || docType == '04') {
      warnings.add('Memo DocType $docType requires RefEisUniqueId on BIR dispatch.');
    }

    rows.add(
      CsvPreflightRow(
        rowNumber: idx + 1,
        rawLine: rawLine,
        compInvoiceId: compInvoiceId,
        buyerName: buyerName,
        buyerTin: digitsTin.length >= 9 ? normalizeTin9(digitsTin) : buyerTinRaw,
        docType: docType,
        transClass: transClass,
        itemNm: itemNm,
        qty: qtyParsed ?? 0,
        unitPrice: priceParsed ?? 0,
        taxClass: taxClass,
        atcCode: atcCode,
        branchCd: branchCd,
        direction: direction,
        errors: errors,
        warnings: warnings,
      ),
    );
  }

  return CsvPreflightResult(headerLine: headerLine, rows: rows);
}

String buildCleanCsvFromRows(
  List<CsvPreflightRow> selectedRows, {
  String headerLine =
      'InvoiceNo,BuyerName,BuyerTIN,DocType,TransClass,ItemName,Qty,UnitPrice,TaxClass,AtcCode,BranchCd,Direction',
}) {
  final buf = StringBuffer()..writeln(headerLine);
  for (final r in selectedRows) {
    buf.writeln(r.rawLine);
  }
  return buf.toString().trimRight();
}
