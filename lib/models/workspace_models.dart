// Gene - Nov, 24, 2026: Workspace RBAC roles, memberships, and session state models for Supabase mode.

enum EisUserRole {
  admin('admin', 'Admin'),
  accountant('accountant', 'Accountant'),
  cashier('cashier', 'Cashier / POS'),
  auditor('auditor', 'Auditor'),
  securityOfficer('security_officer', 'Security Officer');

  final String apiValue;
  final String label;

  const EisUserRole(this.apiValue, this.label);

  static EisUserRole fromString(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final role in EisUserRole.values) {
      if (role.apiValue == normalized) return role;
    }
    return EisUserRole.auditor;
  }

  bool get canIssueInvoice =>
      this == admin || this == accountant || this == cashier;

  bool get canManageTaxpayers => this == admin || this == accountant;

  bool get canSyncConnectors => this == admin || this == accountant;

  bool get canManageRetryQueue => this == admin || this == accountant;

  bool get canIssueCreditMemo => this == admin || this == accountant;

  bool get canExportReports =>
      this == admin || this == accountant || this == auditor;

  bool get canRotateKeys => this == admin || this == securityOfficer;

  bool get canManageGateway => this == admin || this == securityOfficer;

  bool get canManageMembers => this == admin;
}

/*
class WorkspaceMembershipModel {
  final String workspaceId;
  final String workspaceCode;
  final String workspaceName;
  final EisUserRole role;
  final String email;

  const WorkspaceMembershipModel({
    required this.workspaceId,
    required this.workspaceCode,
    required this.workspaceName,
    required this.role,
    required this.email,
  });

  factory WorkspaceMembershipModel.fromJson(Map<String, dynamic> json) {
    return WorkspaceMembershipModel(
      workspaceId: json['workspaceId']?.toString() ?? '',
      workspaceCode: json['workspaceCode']?.toString() ?? '',
      workspaceName: json['workspaceName']?.toString() ?? '',
      role: EisUserRole.fromString(json['role']?.toString()),
      email: json['email']?.toString() ?? '',
    );
  }
}
*/
// Gene - Dec, 25, 2026: carry workspace requireMfa policy flag on membership model
class WorkspaceMembershipModel {
  final String workspaceId;
  final String workspaceCode;
  final String workspaceName;
  final EisUserRole role;
  final String email;
  final bool requireMfa;

  const WorkspaceMembershipModel({
    required this.workspaceId,
    required this.workspaceCode,
    required this.workspaceName,
    required this.role,
    required this.email,
    this.requireMfa = false,
  });

  factory WorkspaceMembershipModel.fromJson(Map<String, dynamic> json) {
    return WorkspaceMembershipModel(
      workspaceId: json['workspaceId']?.toString() ?? '',
      workspaceCode: json['workspaceCode']?.toString() ?? '',
      workspaceName: json['workspaceName']?.toString() ?? '',
      role: EisUserRole.fromString(json['role']?.toString()),
      email: json['email']?.toString() ?? '',
      requireMfa: json['requireMfa'] == true,
    );
  }
}

class WorkspaceMemberRecord {
  final String id;
  final String userId;
  final String email;
  final EisUserRole role;
  final String createdAt;
  // Gene - Dec, 25, 2026: carry pending invite metadata returned by consent-based workspace invites
  final bool invited;
  final String? inviteToken;

  const WorkspaceMemberRecord({
    required this.id,
    required this.userId,
    required this.email,
    required this.role,
    required this.createdAt,
    this.invited = false,
    this.inviteToken,
  });

  factory WorkspaceMemberRecord.fromJson(Map<String, dynamic> json) {
    return WorkspaceMemberRecord(
      id: json['id']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      role: EisUserRole.fromString(json['role']?.toString()),
      createdAt: json['createdAt']?.toString() ?? '',
      invited: json['invited'] == true,
      inviteToken: json['inviteToken']?.toString(),
    );
  }
}

// Gene - Dec, 5, 2026: add TOTP MFA factor DTOs and assurance level fields on EisAuthSessionState
class MfaFactorInfo {
  final String id;
  final String friendlyName;
  final String factorType;
  final String status;
  final String createdAt;

  const MfaFactorInfo({
    required this.id,
    required this.friendlyName,
    required this.factorType,
    required this.status,
    required this.createdAt,
  });
}

class MfaEnrollmentResult {
  final String factorId;
  final String secret;
  final String uri;
  final String qrCodeSvg;
  final String friendlyName;

  const MfaEnrollmentResult({
    required this.factorId,
    required this.secret,
    required this.uri,
    required this.qrCodeSvg,
    required this.friendlyName,
  });
}

/*
class EisAuthSessionState {
  final bool isAuthenticated;
  final String? userId;
  final String? email;
  final List<WorkspaceMembershipModel> workspaces;
  final WorkspaceMembershipModel? activeWorkspace;

  const EisAuthSessionState({
    required this.isAuthenticated,
    this.userId,
    this.email,
    this.workspaces = const [],
    this.activeWorkspace,
  });

  const EisAuthSessionState.unauthenticated()
      : isAuthenticated = false,
        userId = null,
        email = null,
        workspaces = const [],
        activeWorkspace = null;

  EisUserRole? get activeRole => activeWorkspace?.role;
}
*/
class EisAuthSessionState {
  final bool isAuthenticated;
  final String? userId;
  final String? email;
  final List<WorkspaceMembershipModel> workspaces;
  final WorkspaceMembershipModel? activeWorkspace;
  final bool mfaRequired;
  final String currentAal;
  final String nextAal;
  final List<MfaFactorInfo> mfaFactors;
  // Gene - Dec, 25, 2026: track active email password recovery session so UI shows Set New Password form
  final bool passwordRecoveryPending;

  const EisAuthSessionState({
    required this.isAuthenticated,
    this.userId,
    this.email,
    this.workspaces = const [],
    this.activeWorkspace,
    this.mfaRequired = false,
    this.currentAal = 'aal1',
    this.nextAal = 'aal1',
    this.mfaFactors = const [],
    this.passwordRecoveryPending = false,
  });

  const EisAuthSessionState.unauthenticated()
      : isAuthenticated = false,
        userId = null,
        email = null,
        workspaces = const [],
        activeWorkspace = null,
        mfaRequired = false,
        currentAal = 'aal1',
        nextAal = 'aal1',
        mfaFactors = const [],
        passwordRecoveryPending = false;

  EisUserRole? get activeRole => activeWorkspace?.role;

  bool get hasVerifiedMfa =>
      mfaFactors.any((f) => f.status == 'verified');

  MfaFactorInfo? get primaryTotpFactor => mfaFactors
      .where((f) => f.factorType == 'totp' && f.status == 'verified')
      .firstOrNull;
}
