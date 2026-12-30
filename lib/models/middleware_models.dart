// Gene - Dec, 5, 2026: middleware DTOs for ERP connections, tax mappings, DLQ, outbound webhooks, reconciliation, permits, key history, and SLA alerts

/*
class ErpConnectionModel {
  final String id;
  final String workspaceId;
  final String? taxpayerId;
  final String connector;
  final String tier;
  final String displayName;
  final String authMode;
  final String status;
  final Map<String, dynamic> config;
  final String? outboundWebhookUrl;
  final bool autoTransmit;
  final bool requireHmac;
  final String? lastSyncedAt;
  final int syncedCount;
  final int failedCount;

  const ErpConnectionModel({
    required this.id,
    required this.workspaceId,
    this.taxpayerId,
    required this.connector,
    required this.tier,
    required this.displayName,
    required this.authMode,
    required this.status,
    required this.config,
    this.outboundWebhookUrl,
    required this.autoTransmit,
    required this.requireHmac,
    this.lastSyncedAt,
    required this.syncedCount,
    required this.failedCount,
  });

  factory ErpConnectionModel.fromJson(Map<String, dynamic> json) {
    return ErpConnectionModel(
      id: json['id']?.toString() ?? '',
      workspaceId: json['workspaceId']?.toString() ?? 'ws-local',
      taxpayerId: json['taxpayerId']?.toString(),
      connector: json['connector']?.toString() ?? 'generic_pos',
      tier: json['tier']?.toString() ?? 'SME',
      displayName: json['displayName']?.toString() ?? '',
      authMode: json['authMode']?.toString() ?? 'API_KEY',
      status: json['status']?.toString() ?? 'CONNECTED',
      config: Map<String, dynamic>.from(
        (json['config'] as Map?) ?? const {},
      ),
      outboundWebhookUrl: json['outboundWebhookUrl']?.toString(),
      autoTransmit: json['autoTransmit'] != false,
      requireHmac: json['requireHmac'] == true,
      lastSyncedAt: json['lastSyncedAt']?.toString(),
      syncedCount: (json['syncedCount'] as num?)?.toInt() ?? 0,
      failedCount: (json['failedCount'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'taxpayerId': taxpayerId,
        'connector': connector,
        'tier': tier,
        'displayName': displayName,
        'authMode': authMode,
        'status': status,
        'config': config,
        'outboundWebhookUrl': outboundWebhookUrl,
        'autoTransmit': autoTransmit,
        'requireHmac': requireHmac,
        'lastSyncedAt': lastSyncedAt,
        'syncedCount': syncedCount,
        'failedCount': failedCount,
      };
}
*/
// Gene - Dec, 30, 2026: extend ErpConnectionModel with optional ERP pull and Sync Agent telemetry fields
class ErpConnectionModel {
  final String id;
  final String workspaceId;
  final String? taxpayerId;
  final String connector;
  final String tier;
  final String displayName;
  final String authMode;
  final String status;
  final Map<String, dynamic> config;
  final String? outboundWebhookUrl;
  final bool autoTransmit;
  final bool requireHmac;
  final String? lastSyncedAt;
  final int syncedCount;
  final int failedCount;
  final String? apiBaseUrl;
  final bool pullEnabled;
  final String? pullCursor;
  final String? agentLastHeartbeatAt;
  final int agentPendingFiles;
  final String? agentVersion;

  const ErpConnectionModel({
    required this.id,
    required this.workspaceId,
    this.taxpayerId,
    required this.connector,
    required this.tier,
    required this.displayName,
    required this.authMode,
    required this.status,
    required this.config,
    this.outboundWebhookUrl,
    required this.autoTransmit,
    required this.requireHmac,
    this.lastSyncedAt,
    required this.syncedCount,
    required this.failedCount,
    this.apiBaseUrl,
    this.pullEnabled = false,
    this.pullCursor,
    this.agentLastHeartbeatAt,
    this.agentPendingFiles = 0,
    this.agentVersion,
  });

  factory ErpConnectionModel.fromJson(Map<String, dynamic> json) {
    return ErpConnectionModel(
      id: json['id']?.toString() ?? '',
      workspaceId: json['workspaceId']?.toString() ?? 'ws-local',
      taxpayerId: json['taxpayerId']?.toString(),
      connector: json['connector']?.toString() ?? 'generic_pos',
      tier: json['tier']?.toString() ?? 'SME',
      displayName: json['displayName']?.toString() ?? '',
      authMode: json['authMode']?.toString() ?? 'API_KEY',
      status: json['status']?.toString() ?? 'CONNECTED',
      config: Map<String, dynamic>.from(
        (json['config'] as Map?) ?? const {},
      ),
      outboundWebhookUrl: json['outboundWebhookUrl']?.toString(),
      autoTransmit: json['autoTransmit'] != false,
      requireHmac: json['requireHmac'] == true,
      lastSyncedAt: json['lastSyncedAt']?.toString(),
      syncedCount: (json['syncedCount'] as num?)?.toInt() ?? 0,
      failedCount: (json['failedCount'] as num?)?.toInt() ?? 0,
      apiBaseUrl: json['apiBaseUrl']?.toString(),
      pullEnabled: json['pullEnabled'] == true,
      pullCursor: json['pullCursor']?.toString(),
      agentLastHeartbeatAt: json['agentLastHeartbeatAt']?.toString(),
      agentPendingFiles: (json['agentPendingFiles'] as num?)?.toInt() ?? 0,
      agentVersion: json['agentVersion']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'taxpayerId': taxpayerId,
        'connector': connector,
        'tier': tier,
        'displayName': displayName,
        'authMode': authMode,
        'status': status,
        'config': config,
        'outboundWebhookUrl': outboundWebhookUrl,
        'autoTransmit': autoTransmit,
        'requireHmac': requireHmac,
        'lastSyncedAt': lastSyncedAt,
        'syncedCount': syncedCount,
        'failedCount': failedCount,
        'apiBaseUrl': apiBaseUrl,
        'pullEnabled': pullEnabled,
        'pullCursor': pullCursor,
        'agentLastHeartbeatAt': agentLastHeartbeatAt,
        'agentPendingFiles': agentPendingFiles,
        'agentVersion': agentVersion,
      };
}

class TaxCodeMappingModel {
  final String id;
  final String connector;
  final String externalTaxCode;
  final String birTaxClassification;
  final String? defaultAtcCode;
  final String description;
  final bool isActive;

  const TaxCodeMappingModel({
    required this.id,
    required this.connector,
    required this.externalTaxCode,
    required this.birTaxClassification,
    this.defaultAtcCode,
    required this.description,
    required this.isActive,
  });

  factory TaxCodeMappingModel.fromJson(Map<String, dynamic> json) {
    return TaxCodeMappingModel(
      id: json['id']?.toString() ?? '',
      connector: json['connector']?.toString() ?? 'sap_b1',
      externalTaxCode: json['externalTaxCode']?.toString() ?? '',
      birTaxClassification:
          json['birTaxClassification']?.toString() ?? 'VATABLE',
      defaultAtcCode: json['defaultAtcCode']?.toString(),
      description: json['description']?.toString() ?? '',
      isActive: json['isActive'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'connector': connector,
        'externalTaxCode': externalTaxCode,
        'birTaxClassification': birTaxClassification,
        'defaultAtcCode': defaultAtcCode,
        'description': description,
        'isActive': isActive,
      };
}

class CounterpartyModel {
  final String id;
  final String kind;
  final String? tin;
  final String branchCd;
  final String registeredName;
  final String businessName;
  final String buyerCategory;
  final String? defaultAtcCode;
  final Map<String, dynamic> address;

  const CounterpartyModel({
    required this.id,
    required this.kind,
    this.tin,
    required this.branchCd,
    required this.registeredName,
    required this.businessName,
    required this.buyerCategory,
    this.defaultAtcCode,
    required this.address,
  });

  factory CounterpartyModel.fromJson(Map<String, dynamic> json) {
    return CounterpartyModel(
      id: json['id']?.toString() ?? '',
      kind: json['kind']?.toString() ?? 'BOTH',
      tin: json['tin']?.toString(),
      branchCd: json['branchCd']?.toString() ?? '0000',
      registeredName: json['registeredName']?.toString() ?? '',
      businessName: json['businessName']?.toString() ?? '',
      buyerCategory: json['buyerCategory']?.toString() ?? 'REGULAR',
      defaultAtcCode: json['defaultAtcCode']?.toString(),
      address: Map<String, dynamic>.from(
        (json['address'] as Map?) ?? const {},
      ),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'tin': tin,
        'branchCd': branchCd,
        'registeredName': registeredName,
        'businessName': businessName,
        'buyerCategory': buyerCategory,
        'defaultAtcCode': defaultAtcCode,
        'address': address,
      };
}

class DlqEntryModel {
  final String id;
  final String workspaceId;
  final String? taxpayerId;
  final String? invoiceId;
  final String sourceSystem;
  final String? externalRefId;
  final String errorCode;
  final List<String> errorMessages;
  final Map<String, dynamic> rawSourcePayload;
  final Map<String, dynamic> canonicalPayload;
  final String status;
  final String? resolutionNote;
  final String? reprocessedInvoiceId;
  final String createdAt;

  const DlqEntryModel({
    required this.id,
    required this.workspaceId,
    this.taxpayerId,
    this.invoiceId,
    required this.sourceSystem,
    this.externalRefId,
    required this.errorCode,
    required this.errorMessages,
    required this.rawSourcePayload,
    required this.canonicalPayload,
    required this.status,
    this.resolutionNote,
    this.reprocessedInvoiceId,
    required this.createdAt,
  });

  factory DlqEntryModel.fromJson(Map<String, dynamic> json) {
    final rawMsgs = json['errorMessages'];
    return DlqEntryModel(
      id: json['id']?.toString() ?? '',
      workspaceId: json['workspaceId']?.toString() ?? 'ws-local',
      taxpayerId: json['taxpayerId']?.toString(),
      invoiceId: json['invoiceId']?.toString(),
      sourceSystem: json['sourceSystem']?.toString() ?? 'IES_UI',
      externalRefId: json['externalRefId']?.toString(),
      errorCode: json['errorCode']?.toString() ?? 'ERR999',
      errorMessages: rawMsgs is List
          ? rawMsgs.map((e) => e.toString()).toList()
          : const [],
      rawSourcePayload: Map<String, dynamic>.from(
        (json['rawSourcePayload'] as Map?) ?? const {},
      ),
      canonicalPayload: Map<String, dynamic>.from(
        (json['canonicalPayload'] as Map?) ?? const {},
      ),
      status: json['status']?.toString() ?? 'OPEN',
      resolutionNote: json['resolutionNote']?.toString(),
      reprocessedInvoiceId: json['reprocessedInvoiceId']?.toString(),
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'taxpayerId': taxpayerId,
        'invoiceId': invoiceId,
        'sourceSystem': sourceSystem,
        'externalRefId': externalRefId,
        'errorCode': errorCode,
        'errorMessages': errorMessages,
        'rawSourcePayload': rawSourcePayload,
        'canonicalPayload': canonicalPayload,
        'status': status,
        'resolutionNote': resolutionNote,
        'reprocessedInvoiceId': reprocessedInvoiceId,
        'createdAt': createdAt,
      };
}

class OutboundWebhookDeliveryModel {
  final String id;
  final String? connectionId;
  final String? invoiceId;
  final String eventType;
  final String targetUrl;
  final String status;
  final int attemptCount;
  final int? lastHttpStatus;
  final String? lastError;
  final String? deliveredAt;
  final String createdAt;

  const OutboundWebhookDeliveryModel({
    required this.id,
    this.connectionId,
    this.invoiceId,
    required this.eventType,
    required this.targetUrl,
    required this.status,
    required this.attemptCount,
    this.lastHttpStatus,
    this.lastError,
    this.deliveredAt,
    required this.createdAt,
  });

  factory OutboundWebhookDeliveryModel.fromJson(Map<String, dynamic> json) {
    return OutboundWebhookDeliveryModel(
      id: json['id']?.toString() ?? '',
      connectionId: json['connectionId']?.toString(),
      invoiceId: json['invoiceId']?.toString(),
      eventType: json['eventType']?.toString() ?? 'invoice.status',
      targetUrl: json['targetUrl']?.toString() ?? '',
      status: json['status']?.toString() ?? 'PENDING',
      attemptCount: (json['attemptCount'] as num?)?.toInt() ?? 0,
      lastHttpStatus: (json['lastHttpStatus'] as num?)?.toInt(),
      lastError: json['lastError']?.toString(),
      deliveredAt: json['deliveredAt']?.toString(),
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'connectionId': connectionId,
        'invoiceId': invoiceId,
        'eventType': eventType,
        'targetUrl': targetUrl,
        'status': status,
        'attemptCount': attemptCount,
        'lastHttpStatus': lastHttpStatus,
        'lastError': lastError,
        'deliveredAt': deliveredAt,
        'createdAt': createdAt,
      };
}

/*
class ReconciliationRunModel {
  final String id;
  final String workspaceId;
  final String? taxpayerId;
  final String periodLabel;
  final int erpCount;
  final int middlewareCount;
  final int birTransmittedCount;
  final int queuedCount;
  final int rejectedCount;
  final int dlqOpenCount;
  final int slaAtRiskCount;
  final double erpNetSales;
  final double birNetSales;
  final double casSalesTotal;
  final double varianceAmt;
  final String status;
  final Map<String, dynamic> summary;
  final String createdAt;

  const ReconciliationRunModel({
    required this.id,
    required this.workspaceId,
    this.taxpayerId,
    required this.periodLabel,
    required this.erpCount,
    required this.middlewareCount,
    required this.birTransmittedCount,
    required this.queuedCount,
    required this.rejectedCount,
    required this.dlqOpenCount,
    required this.slaAtRiskCount,
    required this.erpNetSales,
    required this.birNetSales,
    required this.casSalesTotal,
    required this.varianceAmt,
    required this.status,
    required this.summary,
    required this.createdAt,
  });

  factory ReconciliationRunModel.fromJson(Map<String, dynamic> json) {
    return ReconciliationRunModel(
      id: json['id']?.toString() ?? '',
      workspaceId: json['workspaceId']?.toString() ?? 'ws-local',
      taxpayerId: json['taxpayerId']?.toString(),
      periodLabel: json['periodLabel']?.toString() ?? '',
      erpCount: (json['erpCount'] as num?)?.toInt() ?? 0,
      middlewareCount: (json['middlewareCount'] as num?)?.toInt() ?? 0,
      birTransmittedCount: (json['birTransmittedCount'] as num?)?.toInt() ?? 0,
      queuedCount: (json['queuedCount'] as num?)?.toInt() ?? 0,
      rejectedCount: (json['rejectedCount'] as num?)?.toInt() ?? 0,
      dlqOpenCount: (json['dlqOpenCount'] as num?)?.toInt() ?? 0,
      slaAtRiskCount: (json['slaAtRiskCount'] as num?)?.toInt() ?? 0,
      erpNetSales: (json['erpNetSales'] as num?)?.toDouble() ?? 0.0,
      birNetSales: (json['birNetSales'] as num?)?.toDouble() ?? 0.0,
      casSalesTotal: (json['casSalesTotal'] as num?)?.toDouble() ?? 0.0,
      varianceAmt: (json['varianceAmt'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'RECONCILED',
      summary: Map<String, dynamic>.from(
        (json['summary'] as Map?) ?? const {},
      ),
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'taxpayerId': taxpayerId,
        'periodLabel': periodLabel,
        'erpCount': erpCount,
        'middlewareCount': middlewareCount,
        'birTransmittedCount': birTransmittedCount,
        'queuedCount': queuedCount,
        'rejectedCount': rejectedCount,
        'dlqOpenCount': dlqOpenCount,
        'slaAtRiskCount': slaAtRiskCount,
        'erpNetSales': erpNetSales,
        'birNetSales': birNetSales,
        'casSalesTotal': casSalesTotal,
        'varianceAmt': varianceAmt,
        'status': status,
        'summary': summary,
        'createdAt': createdAt,
      };
}
*/

// Gene - Dec, 30, 2026: workspace product/service SKU catalog item for POS and invoice prefill
class ProductCatalogItemModel {
  final String id;
  final String workspaceId;
  final String itemCode;
  final String itemName;
  final String unit;
  final double unitPrice;
  final String currencyCode;
  final bool priceIncludesVat;
  final String taxClassification; // VATABLE | VAT_EXEMPT | ZERO_RATED
  final String? defaultAtcCode;
  final String category; // GOODS | SERVICES
  final bool isActive;

  const ProductCatalogItemModel({
    required this.id,
    required this.workspaceId,
    required this.itemCode,
    required this.itemName,
    this.unit = 'UNIT',
    required this.unitPrice,
    this.currencyCode = 'PHP',
    this.priceIncludesVat = false,
    this.taxClassification = 'VATABLE',
    this.defaultAtcCode,
    this.category = 'GOODS',
    this.isActive = true,
  });

  factory ProductCatalogItemModel.fromJson(Map<String, dynamic> json) {
    return ProductCatalogItemModel(
      id: json['id']?.toString() ?? '',
      workspaceId: json['workspaceId']?.toString() ?? 'ws-local',
      itemCode: (json['itemCode']?.toString() ?? '').trim().toUpperCase(),
      itemName: json['itemName']?.toString() ?? '',
      unit: (json['unit']?.toString() ?? 'UNIT').trim(),
      unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0.0,
      currencyCode:
          (json['currencyCode']?.toString() ?? 'PHP').trim().toUpperCase(),
      priceIncludesVat: json['priceIncludesVat'] == true,
      taxClassification:
          (json['taxClassification']?.toString() ?? 'VATABLE')
              .trim()
              .toUpperCase(),
      defaultAtcCode: json['defaultAtcCode']?.toString(),
      category:
          (json['category']?.toString() ?? 'GOODS').trim().toUpperCase(),
      isActive: json['isActive'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'itemCode': itemCode,
        'itemName': itemName,
        'unit': unit,
        'unitPrice': unitPrice,
        'currencyCode': currencyCode,
        'priceIncludesVat': priceIncludesVat,
        'taxClassification': taxClassification,
        'defaultAtcCode': defaultAtcCode,
        'category': category,
        'isActive': isActive,
      };
}

// Gene - Dec, 30, 2026: parsed ERP control register row for 3-way reconciliation
class ErpControlInvoiceRow {
  final String invoiceNo;
  final String issueDate;
  final double netSales;
  final double vatAmt;
  final double totalAmountDue;
  final String currencyCode;

  const ErpControlInvoiceRow({
    required this.invoiceNo,
    this.issueDate = '',
    required this.netSales,
    this.vatAmt = -1.0,
    required this.totalAmountDue,
    this.currencyCode = 'PHP',
  });

  factory ErpControlInvoiceRow.fromJson(Map<String, dynamic> json) {
    return ErpControlInvoiceRow(
      invoiceNo: json['invoiceNo']?.toString() ??
          json['invoice_no']?.toString() ??
          '',
      issueDate: json['issueDate']?.toString() ??
          json['issue_date']?.toString() ??
          '',
      netSales: (json['netSales'] as num?)?.toDouble() ??
          (json['net_sales'] as num?)?.toDouble() ??
          0.0,
      vatAmt: (json['vatAmt'] as num?)?.toDouble() ??
          (json['vat_amt'] as num?)?.toDouble() ??
          -1.0,
      totalAmountDue: (json['totalAmountDue'] as num?)?.toDouble() ??
          (json['total_amount_due'] as num?)?.toDouble() ??
          0.0,
      currencyCode: (json['currencyCode']?.toString() ??
              json['currency_code']?.toString() ??
              'PHP')
          .toUpperCase(),
    );
  }

  Map<String, dynamic> toJson() => {
        'invoiceNo': invoiceNo,
        'issueDate': issueDate,
        'netSales': netSales,
        'vatAmt': vatAmt,
        'totalAmountDue': totalAmountDue,
        'currencyCode': currencyCode,
      };
}

// Gene - Dec, 30, 2026: itemized exception row from 3-way ERP vs EIS vs CAS matching
class ReconciliationExceptionModel {
  final String invoiceNo;
  final String? eisUniqueId;
  final String category;
  final double erpNetSales;
  final double eisNetSales;
  final double erpVatAmt;
  final double eisVatAmt;
  final double erpTotalDue;
  final double eisTotalDue;
  final double variancePhp;
  final String detail;

  const ReconciliationExceptionModel({
    required this.invoiceNo,
    this.eisUniqueId,
    required this.category,
    required this.erpNetSales,
    required this.eisNetSales,
    required this.erpVatAmt,
    required this.eisVatAmt,
    required this.erpTotalDue,
    required this.eisTotalDue,
    required this.variancePhp,
    required this.detail,
  });

  factory ReconciliationExceptionModel.fromJson(Map<String, dynamic> json) {
    return ReconciliationExceptionModel(
      invoiceNo: json['invoiceNo']?.toString() ?? '',
      eisUniqueId: json['eisUniqueId']?.toString(),
      category: json['category']?.toString() ?? '',
      erpNetSales: (json['erpNetSales'] as num?)?.toDouble() ?? 0.0,
      eisNetSales: (json['eisNetSales'] as num?)?.toDouble() ?? 0.0,
      erpVatAmt: (json['erpVatAmt'] as num?)?.toDouble() ?? 0.0,
      eisVatAmt: (json['eisVatAmt'] as num?)?.toDouble() ?? 0.0,
      erpTotalDue: (json['erpTotalDue'] as num?)?.toDouble() ?? 0.0,
      eisTotalDue: (json['eisTotalDue'] as num?)?.toDouble() ?? 0.0,
      variancePhp: (json['variancePhp'] as num?)?.toDouble() ?? 0.0,
      detail: json['detail']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'invoiceNo': invoiceNo,
        'eisUniqueId': eisUniqueId,
        'category': category,
        'erpNetSales': erpNetSales,
        'eisNetSales': eisNetSales,
        'erpVatAmt': erpVatAmt,
        'eisVatAmt': eisVatAmt,
        'erpTotalDue': erpTotalDue,
        'eisTotalDue': eisTotalDue,
        'variancePhp': variancePhp,
        'detail': detail,
      };
}

// Gene - Dec, 30, 2026: extend ReconciliationRunModel with ERP control totals, exceptions, and CSV export
class ReconciliationRunModel {
  final String id;
  final String workspaceId;
  final String? taxpayerId;
  final String periodLabel;
  final int erpCount;
  final int middlewareCount;
  final int birTransmittedCount;
  final int queuedCount;
  final int rejectedCount;
  final int dlqOpenCount;
  final int slaAtRiskCount;
  final double erpNetSales;
  final double birNetSales;
  final double casSalesTotal;
  final double varianceAmt;
  final String status;
  final Map<String, dynamic> summary;
  final String createdAt;
  final int erpControlCount;
  final double erpControlTotalDue;
  final int discrepancyCount;
  final List<ReconciliationExceptionModel> exceptions;

  const ReconciliationRunModel({
    required this.id,
    required this.workspaceId,
    this.taxpayerId,
    required this.periodLabel,
    required this.erpCount,
    required this.middlewareCount,
    required this.birTransmittedCount,
    required this.queuedCount,
    required this.rejectedCount,
    required this.dlqOpenCount,
    required this.slaAtRiskCount,
    required this.erpNetSales,
    required this.birNetSales,
    required this.casSalesTotal,
    required this.varianceAmt,
    required this.status,
    required this.summary,
    required this.createdAt,
    this.erpControlCount = 0,
    this.erpControlTotalDue = 0.0,
    this.discrepancyCount = 0,
    this.exceptions = const [],
  });

  factory ReconciliationRunModel.fromJson(Map<String, dynamic> json) {
    final rawExceptions = (json['exceptions'] as List<dynamic>?) ?? const [];
    final parsedExceptions = rawExceptions
        .map(
          (e) => ReconciliationExceptionModel.fromJson(
            Map<String, dynamic>.from(e as Map),
          ),
        )
        .toList();
    return ReconciliationRunModel(
      id: json['id']?.toString() ?? '',
      workspaceId: json['workspaceId']?.toString() ?? 'ws-local',
      taxpayerId: json['taxpayerId']?.toString(),
      periodLabel: json['periodLabel']?.toString() ?? '',
      erpCount: (json['erpCount'] as num?)?.toInt() ?? 0,
      middlewareCount: (json['middlewareCount'] as num?)?.toInt() ?? 0,
      birTransmittedCount: (json['birTransmittedCount'] as num?)?.toInt() ?? 0,
      queuedCount: (json['queuedCount'] as num?)?.toInt() ?? 0,
      rejectedCount: (json['rejectedCount'] as num?)?.toInt() ?? 0,
      dlqOpenCount: (json['dlqOpenCount'] as num?)?.toInt() ?? 0,
      slaAtRiskCount: (json['slaAtRiskCount'] as num?)?.toInt() ?? 0,
      erpNetSales: (json['erpNetSales'] as num?)?.toDouble() ?? 0.0,
      birNetSales: (json['birNetSales'] as num?)?.toDouble() ?? 0.0,
      casSalesTotal: (json['casSalesTotal'] as num?)?.toDouble() ?? 0.0,
      varianceAmt: (json['varianceAmt'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'RECONCILED',
      summary: Map<String, dynamic>.from(
        (json['summary'] as Map?) ?? const {},
      ),
      createdAt: json['createdAt']?.toString() ?? '',
      erpControlCount: (json['erpControlCount'] as num?)?.toInt() ?? 0,
      erpControlTotalDue:
          (json['erpControlTotalDue'] as num?)?.toDouble() ?? 0.0,
      discrepancyCount: (json['discrepancyCount'] as num?)?.toInt() ??
          parsedExceptions.length,
      exceptions: parsedExceptions,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'taxpayerId': taxpayerId,
        'periodLabel': periodLabel,
        'erpCount': erpCount,
        'middlewareCount': middlewareCount,
        'birTransmittedCount': birTransmittedCount,
        'queuedCount': queuedCount,
        'rejectedCount': rejectedCount,
        'dlqOpenCount': dlqOpenCount,
        'slaAtRiskCount': slaAtRiskCount,
        'erpNetSales': erpNetSales,
        'birNetSales': birNetSales,
        'casSalesTotal': casSalesTotal,
        'varianceAmt': varianceAmt,
        'status': status,
        'summary': summary,
        'createdAt': createdAt,
        'erpControlCount': erpControlCount,
        'erpControlTotalDue': erpControlTotalDue,
        'discrepancyCount': discrepancyCount,
        'exceptions': exceptions.map((e) => e.toJson()).toList(),
      };

  static String _csvCell(Object? value) {
    final s = value?.toString() ?? '';
    if (s.contains(',') ||
        s.contains('"') ||
        s.contains('\n') ||
        s.contains('\r')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  String toAuditCsv() {
    final buf = StringBuffer();
    buf.writeln('Section,Metric,Value');
    final summaryRows = <(String, Object?)>[
      ('Run ID', id),
      ('Workspace ID', workspaceId),
      ('Taxpayer ID', taxpayerId ?? ''),
      ('Period Label', periodLabel),
      ('Status', status),
      ('ERP Count', erpCount),
      ('ERP Control Count', erpControlCount),
      ('Middleware Count', middlewareCount),
      ('BIR Transmitted Count', birTransmittedCount),
      ('Queued Count', queuedCount),
      ('Rejected Count', rejectedCount),
      ('DLQ Open Count', dlqOpenCount),
      ('SLA At Risk Count', slaAtRiskCount),
      ('ERP Net Sales', erpNetSales.toStringAsFixed(2)),
      ('ERP Control Total Due', erpControlTotalDue.toStringAsFixed(2)),
      ('BIR Net Sales', birNetSales.toStringAsFixed(2)),
      ('CAS Sales Total', casSalesTotal.toStringAsFixed(2)),
      ('Variance Amount', varianceAmt.toStringAsFixed(2)),
      ('Discrepancy Count', discrepancyCount),
      ('Exception Count', exceptions.length),
      ('Created At', createdAt),
    ];
    for (final row in summaryRows) {
      buf.writeln(
        '${_csvCell('SUMMARY')},${_csvCell(row.$1)},${_csvCell(row.$2)}',
      );
    }

    buf.writeln();
    buf.writeln(
      'Category,InvoiceNo,EisUniqueId,ErpNetSales,EisNetSales,ErpVatAmt,EisVatAmt,ErpTotalDue,EisTotalDue,VariancePhp,Detail',
    );
    for (final ex in exceptions) {
      buf.writeln(
        [
          ex.category,
          ex.invoiceNo,
          ex.eisUniqueId ?? '',
          ex.erpNetSales.toStringAsFixed(2),
          ex.eisNetSales.toStringAsFixed(2),
          ex.erpVatAmt.toStringAsFixed(2),
          ex.eisVatAmt.toStringAsFixed(2),
          ex.erpTotalDue.toStringAsFixed(2),
          ex.eisTotalDue.toStringAsFixed(2),
          ex.variancePhp.toStringAsFixed(2),
          ex.detail,
        ].map(_csvCell).join(','),
      );
    }
    return buf.toString();
  }
}

class CompliancePermitModel {
  final String id;
  final String? taxpayerId;
  final String permitType;
  final String permitNumber;
  final String rdoCode;
  final String status;
  final String? issuedAt;
  final String? expiresAt;
  final String? officerName;
  final String? officerEmail;
  final String notes;

  const CompliancePermitModel({
    required this.id,
    this.taxpayerId,
    required this.permitType,
    required this.permitNumber,
    required this.rdoCode,
    required this.status,
    this.issuedAt,
    this.expiresAt,
    this.officerName,
    this.officerEmail,
    required this.notes,
  });

  factory CompliancePermitModel.fromJson(Map<String, dynamic> json) {
    return CompliancePermitModel(
      id: json['id']?.toString() ?? '',
      taxpayerId: json['taxpayerId']?.toString(),
      permitType: json['permitType']?.toString() ?? 'PTI',
      permitNumber: json['permitNumber']?.toString() ?? '',
      rdoCode: json['rdoCode']?.toString() ?? '044',
      status: json['status']?.toString() ?? 'ACTIVE',
      issuedAt: json['issuedAt']?.toString(),
      expiresAt: json['expiresAt']?.toString(),
      officerName: json['officerName']?.toString(),
      officerEmail: json['officerEmail']?.toString(),
      notes: json['notes']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'taxpayerId': taxpayerId,
        'permitType': permitType,
        'permitNumber': permitNumber,
        'rdoCode': rdoCode,
        'status': status,
        'issuedAt': issuedAt,
        'expiresAt': expiresAt,
        'officerName': officerName,
        'officerEmail': officerEmail,
        'notes': notes,
      };
}

class KeyHistoryEntryModel {
  final String id;
  final String? taxpayerId;
  final String keyId;
  final int keyVersion;
  final String? certSerial;
  final String? certIssuer;
  final String? validFrom;
  final String? validUntil;
  final String status;
  final String? rotatedAt;

  const KeyHistoryEntryModel({
    required this.id,
    this.taxpayerId,
    required this.keyId,
    required this.keyVersion,
    this.certSerial,
    this.certIssuer,
    this.validFrom,
    this.validUntil,
    required this.status,
    this.rotatedAt,
  });

  factory KeyHistoryEntryModel.fromJson(Map<String, dynamic> json) {
    return KeyHistoryEntryModel(
      id: json['id']?.toString() ?? '',
      taxpayerId: json['taxpayerId']?.toString(),
      keyId: json['keyId']?.toString() ?? '',
      keyVersion: (json['keyVersion'] as num?)?.toInt() ?? 1,
      certSerial: json['certSerial']?.toString(),
      certIssuer: json['certIssuer']?.toString(),
      validFrom: json['validFrom']?.toString(),
      validUntil: json['validUntil']?.toString(),
      status: json['status']?.toString() ?? 'ACTIVE',
      rotatedAt: json['rotatedAt']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'taxpayerId': taxpayerId,
        'keyId': keyId,
        'keyVersion': keyVersion,
        'certSerial': certSerial,
        'certIssuer': certIssuer,
        'validFrom': validFrom,
        'validUntil': validUntil,
        'status': status,
        'rotatedAt': rotatedAt,
      };
}

class ComplianceAlertModel {
  final String id;
  final String? taxpayerId;
  final String severity;
  final String alertType;
  final String? entityId;
  final String message;
  final bool isResolved;
  final String createdAt;

  const ComplianceAlertModel({
    required this.id,
    this.taxpayerId,
    required this.severity,
    required this.alertType,
    this.entityId,
    required this.message,
    required this.isResolved,
    required this.createdAt,
  });

  factory ComplianceAlertModel.fromJson(Map<String, dynamic> json) {
    return ComplianceAlertModel(
      id: json['id']?.toString() ?? '',
      taxpayerId: json['taxpayerId']?.toString(),
      severity: json['severity']?.toString() ?? 'INFO',
      alertType: json['alertType']?.toString() ?? '',
      entityId: json['entityId']?.toString(),
      message: json['message']?.toString() ?? '',
      isResolved: json['isResolved'] == true,
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'taxpayerId': taxpayerId,
        'severity': severity,
        'alertType': alertType,
        'entityId': entityId,
        'message': message,
        'isResolved': isResolved,
        'createdAt': createdAt,
      };
}
