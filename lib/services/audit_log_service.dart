import 'package:flutter/foundation.dart';

import '../data/database_service.dart';
import '../models/audit_log_entry.dart';
import '../models/team_member.dart';
import 'role_service.dart';

/// Сервис локального журнала критических действий.
///
/// Журнал хранится в Hive-box `audit_log` и намеренно не попадает в экспорт,
/// бэкап и синхронизацию, чтобы не раздувать payload (лимит ~2 МБ).
/// Количество записей жёстко ограничено [maxEntries]: самые старые записи
/// удаляются при переполнении. Ошибки логирования никогда не прерывают
/// основную операцию сохранения/удаления.
class AuditLogService extends ChangeNotifier {
  AuditLogService._();

  static final AuditLogService instance = AuditLogService._();

  /// Максимальное число хранимых записей журнала (включая tombstone-ы).
  static const int maxEntries = 300;

  /// Пишет запись от имени текущего участника команды.
  ///
  /// Безопасен: любые ошибки (БД не инициализирована, повреждённые данные)
  /// проглатываются и не влияют на вызвавшую операцию.
  Future<void> log({
    required AuditActionType type,
    required String description,
    Map<String, String>? metadata,
    TeamMember? actor,
    DateTime? date,
  }) async {
    try {
      final effectiveActor = actor ?? _currentActor();
      final entry = AuditLogEntry(
        type: type,
        date: date ?? DateTime.now().toUtc(),
        actorId: effectiveActor?.id,
        actorName: effectiveActor?.name,
        actorRole: effectiveActor?.role ?? TeamRole.owner,
        description: description,
        metadata: metadata,
      );
      await DatabaseService.instance.appendAuditLogEntry(
        entry,
        maxEntries: maxEntries,
      );
      notifyListeners();
    } catch (_) {
      // Журнал аудита вспомогательный: ошибки логирования не ломают операции.
    }
  }

  TeamMember? _currentActor() {
    try {
      return RoleService.instance.currentMember;
    } catch (_) {
      return null;
    }
  }

  /// Живые (не удалённые) записи журнала, новые сверху.
  Future<List<AuditLogEntry>> entries() async {
    try {
      final all = DatabaseService.instance.loadAuditLogEntries();
      return all.where((entry) => !entry.isDeleted).toList(growable: false);
    } catch (_) {
      return const <AuditLogEntry>[];
    }
  }

  /// Мягко удаляет запись (tombstone). Используется для ручной очистки.
  Future<void> deleteEntry(String id) async {
    try {
      await DatabaseService.instance.tombstoneAuditLogEntry(id);
      notifyListeners();
    } catch (_) {
      // Игнорируем ошибки вспомогательного журнала.
    }
  }

  /// Полностью очищает журнал (например, при удалении аккаунта).
  Future<void> clear() async {
    try {
      await DatabaseService.instance.clearAuditLog();
      notifyListeners();
    } catch (_) {
      // Игнорируем ошибки вспомогательного журнала.
    }
  }
}
