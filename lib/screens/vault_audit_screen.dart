// Gene - Nov, 20, 2026: Ported from eis_flutter screens.
// Gene - Nov, 20, 2026: Upgraded Vault & Annex B Audit Trail with Soft UI 2.0 sculpted cards and recessed key/hash wells.
// Gene - Dec, 5, 2026: add BIR permit/ESP accreditation tracker, SLA alerts, and key rotation history
import 'package:material_ui/material_ui.dart';
import '../models/ies_models.dart';
import '../models/middleware_models.dart';
// Gene - Dec, 23, 2026: import workspace roles for UI RBAC gating on Vault & Permits
import '../models/workspace_models.dart';
import '../services/ies_api_client.dart';
import '../theme/eis_neumorphic_theme.dart';
import '../widgets/neumorphic_widgets.dart';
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
  bool _loading = false;
  // Gene - Dec, 23, 2026: track latest audit fetch sequence and gate sensitive actions by role
  int _auditLoadSeq = 0;

  bool get _canRotateKeys =>
      !widget.api.isSupabase ||
      (widget.api.activeRole?.canRotateKeys ?? false);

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

  // Gene - Nov, 20, 2026: Reload Annex B audit trail when refreshNonce or API client changes.
  @override
  void didUpdateWidget(covariant VaultAuditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshNonce != widget.refreshNonce ||
        oldWidget.api != widget.api) {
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
      try {
        permits = await widget.api.fetchPermits();
        keys = await widget.api.fetchKeyHistory();
        alerts = await widget.api.fetchAlerts();
      } catch (_) {
        // Ignore on legacy REST servers without middleware endpoints.
      }
      if (mounted && reqSeq == _auditLoadSeq) {
        setState(() {
          _audit = res;
          _permits = permits;
          _keyHistory = keys;
          _alerts = alerts;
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
                    decoration: const InputDecoration(
                      labelText: 'Permit / Certificate Number',
                      border: OutlineInputBorder(),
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
              onPressed: () => Navigator.of(ctx).pop(true),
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
  @override
  Widget build(BuildContext context) {
    final tokens = EisNeumorphicTokens.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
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
                    OutlinedButton.icon(
                      onPressed: _canRotateKeys
                          ? () => _confirmAndRotateKeys(tp)
                          : null,
                      icon: const Icon(Icons.vpn_key_outlined, size: 16),
                      label: const Text('Rotate RSA-2048 JWS & AES-256 Keys'),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 18),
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
          child: _loading || _audit == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: _audit!.entries.take(25).map((e) {
                    final hashPreview = e.entryHash.length > 24
                        ? '${e.entryHash.substring(0, 24)}...'
                        : e.entryHash;
                    return NeumorphicSurface(
                      depth: NeumorphicDepth.subtle,
                      borderRadius: 14,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          NeumorphicSurface(
                            depth: NeumorphicDepth.inset,
                            width: 32,
                            height: 32,
                            borderRadius: 10,
                            child: Center(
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
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${e.action}  •  ${e.entityId}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${e.timestamp} | Actor: ${e.actor}\n${e.details}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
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
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        // Gene - Dec, 5, 2026: place Permits, Key History, and Alerts below Annex B so CHAIN VERIFIED stays above the fold
        const SizedBox(height: 18),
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
