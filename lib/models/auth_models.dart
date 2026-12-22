/// Состояние доступа к приложению (гейтинг в AuthGate).
///
/// Приоритет: сессия > триал > заблокировано.
enum AuthAccessState {
  /// Активный 14-дневный пробный период (доступа к приложению достаточно).
  trialActive,

  /// Пробный период закончен, входа нет — нужен вход по email и паролю.
  trialExpired,

  /// Выполнен вход (полный доступ).
  authenticated,

  /// Нет ни триала (ещё не начат / данные повреждены), ни входа.
  unauthenticated,
}

/// Текущий статус авторизации для реактивного UI.
class AuthStatus {
  const AuthStatus({
    required this.state,
    this.trialDaysLeft = 0,
    this.userEmail,
    this.isOffline = false,
    this.clockTampered = false,
  });

  final AuthAccessState state;

  /// Остаток дней триала (0, если триал не активен/закончился).
  final int trialDaysLeft;

  /// Email текущего аккаунта.
  final String? userEmail;

  /// Сессия восстановлена из хранилища и ещё не подтверждена онлайн
  /// (или refresh не удался) — признак офлайн-входа.
  final bool isOffline;

  /// Обнаружен перевод системных часов назад более чем на 10 минут.
  final bool clockTampered;

  AuthStatus copyWith({
    AuthAccessState? state,
    int? trialDaysLeft,
    String? userEmail,
    bool? isOffline,
    bool? clockTampered,
  }) {
    return AuthStatus(
      state: state ?? this.state,
      trialDaysLeft: trialDaysLeft ?? this.trialDaysLeft,
      userEmail: userEmail ?? this.userEmail,
      isOffline: isOffline ?? this.isOffline,
      clockTampered: clockTampered ?? this.clockTampered,
    );
  }
}

/// Результат операции авторизации для показа в UI.
class AuthResult {
  const AuthResult({
    required this.success,
    this.errorMessage,
    this.errorCode,
    this.emailConfirmationRequired = false,
  });

  const AuthResult.ok([
    String? message,
    this.emailConfirmationRequired = false,
  ])  : success = true,
        errorMessage = message,
        errorCode = null;

  const AuthResult.fail(String message, {this.errorCode})
      : success = false,
        errorMessage = message,
        emailConfirmationRequired = false;

  final bool success;

  /// При ошибке — текст ошибки; при успехе — необязательная заметка
  /// (например «(офлайн)»).
  final String? errorMessage;

  /// Машиночитаемый код ошибки (например, DEVICE_LIMIT_EXCEEDED).
  final String? errorCode;

  /// Регистрация прошла без сессии: нужно подтвердить email по ссылке.
  final bool emailConfirmationRequired;
}

/// Информация о подписке аккаунта.
class SubscriptionInfo {
  const SubscriptionInfo({this.plan, this.status, this.expiresAt});

  final String? plan;
  final String? status;
  final DateTime? expiresAt;

  /// Подписка активна: статус active/paid или срок ещё не истёк.
  bool get isActive {
    final s = (status ?? '').trim().toLowerCase();
    if (s == 'active' || s == 'paid') return true;
    final exp = expiresAt;
    return exp != null && exp.isAfter(DateTime.now());
  }

  factory SubscriptionInfo.fromJson(Map<String, dynamic> json) {
    final rawExpires = json['expiresAt'] ?? json['expires_at'];
    DateTime? expiresAt;
    if (rawExpires is String && rawExpires.trim().isNotEmpty) {
      expiresAt = DateTime.tryParse(rawExpires.trim());
    } else if (rawExpires is int) {
      expiresAt = DateTime.fromMillisecondsSinceEpoch(
        rawExpires > 100000000000 ? rawExpires : rawExpires * 1000,
      );
    }
    return SubscriptionInfo(
      plan: json['plan'] as String?,
      status: json['status'] as String?,
      expiresAt: expiresAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'plan': plan,
        'status': status,
        'expiresAt': expiresAt?.toIso8601String(),
      };
}