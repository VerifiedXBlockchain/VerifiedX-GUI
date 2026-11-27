enum AccountNoticeLevel { high, medium, low }

enum AccountNoticeStatus { active, migrated }

/// What the account notices API says about one address: it should be moved
/// to a new one ([AccountNoticeStatus.active]), or it already has been and
/// is retired ([AccountNoticeStatus.migrated]).
class AccountNotice {
  final String address;
  final AccountNoticeLevel level;
  final AccountNoticeStatus status;

  const AccountNotice({
    required this.address,
    required this.level,
    required this.status,
  });

  bool get isActive => status == AccountNoticeStatus.active;
  bool get isMigrated => status == AccountNoticeStatus.migrated;

  /// Parses one entry of the API's `results` map. Returns null for a null
  /// entry and for a level or status this build does not know, so a newer
  /// server value never turns into a notice the wallet can't explain.
  static AccountNotice? fromJson(String address, dynamic json) {
    if (json is! Map) {
      return null;
    }
    final level = _levelFromName(json['level']);
    final status = _statusFromName(json['status']);
    if (level == null || status == null) {
      return null;
    }
    return AccountNotice(address: address, level: level, status: status);
  }

  static AccountNoticeLevel? _levelFromName(dynamic name) {
    for (final level in AccountNoticeLevel.values) {
      if (level.name == name) return level;
    }
    return null;
  }

  static AccountNoticeStatus? _statusFromName(dynamic name) {
    for (final status in AccountNoticeStatus.values) {
      if (status.name == name) return status;
    }
    return null;
  }

  /// Whether this notice is shown on this platform: web shows every level,
  /// desktop shows high and medium only.
  bool isShownOn({required bool isWeb}) {
    if (isWeb) return true;
    return level != AccountNoticeLevel.low;
  }

  @override
  bool operator ==(Object other) =>
      other is AccountNotice &&
      other.address == address &&
      other.level == level &&
      other.status == status;

  @override
  int get hashCode => Object.hash(address, level, status);

  @override
  String toString() => 'AccountNotice($address, ${level.name}, ${status.name})';
}
