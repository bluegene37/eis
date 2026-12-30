// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded Vault & Annex B Audit Trail with Soft UI 2.0 sculpted cards and recessed key/hash wells.
// Gene - Dec, 5, 2026: add BIR permit/ESP accreditation tracker, SLA alerts, and key rotation history
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 30, 2026: import CAS Annex A-F evaluator and PDF template renderer
import '../core/bir/annual_returns_fx_service.dart';
import '../core/bir/bir_pdf_templates.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
// Gene - Dec, 23, 2026: import workspace roles for UI RBAC gating on Vault & Permits
import '../models/workspace_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
// Gene - Dec, 25, 2026: import file downloader and onboarding wizard dialog
import '../utils/file_downloader.dart';
import '../widgets/neumorphic_widgets.dart';
import '../widgets/onboarding_wizard_dialog.dart';
import '../widgets/shared_components.dart';

class VaultAuditScreen extends StatefulWidget {
  final List<TaxpayerProfileModel> taxpayers;
  final IesApiClient api;
  final VoidCallback onRefresh;
  // Gene - Nov, 20, 2026: Added refreshNonce so parent actions and backend switches refresh the Annex B audit trail automatically.
  final int refreshNonce;

  // const VaultAuditScreen({
  //   super.key,
  //   required this.taxpayers,
  //   required this.api,
  //   required this.onRefresh,
  // });
  const VaultAuditScreen({
    super.key,
    required this.taxpayers,
    required this.api,
    required this.onRefresh,
    this.refreshNonce = 0,
  });

  @override
  State<VaultAuditScreen> createState() => _VaultAuditScreenState();
}

class _VaultAuditScreenState extends State<VaultAuditScreen> {
  AuditTrailResponseModel? _audit;
  List<CompliancePermitModel> _permits = const [];
  List<KeyHistoryEntryModel> _keyHistory = const [];
  List<ComplianceAlertModel> _alerts = const [];
  // Gene - Dec, 25, 2026: surface middleware fetch failures in Supabase mode instead of silently showing empty lists
  String? _middlewareError;
  bool _loading = false;
  // Gene - Dec, 23, 2026: track latest audit fetch sequence and gate sensitive actions by role
  int _auditLoadSeq = 0;

  // Gene - Dec, 25, 2026: track audit search/filter state and workspace MFA policy updates
  final _auditSearchCtrl = TextEditingController();
  String _auditSearchQuery = '';
  String _auditCategory = 'ALL';
  bool _mfaPolicyBusy = false;
  String? _mfaPolicyMessage;
  bool _mfaPolicyIsError = false;
  // Gene - Dec, 30, 2026: state for CAS Annex A-F & eAFS readiness evaluation
  CasAnnexReadinessReport? _casAnnexReport;
  bool _casAnnexLoading = false;

  bool get _canRotateKeys =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canRotateKeys ?? false);

  bool get _canManageTaxpayers =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canManageTaxpayers ?? false);

  bool get _canManageGateway =>
      widget.api.activeRole?.canManageGateway ?? false;

  bool get _canManagePermits {
    if (!widget.api.isSupabase) return true;
    final role = widget.api.activeRole;
    return role == EisUserRole.admin ||
        role == EisUserRole.accountant ||
        role == EisUserRole.securityOfficer;
  }

  @override
  void initState() {
    super.initState();
    _loadAudit();
  }

  @override
  void dispose() {
    _auditSearchCtrl.dispose();
    super.dispose();
  }

  /*
  // Gene - Nov, 20, 2026: Reload Annex B audit trail when refreshNonce or API client changes.
  @override
  void didUpdateWidget(covariant VaultAuditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshNonce != widget.refreshNonce ||
        oldWidget.api != widget.api) {
      _loadAudit();
    }
  }
  */
  // Gene - Dec, 30, 2026: also reload when active taxpayer list changes so CAS Annex A-F refreshes
  @override
  void didUpdateWidget(covariant VaultAuditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshNonce != widget.refreshNonce ||
        oldWidget.api != widget.api ||
        oldWidget.taxpayers.firstOrNull?.id != widget.taxpayers.firstOrNull?.id) {
      _loadAudit();
    }
  }

  /*
  Future<void> _loadAudit() async {
    setState(() => _loading = true);
    try {
      final res = await widget.api.fetchAuditTrail();
      if (mounted) setState(() => _audit = res);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
  */
  // Gene - Dec, 5, 2026: load permits, key rotation history, and SLA alerts alongside Annex B trail
  Future<void> _loadAudit() async {
    final reqSeq = ++_auditLoadSeq;
    setState(() => _loading = true);
    try {
      final res = await widget.api.fetchAuditTrail();
      if (reqSeq != _auditLoadSeq) return;
      var permits = const <CompliancePermitModel>[];
      var keys = const <KeyHistoryEntryModel>[];
      var alerts = const <ComplianceAlertModel>[];
      String? middlewareErr;
      try {
        permits = await widget.api.fetchPermits();
        keys = await widget.api.fetchKeyHistory();
        alerts = await widget.api.fetchAlerts();
      } catch (e) {
        // Only ignore missing middleware endpoints on legacy REST servers.
        if (widget.api.isSupabase) {
          middlewareErr = e.toString().replaceFirst('Exception: ', '');
        }
      }
      /*
      if (mounted && reqSeq == _auditLoadSeq) {
        setState(() {
          _audit = res;
          _permits = permits;
          _keyHistory = keys;
          _alerts = alerts;
          _middlewareError = middlewareErr;
        });
      }
      */
      // Gene - Dec, 30, 2026: auto-evaluate CAS Annex A-F readiness when taxpayer loads
      CasAnnexReadinessReport? annexReport;
      final activeTpId = widget.taxpayers.firstOrNull?.id;
      if (activeTpId != null && activeTpId.isNotEmpty) {
        try {
          annexReport = await widget.api.evaluateCasAnnexReadiness(
            taxpayerId: activeTpId,
          );
        } catch (_) {
          // Keep audit view working if CAS Annex endpoint is unavailable.
        }
      }
      if (mounted && reqSeq == _auditLoadSeq) {
        setState(() {
          _audit = res;
          _permits = permits;
          _keyHistory = keys;
          _alerts = alerts;
          _middlewareError = middlewareErr;
          if (annexReport != null) {
            _casAnnexReport = annexReport;
          }
        });
      }
    } catch (e) {
      if (mounted && reqSeq == _auditLoadSeq) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load audit trail: $e')),
        );
      }
    } finally {
      if (mounted && reqSeq == _auditLoadSeq) setState(() => _loading = false);
    }
  }

  // Gene - Dec, 23, 2026: confirm before rotating taxpayer RSA-2048 JWS and AES-256 keys
  Future<void> _confirmAndRotateKeys(TaxpayerProfileModel tp) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rotate Signing Keys?'),
        content: Text(
          'This replaces the active RSA-2048 JWS and AES-256 keys for ${tp.registeredName} (TIN ${tp.tin}). Previous keys stay in history for audit verification.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Rotate Keys'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.api.rotateTaxpayerKeys(tp.id);
      widget.onRefresh();
      await _loadAudit();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rotated keys for TIN ${tp.tin}.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Key rotation failed: $e')),
        );
      }
    }
  }

  Future<void> _showPermitDialog([CompliancePermitModel? existing]) async {
    final numberCtrl = TextEditingController(
      text: existing?.permitNumber ?? 'PTT-RDO044-2026-0900',
    );
    final rdoCtrl = TextEditingController(text: existing?.rdoCode ?? '044');
    final officerCtrl = TextEditingController(
      text: existing?.officerName ?? 'Compliance Officer',
    );
    final emailCtrl = TextEditingController(
      text: existing?.officerEmail ?? 'compliance@example.ph',
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    // Gene - Dec, 23, 2026: align permit types/statuses with DB CHECK constraints so Edit Permit never crashes
    final rawType = (existing?.permitType ?? 'PTI').toUpperCase();
    var permitType = rawType == 'ESP_RMC110'
        ? 'ESP_ACCREDITATION'
        : (const ['PTI', 'EIS_CERT', 'PTT', 'CAS_AC', 'ESP_ACCREDITATION']
                .contains(rawType)
            ? rawType
            : 'PTI');
    final rawStatus = (existing?.status ?? 'ACTIVE').toUpperCase();
    var status = rawStatus == 'PENDING_RENEWAL'
        ? 'EXPIRING_SOON'
        : (const ['PENDING', 'ACTIVE', 'EXPIRING_SOON', 'EXPIRED', 'REVOKED']
                .contains(rawStatus)
            ? rawStatus
            : 'ACTIVE');

    // Gene - Dec, 25, 2026: show inline validation error when permit number is blank instead of closing silently
    String? numberError;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(
            existing == null ? 'Add BIR Compliance Permit' : 'Edit BIR Permit',
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: permitType,
                    decoration: const InputDecoration(
                      labelText: 'Permit / Accreditation Type',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'PTI', child: Text('PTI - Permit to Issue')),
                      DropdownMenuItem(value: 'EIS_CERT', child: Text('EIS_CERT - EIS Certification')),
                      DropdownMenuItem(value: 'PTT', child: Text('PTT - Permit to Transmit')),
                      DropdownMenuItem(value: 'CAS_AC', child: Text('CAS_AC - Acknowledgement Cert')),
                      DropdownMenuItem(value: 'ESP_ACCREDITATION', child: Text('ESP_ACCREDITATION - RMC 110-2026')),
                    ],
                    onChanged: (v) =>
                        setDlgState(() => permitType = v ?? 'PTI'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: numberCtrl,
                    decoration: InputDecoration(
                      labelText: 'Permit / Certificate Number',
                      errorText: numberError,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: rdoCtrl,
                          decoration: const InputDecoration(
                            labelText: 'RDO Code',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: status,
                          decoration: const InputDecoration(
                            labelText: 'Status',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'PENDING', child: Text('PENDING')),
                            DropdownMenuItem(value: 'ACTIVE', child: Text('ACTIVE')),
                            DropdownMenuItem(value: 'EXPIRING_SOON', child: Text('EXPIRING SOON')),
                            DropdownMenuItem(value: 'EXPIRED', child: Text('EXPIRED')),
                            DropdownMenuItem(value: 'REVOKED', child: Text('REVOKED')),
                          ],
                          onChanged: (v) =>
                              setDlgState(() => status = v ?? 'ACTIVE'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: officerCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Responsible Officer / DPO',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: emailCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Officer Email',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notes',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (numberCtrl.text.trim().isEmpty) {
                  setDlgState(
                    () => numberError = 'Permit / Certificate Number is required.',
                  );
                  return;
                }
                Navigator.of(ctx).pop(true);
              },
              child: const Text('Save Permit'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && numberCtrl.text.trim().isNotEmpty) {
      try {
        await widget.api.upsertPermit({
          if (existing != null) 'id': existing.id,
          'taxpayerId': widget.taxpayers.firstOrNull?.id,
          'permitType': permitType,
          'permitNumber': numberCtrl.text.trim(),
          'rdoCode': rdoCtrl.text.trim().isEmpty ? '044' : rdoCtrl.text.trim(),
          'status': status,
          'officerName': officerCtrl.text.trim(),
          'officerEmail': emailCtrl.text.trim(),
          'notes': notesCtrl.text.trim(),
        });
        await _loadAudit();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to save permit: $e')),
          );
        }
      }
    }
    numberCtrl.dispose();
    rdoCtrl.dispose();
    officerCtrl.dispose();
    emailCtrl.dispose();
    notesCtrl.dispose();
  }

//   @override
//   Widget build(BuildContext context) {
//     return ListView(
//       padding: const EdgeInsets.all(20),
//       children: [
//         SectionCard(
//           title: 'Multi-TIN / Multi-Branch Cryptographic Key Vault',
//           subtitle:
//               'Per-TIN isolated RSA-2048 X.509 JWS signing keys, AES-256 transport secrets, EIS Cert IDs & Permit to Transmit (PTT).',
//           child: Column(
//             children: widget.taxpayers.map((tp) {
//               return Card(
//                 elevation: 0,
//                 color: Theme.of(context).colorScheme.surfaceContainer,
//                 margin: const EdgeInsets.only(bottom: 12),
//                 child: Padding(
//                   padding: const EdgeInsets.all(14),
//                   child: Column(
//                     crossAxisAlignment: CrossAxisAlignment.start,
//                     children: [
//                       Row(
//                         children: [
//                           Expanded(
//                             child: Text(
//                               '${tp.registeredName} (TIN: ${tp.tin})',
//                               style: const TextStyle(
//                                   fontWeight: FontWeight.w700, fontSize: 15),
//                             ),
//                           ),
//                           StatusBadge(
//                             label: '${tp.taxType} | ${tp.eisCertId}',
//                             color: const Color(0xFF0F766E),
//                           ),
//                         ],
//                       ),
//                       const SizedBox(height: 6),
//                       Text(
//                         'PTT: ${tp.pttNumber}   |   Active JWS Key ID: ${tp.keyId}',
//                         style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
//                       ),
//                       const SizedBox(height: 8),
//                       Wrap(
//                         spacing: 8,
//                         runSpacing: 8,
//                         children: tp.branches.map((b) {
//                           return Chip(
//                             label: Text(
//                               'Branch ${b.branchCd} (${b.branchName}) • Seq #${b.lastSequence}',
//                               style: const TextStyle(fontSize: 12),
//                             ),
//                           );
//                         }).toList(),
//                       ),
//                       const SizedBox(height: 10),
//                       Row(
//                         children: [
//                           OutlinedButton.icon(
//                             onPressed: () async {
//                               await widget.api.rotateTaxpayerKeys(tp.id);
//                               widget.onRefresh();
//                               _loadAudit();
//                             },
//                             icon: const Icon(Icons.vpn_key_outlined, size: 16),
//                             label: const Text('Rotate RSA-2048 JWS & AES-256 Keys'),
//                           ),
//                         ],
//                       ),
//                     ],
//                   ),
//                 ),
//               );
//             }).toList(),
//           ),
//         ),
//         const SizedBox(height: 16),
//         SectionCard(
//           title: 'RMC 5-2021 Annex B Immutable Audit Trail (SHA-256 Hash Chain)',
//           subtitle:
//               'Tamper-evident sequential activity log linking prevHash -> entryHash across all EIS & CAS actions.',
//           trailing: Row(
//             mainAxisSize: MainAxisSize.min,
//             children: [
//               if (_audit != null)
//                 StatusBadge(
//                   label: _audit!.valid
//                       ? 'CHAIN VERIFIED (${_audit!.totalEntries})'
//                       : 'TAMPER DETECTED AT SEQ ${_audit!.brokenAtSeq}',
//                   color: _audit!.valid
//                       ? const Color(0xFF0F766E)
//                       : Theme.of(context).colorScheme.error,
//                   icon: _audit!.valid ? Icons.verified_user : Icons.warning_amber,
//                 ),
//               IconButton(
//                 onPressed: _loadAudit,
//                 icon: const Icon(Icons.refresh_rounded),
//               ),
//             ],
//           ),
//           child: _loading || _audit == null
//               ? const Center(child: CircularProgressIndicator())
//               : Column(
//                   children: _audit!.entries.take(25).map((e) {
//                     return ListTile(
//                       dense: true,
//                       contentPadding: EdgeInsets.zero,
//                       leading: CircleAvatar(
//                         radius: 14,
//                         child: Text('${e.seq}', style: const TextStyle(fontSize: 11)),
//                       ),
//                       title: Text(
//                         '${e.action}  •  ${e.entityId}',
//                         style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
//                       ),
//                       subtitle: Text(
//                         '${e.timestamp} | Actor: ${e.actor}\n${e.details}\nSHA-256: ${e.entryHash.substring(0, 24)}...',
//                         style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
//                       ),
//                     );
//                   }).toList(),
//                 ),
//         ),
//       ],
//     );
//   }
  // Gene - Dec, 25, 2026: helpers for go-live readiness checks, onboarding wizard, MFA policy toggle, and audit CSV export
  bool _hasActivePermit(TaxpayerProfileModel? tp, List<String> types) {
    return _permits.any((p) {
      final matchesTp =
          tp == null || p.taxpayerId == null || p.taxpayerId == tp.id;
      return matchesTp &&
          p.status.toUpperCase() == 'ACTIVE' &&
          types.contains(p.permitType.toUpperCase());
    });
  }

  Future<void> _openOnboardingWizard() async {
    final completed = await showTaxpayerOnboardingWizard(
      context,
      api: widget.api,
    );
    if (completed == true) {
      widget.onRefresh();
      await _loadAudit();
    }
  }

  Future<void> _toggleWorkspaceMfaPolicy(bool value) async {
    setState(() {
      _mfaPolicyBusy = true;
      _mfaPolicyMessage = null;
      _mfaPolicyIsError = false;
    });
    try {
      final updated = await widget.api.updateWorkspaceSecurityPolicy(
        requireMfa: value,
      );
      widget.onRefresh();
      await _loadAudit();
      if (mounted) {
        setState(() {
          _mfaPolicyMessage = updated
              ? 'TOTP 2FA (AAL2) is now required for all workspace members.'
              : 'TOTP 2FA (AAL2) requirement turned off for workspace members.';
          _mfaPolicyIsError = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _mfaPolicyMessage =
              'Failed to update security policy: ${e.toString().replaceFirst('Exception: ', '')}';
          _mfaPolicyIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _mfaPolicyBusy = false);
    }
  }

  bool _matchesAuditCategory(AuditTrailEntryModel e, String category) {
    if (category == 'ALL') return true;
    final a = e.action.toUpperCase();
    switch (category) {
      case 'INVOICES':
        return a.contains('INVOICE') ||
            a.contains('INGEST') ||
            a.contains('RETRY') ||
            a.contains('DLQ') ||
            a.contains('CREDIT') ||
            a.contains('CONNECTOR') ||
            a.contains('TRANSMIT');
      case 'SECURITY/KEYS':
        return a.contains('KEY') ||
            a.contains('SECURITY') ||
            a.contains('MFA') ||
            a.contains('JWS') ||
            a.contains('AES') ||
            a.contains('AUTH') ||
            a.contains('ROTATE');
      case 'REPORTS':
        return a.contains('EXPORT') ||
            a.contains('REPORT') ||
            a.contains('SLSP') ||
            a.contains('2550Q') ||
            a.contains('1601EQ') ||
            a.contains('RECON');
      case 'ADMIN':
        return a.contains('TAXPAYER') ||
            a.contains('BRANCH') ||
            a.contains('WORKSPACE') ||
            a.contains('MEMBER') ||
            a.contains('INVITE') ||
            a.contains('GATEWAY') ||
            a.contains('PERMIT') ||
            a.contains('ERP_CONNECTION') ||
            a.contains('TAX_MAPPING');
      default:
        return true;
    }
  }

  bool _matchesAuditSearch(AuditTrailEntryModel e, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return e.actor.toLowerCase().contains(q) ||
        e.action.toLowerCase().contains(q) ||
        e.taxpayerTin.toLowerCase().contains(q) ||
        e.entityId.toLowerCase().contains(q) ||
        e.details.toLowerCase().contains(q);
  }

  String _sanitizeCsvCell(String value) {
    final clean = value
        .replaceAll('"', '')
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
    if (RegExp(r'^[=+\-@\t]').hasMatch(clean)) {
      return "'$clean";
    }
    return clean;
  }

  Future<void> _exportAuditCsv(List<AuditTrailEntryModel> entries) async {
    final buf = StringBuffer()
      ..writeln(
        'Seq,Timestamp,Actor,Action,TaxpayerTIN,EntityId,Details,PrevHash,EntryHash',
      );
    for (final e in entries) {
      buf.writeln(
        [
          '${e.seq}',
          '"${_sanitizeCsvCell(e.timestamp)}"',
          '"${_sanitizeCsvCell(e.actor)}"',
          '"${_sanitizeCsvCell(e.action)}"',
          '"${_sanitizeCsvCell(e.taxpayerTin)}"',
          '"${_sanitizeCsvCell(e.entityId)}"',
          '"${_sanitizeCsvCell(e.details)}"',
          '"${_sanitizeCsvCell(e.prevHash)}"',
          '"${_sanitizeCsvCell(e.entryHash)}"',
        ].join(','),
      );
    }
    final dateTag = DateTime.now().toIso8601String().substring(0, 10);
    final saved = await downloadTextFile(
      filename: 'annex_b_audit_trail_$dateTag.csv',
      content: buf.toString(),
      mimeType: 'text/csv',
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved != null
                ? 'Exported ${entries.length} audit entries to $saved'
                : 'Exported ${entries.length} audit entries as CSV.',
          ),
        ),
      );
    }
  }

  Widget _buildReadinessSection(
    BuildContext context,
    EisNeumorphicTokens tokens,
  ) {
    final activeTp = widget.taxpayers.firstOrNull;
    final checks = <(String, bool)>[
      (
        'Taxpayer TIN & Tax Type registered',
        activeTp != null &&
            activeTp.tin.trim().isNotEmpty &&
            activeTp.taxType.trim().isNotEmpty,
      ),
      (
        'Head Office / Branches configured',
        activeTp != null && activeTp.branches.isNotEmpty,
      ),
      (
        'Active BIR Permit to Transmit (EIS_PTT)',
        _hasActivePermit(activeTp, const ['EIS_PTT', 'PTT', 'PTI']),
      ),
      (
        'Active CAS Acknowledgement Certificate (CAS_AC)',
        _hasActivePermit(activeTp, const ['CAS_AC']),
      ),
      (
        'RSA-2048 & AES-256 Vault Keys provisioned',
        activeTp != null && activeTp.keyId.trim().isNotEmpty,
      ),
      (
        'Annex B SHA-256 Audit Chain verified',
        _audit?.valid == true,
      ),
    ];
    final passedCount = checks.where((c) => c.$2).length;
    final subtitle = activeTp != null
        ? '${activeTp.registeredName} (TIN ${activeTp.tin}) - $passedCount of 6 checks ready'
        : 'Register a taxpayer profile to start BIR accreditation and go-live checks.';

    return SectionCard(
      icon: Icons.checklist_rtl_rounded,
      title: 'BIR Accreditation & Go-Live Readiness',
      subtitle: subtitle,
      trailing: StatusBadge(
        label: '$passedCount / 6 READY',
        color: passedCount == 6 ? tokens.success : tokens.warning,
        icon: passedCount == 6
            ? Icons.verified_rounded
            : Icons.pending_actions_rounded,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: passedCount / 6.0,
              minHeight: 8,
              backgroundColor: tokens.surfaceRecessed,
              color: passedCount == 6 ? tokens.success : tokens.accentPrimary,
            ),
          ),
          const SizedBox(height: 12),
          // Gene - Dec, 25, 2026: arrange the 6 readiness checks in a compact 2-column grid on desktop
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCols = constraints.maxWidth >= 640;
              final itemWidth = twoCols
                  ? (constraints.maxWidth - 12) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: 12,
                runSpacing: 8,
                children: checks.map((item) {
                  final (label, ok) = item;
                  return SizedBox(
                    width: itemWidth,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(
                          ok
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 16,
                          color: ok ? tokens.success : tokens.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight:
                                  ok ? FontWeight.w600 : FontWeight.w500,
                              color:
                                  ok ? tokens.textPrimary : tokens.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        StatusBadge(
                          label: ok ? 'PASS' : 'PENDING',
                          color: ok ? tokens.success : tokens.warning,
                        ),
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: _canManageTaxpayers
                    ? ''
                    : 'Requires Admin or Accountant role',
                child: FilledButton.tonalIcon(
                  onPressed:
                      _canManageTaxpayers ? _openOnboardingWizard : null,
                  icon: const Icon(Icons.rocket_launch_outlined, size: 18),
                  label: const Text('Guided Onboarding Wizard'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Gene - Dec, 30, 2026: evaluate BIR CAS Annex A-F and eAFS readiness package and export PDF/HTML
  Future<void> _runCasAnnexAudit() async {
    final tp = widget.taxpayers.firstOrNull;
    if (tp == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Register a taxpayer profile first.')),
      );
      return;
    }
    setState(() => _casAnnexLoading = true);
    try {
      final report = await widget.api.evaluateCasAnnexReadiness(
        taxpayerId: tp.id,
      );
      if (mounted) setState(() => _casAnnexReport = report);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('CAS Annex audit failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _casAnnexLoading = false);
    }
  }

  Future<void> _downloadCasAnnexPdf(CasAnnexReadinessReport report) async {
    try {
      final tp = widget.taxpayers.firstOrNull;
      final tin = tp?.tin ?? report.taxpayerTin;
      final bytes = BirPdfTemplates.renderCasAnnexAuditPdf(
        report,
        taxpayerName: tp?.registeredName ?? report.taxpayerName,
        taxpayerTin: tin,
      );
      final filename = 'BIR-CAS-ANNEX-$tin.pdf';
      final saved = await downloadBinaryFile(
        filename: filename,
        bytes: bytes,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              saved != null ? 'Saved PDF: $saved' : 'Downloaded $filename',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('CAS Annex PDF download failed: $e')),
        );
      }
    }
  }

  Future<void> _downloadCasAnnexHtml(CasAnnexReadinessReport report) async {
    try {
      final tin = widget.taxpayers.firstOrNull?.tin ?? report.taxpayerTin;
      final filename = 'BIR-CAS-ANNEX-$tin.html';
      final saved = await downloadTextFile(
        filename: filename,
        content: report.htmlContent,
        mimeType: 'text/html;charset=utf-8',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(saved ?? 'Downloaded $filename')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('CAS Annex HTML download failed: $e')),
        );
      }
    }
  }

  Widget _buildCasAnnexSection(
    BuildContext context,
    EisNeumorphicTokens tokens,
  ) {
    final report = _casAnnexReport;
    final activeTp = widget.taxpayers.firstOrNull;
    return SectionCard(
      icon: Icons.verified_outlined,
      title: 'BIR CAS Annex A-F & eAFS Readiness',
      subtitle: activeTp != null
          ? 'Verify 7 statutory CAS Annex A-F and eAFS filing checks for ${activeTp.registeredName} (TIN ${activeTp.tin}).'
          : 'Register a taxpayer profile to evaluate CAS Annex A-F and eAFS readiness.',
      trailing: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (report != null) ...[
            StatusBadge(
              label: '${report.overallScore} / ${report.maxScore}',
              color: report.overallScore == report.maxScore
                  ? tokens.success
                  : tokens.warning,
            ),
            StatusBadge(
              label: report.isEafsReady ? 'eAFS Ready' : 'Action Required',
              color: report.isEafsReady ? tokens.success : tokens.warning,
              icon: report.isEafsReady
                  ? Icons.check_circle_outline_rounded
                  : Icons.warning_amber_rounded,
            ),
          ],
          FilledButton.tonalIcon(
            key: const Key('vault_run_cas_annex_btn'),
            onPressed: _casAnnexLoading ? null : _runCasAnnexAudit,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('Run CAS Annex Audit'),
          ),
        ],
      ),
      child: _casAnnexLoading
          ? const Center(child: CircularProgressIndicator())
          : report == null
              ? Text(
                  'Click "Run CAS Annex Audit" to evaluate Annex A through F and eAFS compliance.',
                  style: TextStyle(color: tokens.textSecondary),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...report.checks.map((c) {
                      return NeumorphicSurface(
                        depth: NeumorphicDepth.subtle,
                        borderRadius: 12,
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              c.passed
                                  ? Icons.check_circle_rounded
                                  : Icons.warning_amber_rounded,
                              size: 18,
                              color: c.passed ? tokens.success : tokens.warning,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.title,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    c.details,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: const Key('vault_download_cas_annex_pdf_btn'),
                          onPressed: () => _downloadCasAnnexPdf(report),
                          icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                          label: const Text('Download CAS Annex PDF'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _downloadCasAnnexHtml(report),
                          icon: const Icon(Icons.html_rounded, size: 16),
                          label: const Text('Download Annex HTML'),
                        ),
                      ],
                    ),
                  ],
                ),
    );
  }

  Widget _buildWorkspaceSecurityPolicyCard(
    BuildContext context,
    EisNeumorphicTokens tokens,
  ) {
    final requireMfa = widget.api.activeWorkspace?.requireMfa ?? false;
    final canManage = _canManageGateway;
    return SectionCard(
      icon: Icons.security_rounded,
      title: 'Workspace Security Policy',
      subtitle:
          'Enforce authenticator-based two-factor assurance across workspace logins.',
      trailing: StatusBadge(
        label: requireMfa ? 'AAL2 REQUIRED' : 'OPTIONAL',
        color: requireMfa ? tokens.success : tokens.textSecondary,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Tooltip(
            message: canManage
                ? ''
                : 'Requires Admin or Security Officer role',
            // Gene - Dec, 25, 2026: wrap SwitchListTile in transparent Material inside NeumorphicSurface
            child: Material(
              type: MaterialType.transparency,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Require TOTP 2FA (AAL2) for All Workspace Members',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
                subtitle: Text(
                  'When enabled, members must enroll and verify TOTP MFA before accessing workspace data.',
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
                value: requireMfa,
                onChanged: (canManage && !_mfaPolicyBusy)
                    ? (v) => _toggleWorkspaceMfaPolicy(v)
                    : null,
              ),
            ),
          ),
          if (_mfaPolicyMessage != null) ...[
            const SizedBox(height: 8),
            Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                _mfaPolicyMessage!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _mfaPolicyIsError ? tokens.danger : tokens.success,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    final allAuditEntries = _audit?.entries ?? const <AuditTrailEntryModel>[];
    final filteredAuditEntries = allAuditEntries
        .where(
          (e) =>
              _matchesAuditCategory(e, _auditCategory) &&
              _matchesAuditSearch(e, _auditSearchQuery),
        )
        .toList();
    // Gene - Dec, 25, 2026: show up to 25 entries by default or 50 when filtering
    final displayLimit =
        (_auditSearchQuery.trim().isNotEmpty || _auditCategory != 'ALL')
            ? 50
            : 25;
    final displayedAuditEntries =
        filteredAuditEntries.take(displayLimit).toList();
    const auditCategories = [
      'ALL',
      'INVOICES',
      'SECURITY/KEYS',
      'REPORTS',
      'ADMIN',
    ];

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (_middlewareError != null) ...[
          Semantics(
            container: true,
            liveRegion: true,
            child: NeumorphicWell(
              borderRadius: 14,
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: tokens.danger),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Middleware data unavailable (permits, alerts, key history): $_middlewareError',
                      style: TextStyle(
                        color: tokens.danger,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _loadAudit,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        ],
        // _buildReadinessSection(context, tokens),
        // const SizedBox(height: 18),
        // Gene - Dec, 25, 2026: keep Key Vault and Annex B Audit Trail at top so chain badge stays above the fold
        SectionCard(
          icon: Icons.vpn_key_rounded,
          title: 'Multi-TIN / Multi-Branch Cryptographic Key Vault',
          subtitle:
              'Per-TIN isolated RSA-2048 X.509 JWS signing keys, AES-256 transport secrets, EIS Cert IDs & Permit to Transmit (PTT).',
          child: Column(
            children: widget.taxpayers.map((tp) {
              return NeumorphicSurface(
                depth: NeumorphicDepth.subtle,
                borderRadius: 16,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${tp.registeredName} (TIN: ${tp.tin})',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        StatusBadge(
                          label: '${tp.taxType} | ${tp.eisCertId}',
                          color: tokens.success,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    NeumorphicWell(
                      borderRadius: 10,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: SelectableText(
                        'PTT: ${tp.pttNumber}   |   Active JWS Key ID: ${tp.keyId}',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: tp.branches.map((b) {
                        return Chip(
                          label: Text(
                            'Branch ${b.branchCd} (${b.branchName}) • Seq #${b.lastSequence}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Tooltip(
                      message: _canRotateKeys
                          ? ''
                          : 'Requires Admin or Security Officer role',
                      child: OutlinedButton.icon(
                        onPressed: _canRotateKeys
                            ? () => _confirmAndRotateKeys(tp)
                            : null,
                        icon: const Icon(Icons.vpn_key_outlined, size: 16),
                        label: const Text('Rotate RSA-2048 JWS & AES-256 Keys'),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
        // if (widget.api.isSupabase) ...[
        //   const SizedBox(height: 18),
        //   _buildWorkspaceSecurityPolicyCard(context, tokens),
        // ],
        const SizedBox(height: 14),
        SectionCard(
          icon: Icons.verified_user_rounded,
          title: 'RMC 5-2021 Annex B Immutable Audit Trail (SHA-256 Hash Chain)',
          subtitle:
              'Tamper-evident sequential activity log linking prevHash -> entryHash across all EIS & CAS actions.',
          // trailing: Row(
          //   mainAxisSize: MainAxisSize.min,
          //   children: [
          //     if (_audit != null)
          //       StatusBadge(
          //         label: _audit!.valid
          //             ? 'CHAIN VERIFIED (${_audit!.totalEntries})'
          //             : 'TAMPER DETECTED AT SEQ ${_audit!.brokenAtSeq}',
          //         color: _audit!.valid ? tokens.success : tokens.danger,
          //         icon: _audit!.valid ? Icons.verified_user : Icons.warning_amber,
          //       ),
          //     IconButton(
          //       tooltip: 'Refresh Audit Trail',
          //       onPressed: _loadAudit,
          //       icon: const Icon(Icons.refresh_rounded),
          //     ),
          //   ],
          // ),
          // Gene - Nov, 20, 2026: Use Wrap so status badge and refresh icon never overflow on narrow screens.
          trailing: Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_audit != null)
                StatusBadge(
                  label: _audit!.valid
                      ? 'CHAIN VERIFIED (${_audit!.totalEntries})'
                      : 'TAMPER DETECTED AT SEQ ${_audit!.brokenAtSeq}',
                  color: _audit!.valid ? tokens.success : tokens.danger,
                  icon: _audit!.valid ? Icons.verified_user : Icons.warning_amber,
                ),
              IconButton(
                tooltip: 'Refresh Audit Trail',
                onPressed: _loadAudit,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          // child: _loading || _audit == null
          //     ? const Center(child: CircularProgressIndicator())
          //     : Column(
          //         children: _audit!.entries.take(25).map((e) {
          //           final hashPreview = e.entryHash.length > 24
          //               ? '${e.entryHash.substring(0, 24)}...'
          //               : e.entryHash;
          //           return NeumorphicSurface(
          //             depth: NeumorphicDepth.subtle,
          //             borderRadius: 14,
          //             margin: const EdgeInsets.only(bottom: 10),
          //             padding: const EdgeInsets.all(14),
          //             child: Row(
          //               crossAxisAlignment: CrossAxisAlignment.start,
          //               children: [
          //                 /*
          //                 NeumorphicSurface(
          //                   depth: NeumorphicDepth.inset,
          //                   width: 32,
          //                   height: 32,
          //                   borderRadius: 10,
          //                   child: Center(
          //                     child: Text(
          //                       '${e.seq}',
          //                 */
          //                 // Gene - Dec, 25, 2026: scale sequence badge cleanly at 2.0x text scale with descriptive semantics
          //                 Semantics(
          //                   label: 'Audit sequence ${e.seq}',
          //                   excludeSemantics: true,
          //                   child: ConstrainedBox(
          //                     constraints: const BoxConstraints(
          //                       minWidth: 32,
          //                       minHeight: 32,
          //                     ),
          //                     child: NeumorphicSurface(
          //                       depth: NeumorphicDepth.inset,
          //                       borderRadius: 10,
          //                       padding: const EdgeInsets.symmetric(
          //                         horizontal: 8,
          //                         vertical: 6,
          //                       ),
          //                       child: Center(
          //                         child: Text(
          //                           '${e.seq}',
          //                           style: TextStyle(
          //                             fontSize: 11.5,
          //                             fontWeight: FontWeight.w700,
          //                             color: tokens.accentPrimary,
          //                             fontFeatures: const [
          //                               FontFeature.tabularFigures(),
          //                             ],
          //                           ),
          //                         ),
          //                       ),
          //                     ),
          //                   ),
          //                 ),
          //                 const SizedBox(width: 12),
          //                 Expanded(
          //                   child: Column(
          //                     crossAxisAlignment: CrossAxisAlignment.start,
          //                     children: [
          //                       Text(
          //                         '${e.action}  •  ${e.entityId}',
          //                         style: const TextStyle(
          //                           fontWeight: FontWeight.w700,
          //                           fontSize: 13,
          //                         ),
          //                       ),
          //                       const SizedBox(height: 3),
          //                       Text(
          //                         '${e.timestamp} | Actor: ${e.actor}\n${e.details}',
          //                         style: TextStyle(
          //                           fontSize: 11.5,
          //                           color: tokens.textSecondary,
          //                         ),
          //                       ),
          //                       const SizedBox(height: 6),
          //                       NeumorphicWell(
          //                         borderRadius: 8,
          //                         padding: const EdgeInsets.symmetric(
          //                           horizontal: 8,
          //                           vertical: 4,
          //                         ),
          //                         child: Text(
          //                           'SHA-256: $hashPreview',
          //                           style: const TextStyle(
          //                             fontFamily: 'monospace',
          //                             fontSize: 11,
          //                           ),
          //                         ),
          //                       ),
          //                     ],
          //                   ),
          //                 ),
          //               ],
          //             ),
          //           );
          //         }).toList(),
          //       ),
          // Gene - Dec, 25, 2026: add audit search, category chips, CSV export, and expandable prevHash -> entryHash rows
          child: _loading || _audit == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _auditSearchCtrl,
                      onChanged: (v) => setState(() => _auditSearchQuery = v),
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: 'Search audit trail',
                        hintText:
                            'Filter by actor, action, TIN, entity ID, or details',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: _auditSearchQuery.isNotEmpty
                            ? IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _auditSearchCtrl.clear();
                                  setState(() => _auditSearchQuery = '');
                                },
                                icon: const Icon(Icons.clear_rounded),
                              )
                            : null,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ...auditCategories.map(
                          (cat) => ChoiceChip(
                            label: Text(cat),
                            selected: _auditCategory == cat,
                            onSelected: (_) =>
                                setState(() => _auditCategory = cat),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: filteredAuditEntries.isEmpty
                              ? null
                              : () => _exportAuditCsv(filteredAuditEntries),
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: const Text('Export Audit CSV'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Showing ${displayedAuditEntries.length} of ${filteredAuditEntries.length} matching entries',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (displayedAuditEntries.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'No audit entries match the current filter.',
                          style: TextStyle(color: tokens.textSecondary),
                        ),
                      )
                    else
                      ...displayedAuditEntries.map((e) {
                        final hashPreview = e.entryHash.length > 24
                            ? '${e.entryHash.substring(0, 24)}...'
                            : e.entryHash;
                        return NeumorphicSurface(
                          depth: NeumorphicDepth.subtle,
                          borderRadius: 14,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: EdgeInsets.zero,
                          // Gene - Dec, 25, 2026: wrap ExpansionTile in transparent Material inside NeumorphicSurface
                          child: Material(
                            type: MaterialType.transparency,
                            borderRadius: BorderRadius.circular(14),
                            clipBehavior: Clip.antiAlias,
                            child: Theme(
                              data: Theme.of(context).copyWith(
                                dividerColor: Colors.transparent,
                              ),
                              child: ExpansionTile(
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 2,
                              ),
                              childrenPadding: const EdgeInsets.fromLTRB(
                                14,
                                0,
                                14,
                                14,
                              ),
                              leading: Semantics(
                                label: 'Audit sequence ${e.seq}',
                                excludeSemantics: true,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minWidth: 32,
                                    minHeight: 32,
                                  ),
                                  child: NeumorphicSurface(
                                    depth: NeumorphicDepth.inset,
                                    borderRadius: 10,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    child: Center(
                                      widthFactor: 1,
                                      heightFactor: 1,
                                      child: Text(
                                        '${e.seq}',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.accentPrimary,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              title: Text(
                                '${e.action}  •  ${e.entityId}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 2),
                                  Text(
                                    '${e.timestamp} | Actor: ${e.actor}\n${e.details}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  NeumorphicWell(
                                    borderRadius: 8,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      'SHA-256: $hashPreview',
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              children: [
                                NeumorphicWell(
                                  borderRadius: 10,
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Timestamp: ${e.timestamp}',
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11.5,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Entity ID: ${e.entityId}${e.taxpayerTin.isNotEmpty ? ' | TIN: ${e.taxpayerTin}' : ''}',
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11.5,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Cryptographic Chain Link (prevHash -> entryHash):',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      SelectableText(
                                        '${e.prevHash} -> ${e.entryHash}',
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              ),
                            ),
                          ),
                        );
                      }),
                  ],
                ),
        ),
        // Gene - Dec, 25, 2026: render BIR Accreditation Readiness and Workspace MFA Policy below Annex B Audit Trail
        const SizedBox(height: 14),
        _buildReadinessSection(context, tokens),
        // Gene - Dec, 30, 2026: render BIR CAS Annex A-F & eAFS Readiness package card
        const SizedBox(height: 14),
        _buildCasAnnexSection(context, tokens),
        if (widget.api.isSupabase) ...[
          const SizedBox(height: 14),
          _buildWorkspaceSecurityPolicyCard(context, tokens),
        ],
        // Gene - Dec, 5, 2026: place Permits, Key History, and Alerts below Annex B so CHAIN VERIFIED stays above the fold
        const SizedBox(height: 14),
        SectionCard(
          icon: Icons.badge_rounded,
          title: 'BIR Permits & RMC 110-2026 ESP Accreditation',
          subtitle:
              'Track PTI, CAS Acknowledgement Certificates, POS Permits to Use, RDO codes, and ESP middleware accreditation.',
          trailing: FilledButton.tonalIcon(
            onPressed: _canManagePermits ? () => _showPermitDialog() : null,
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Add Permit'),
          ),
          child: _permits.isEmpty
              ? const Text('No compliance permits recorded yet.')
              : Column(
                  children: _permits.map((p) {
                    final color = p.status == 'ACTIVE'
                        ? tokens.success
                        : p.status == 'EXPIRED'
                            ? tokens.danger
                            : tokens.warning;
                    return NeumorphicSurface(
                      depth: NeumorphicDepth.subtle,
                      borderRadius: 12,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${p.permitType}  -  ${p.permitNumber}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'RDO ${p.rdoCode} | ${p.officerName ?? 'Compliance Officer'} | ${p.notes}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              StatusBadge(label: p.status, color: color),
                              IconButton(
                                tooltip: 'Edit Permit',
                                onPressed: _canManagePermits
                                    ? () => _showPermitDialog(p)
                                    : null,
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        if (_keyHistory.isNotEmpty) ...[
          const SizedBox(height: 18),
          SectionCard(
            icon: Icons.history_rounded,
            title: 'Key Rotation History & Certificate Expiry',
            subtitle:
                'Versioned JWS signing key IDs, serial numbers, and certificate validity windows.',
            child: Column(
              children: _keyHistory.take(10).map((k) {
                final validUntil = (k.validUntil ?? '').length >= 10
                    ? k.validUntil!.substring(0, 10)
                    : 'N/A';
                return NeumorphicSurface(
                  depth: NeumorphicDepth.subtle,
                  borderRadius: 12,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'v${k.keyVersion}  |  ${k.keyId}',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                            ),
                          ),
                          Text(
                            'Cert: ${k.certSerial ?? 'BIR-PKI'} | Expires: $validUntil',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      StatusBadge(
                        label: k.status,
                        color: k.status == 'ACTIVE'
                            ? tokens.success
                            : tokens.textSecondary,
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
        if (_alerts.any((a) => !a.isResolved)) ...[
          const SizedBox(height: 18),
          SectionCard(
            icon: Icons.notifications_active_rounded,
            title: 'Open SLA & Validation Alerts',
            subtitle: 'Resolve alerts after fixing DLQ items or flushing queues.',
            child: Column(
              children: _alerts.where((a) => !a.isResolved).map((a) {
                return NeumorphicSurface(
                  depth: NeumorphicDepth.subtle,
                  borderRadius: 12,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '[${a.severity}] ${a.alertType}: ${a.message}',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                      TextButton(
                        onPressed: _canManagePermits
                            ? () async {
                                try {
                                  await widget.api.resolveAlert(a.id);
                                  await _loadAudit();
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('Failed to resolve alert: $e'),
                                      ),
                                    );
                                  }
                                }
                              }
                            : null,
                        child: const Text('Resolve'),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ],
    );
  }
}
