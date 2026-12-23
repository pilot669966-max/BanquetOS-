/// Статус права доступа к приложению (контракт M0).
enum EntitlementStatus { active, expired, none }

/// Подтверждённое сервером право доступа (тариф, срок, лимиты).
class Entitlement {
  const Entitlement({
    required this.active,
    this.plan,
    this.expiresAt,
    this.source,
    this.maxDevices = 0,
    this.aiLimit = 0,
    this.aiUsed = 0,
    this.aiPeriodStart,
    this.checkedAt,
    this.verifiedAt,
  });

  final bool active;

  /// Код тарифа: trial/start/chef/catering/unlimited (null при отсутствии права).
  final String? plan;

  /// Срок действия; null означает бессрочный доступ (unlimited).
  final DateTime? expiresAt;

  /// Источник права: trial/manual/license.
  final String? source;

  final int maxDevices;
  final int aiLimit;
  final int aiUsed;
  final DateTime? aiPeriodStart;

  /// Момент проверки на сервере (поле `checked_at` ответа).
  final DateTime? checkedAt;

  /// Локальный момент последнего успешного ответа сервера (для офлайн-кеша).
  final DateTime? verifiedAt;

  /// Статус с учётом срока действия на указанный момент.
  EntitlementStatus statusAt(DateTime now) {
    if (!active || (plan ?? '').isEmpty) return EntitlementStatus.none;
    final exp = expiresAt;
    if (exp != null && !exp.isAfter(now.toUtc())) {
      return EntitlementStatus.expired;
    }
    return EntitlementStatus.active;
  }

  /// Можно ли опираться на это право в офлайне: оно активно сейчас и
  /// подтверждено сервером не более [maxAge] назад.
  bool isUsableAt(
    DateTime now, {
    Duration maxAge = const Duration(days: 7),
    Duration clockTolerance = const Duration(minutes: 10),
  }) {
    if (statusAt(now) != EntitlementStatus.active) return false;
    final verified = verifiedAt ?? checkedAt;
    if (verified == null) return false;
    final nowUtc = now.toUtc();
    final verifiedUtc = verified.toUtc();
    if (verifiedUtc.isAfter(nowUtc.add(clockTolerance))) return false;
    if (nowUtc.difference(verifiedUtc) > maxAge) return false;
    return true;
  }

  Entitlement copyWith({DateTime? verifiedAt}) {
    return Entitlement(
      active: active,
      plan: plan,
      expiresAt: expiresAt,
      source: source,
      maxDevices: maxDevices,
      aiLimit: aiLimit,
      aiUsed: aiUsed,
      aiPeriodStart: aiPeriodStart,
      checkedAt: checkedAt,
      verifiedAt: verifiedAt ?? this.verifiedAt,
    );
  }

  factory Entitlement.fromJson(Map<String, dynamic> json) {
    final rawPlan = json['plan'];
    final plan = rawPlan is String && rawPlan.trim().isNotEmpty
        ? rawPlan.trim()
        : null;
    final rawSource = json['source'];
    return Entitlement(
      active: json['active'] == true && plan != null,
      plan: plan,
      expiresAt: _dateOrNull(json['expires_at'] ?? json['expiresAt']),
      source: rawSource is String && rawSource.trim().isNotEmpty
          ? rawSource.trim()
          : null,
      maxDevices: _intOr(json['max_devices'] ?? json['maxDevices'], 0),
      aiLimit: _intOr(json['ai_limit'] ?? json['aiLimit'], 0),
      aiUsed: _intOr(json['ai_used'] ?? json['aiUsed'], 0),
      aiPeriodStart: _dateOrNull(json['ai_period_start'] ?? json['aiPeriodStart']),
      checkedAt: _dateOrNull(json['checked_at'] ?? json['checkedAt']),
      verifiedAt: _dateOrNull(json['verified_at'] ?? json['verifiedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'active': active,
        'plan': plan,
        'expires_at': expiresAt?.toUtc().toIso8601String(),
        'source': source,
        'max_devices': maxDevices,
        'ai_limit': aiLimit,
        'ai_used': aiUsed,
        'ai_period_start': aiPeriodStart?.toUtc().toIso8601String(),
        'checked_at': checkedAt?.toUtc().toIso8601String(),
        'verified_at': verifiedAt?.toUtc().toIso8601String(),
      };

  /// Человекочитаемое название тарифа для UI.
  static String planTitle(String? plan) {
    switch (plan) {
      case 'trial':
        return 'Пробный доступ';
      case 'start':
        return 'Старт';
      case 'chef':
        return 'Шеф / Заведение';
      case 'catering':
        return 'Кейтеринг Про';
      case 'unlimited':
        return 'Unlimited';
      default:
        return 'Корпоративная лицензия';
    }
  }
}

/// Реактивное состояние права доступа для UI.
class EntitlementSnapshot {
  const EntitlementSnapshot({
    required this.status,
    this.entitlement,
    this.fromCache = false,
    this.errorCode,
    this.errorMessage,
  });

  const EntitlementSnapshot.none({this.errorCode, this.errorMessage})
      : status = EntitlementStatus.none,
        entitlement = null,
        fromCache = false;

  final EntitlementStatus status;

  /// Последнее известное право (может быть истёкшим/неактивным).
  final Entitlement? entitlement;

  /// Данные взяты из устройства, сервер ещё не подтвердил их в этой сессии.
  final bool fromCache;

  final String? errorCode;
  final String? errorMessage;

  bool get hasAccess => status == EntitlementStatus.active;

  EntitlementSnapshot copyWith({
    EntitlementStatus? status,
    Entitlement? entitlement,
    bool? fromCache,
    String? errorCode,
    String? errorMessage,
  }) {
    return EntitlementSnapshot(
      status: status ?? this.status,
      entitlement: entitlement ?? this.entitlement,
      fromCache: fromCache ?? this.fromCache,
      errorCode: errorCode ?? this.errorCode,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// Результат запроса подтверждения права или активации ключа.
class EntitlementResult {
  const EntitlementResult({
    required this.success,
    this.snapshot,
    this.errorCode,
    this.errorMessage,
    this.offlineFallback = false,
  });

  const EntitlementResult.ok(EntitlementSnapshot this.snapshot)
      : success = true,
        errorCode = null,
        errorMessage = null,
        offlineFallback = false;

  const EntitlementResult.fail(
    String message, {
    this.errorCode,
    this.snapshot,
    this.offlineFallback = false,
  })  : success = false,
        errorMessage = message;

  final bool success;
  final EntitlementSnapshot? snapshot;
  final String? errorCode;
  final String? errorMessage;

  /// Сервер недоступен, использован офлайн-кеш (если он валиден).
  final bool offlineFallback;
}

DateTime? _dateOrNull(Object? raw) {
  if (raw is String && raw.trim().isNotEmpty) {
    return DateTime.tryParse(raw.trim())?.toUtc();
  }
  if (raw is int) {
    return DateTime.fromMillisecondsSinceEpoch(
      raw > 100000000000 ? raw : raw * 1000,
      isUtc: true,
    );
  }
  return null;
}

int _intOr(Object? raw, int fallback) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim()) ?? fallback;
  return fallback;
}
