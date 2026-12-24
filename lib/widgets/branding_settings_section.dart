import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/app_settings.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';

/// Секция настроек «Данные компании»: брендирование документов.
/// Логотип хранится в base64 с ограничением размера [kCompanyLogoMaxBytes].
class BrandingSettingsSection extends StatefulWidget {
  const BrandingSettingsSection({super.key});

  @override
  State<BrandingSettingsSection> createState() =>
      _BrandingSettingsSectionState();
}

class _BrandingSettingsSectionState extends State<BrandingSettingsSection> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;

  String? _logoBase64;
  Uint8List? _logoBytes;
  bool _saving = false;
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    unawaited(RoleService.instance.init());
    final settings = DatabaseService.instance.getSettings();
    _nameCtrl = TextEditingController(text: settings.companyName);
    _addressCtrl = TextEditingController(text: settings.companyAddress);
    _phoneCtrl = TextEditingController(text: settings.companyPhone);
    _emailCtrl = TextEditingController(text: settings.companyEmail);
    _logoBase64 = settings.companyLogoBase64;
    _logoBytes = _decodeLogo(_logoBase64);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addressCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  static Uint8List? _decodeLogo(String? raw) {
    final sanitized = AppSettings.sanitizeCompanyLogo(raw);
    if (sanitized == null) return null;
    try {
      return base64Decode(sanitized);
    } catch (_) {
      return null;
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  bool get _canEdit => RoleService.instance.canEditSettings;

  /// Показывает предупреждение, если у текущей роли нет права на настройки.
  bool _ensureCanEdit() {
    if (_canEdit) return true;
    _showSnack('Недостаточно прав для изменения данных компании');
    return false;
  }

  Future<void> _pickLogo() async {
    if (!_ensureCanEdit()) return;
    if (_picking || _saving) return;
    setState(() => _picking = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 75,
      );
      // Пользователь отменил выбор — оставляем текущий логотип.
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        _showSnack('Файл изображения пуст');
        return;
      }
      if (bytes.length > kCompanyLogoMaxBytes) {
        _showSnack(
          'Логотип больше ${kCompanyLogoMaxBytes ~/ 1024} КБ. '
          'Выберите изображение меньшего размера.',
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _logoBase64 = base64Encode(bytes);
        _logoBytes = bytes;
      });
    } catch (_) {
      _showSnack('Не удалось загрузить логотип');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _clearLogo() {
    if (!_ensureCanEdit()) return;
    if (_saving) return;
    setState(() {
      _logoBase64 = null;
      _logoBytes = null;
    });
  }

  Future<void> _save() async {
    if (!_ensureCanEdit()) return;
    if (_saving) return;
    final email = _emailCtrl.text.trim();
    if (email.isNotEmpty &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      _showSnack('Проверьте корректность email');
      return;
    }
    setState(() => _saving = true);
    try {
      final db = DatabaseService.instance;
      final settings = db.getSettings()
        ..companyName = _nameCtrl.text.trim()
        ..companyAddress = _addressCtrl.text.trim()
        ..companyPhone = _phoneCtrl.text.trim()
        ..companyEmail = email
        ..companyLogoBase64 =
            AppSettings.sanitizeCompanyLogo(_logoBase64);
      await db.saveSettings(settings);
      _showSnack('Данные компании сохранены');
    } catch (_) {
      _showSnack('Не удалось сохранить данные компании');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: RoleService.instance,
      builder: (context, _) => _buildSection(context),
    );
  }

  Widget _buildSection(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final canEdit = RoleService.instance.canEditSettings;
    final hintStyle = theme.textTheme.bodySmall!.copyWith(
      fontSize: 12.5,
      color: c.textSecondary,
    );
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Данные компании',
            style: theme.textTheme.titleSmall!
                .copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            'Используются в шапках печатных документов и отчётов.',
            style: hintStyle,
          ),
          if (!canEdit) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.accentWarm.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: c.accentWarm.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(LucideIcons.lock, size: 18, color: c.accentWarm),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Недостаточно прав для изменения данных компании. '
                      'Доступен только просмотр.',
                      style: theme.textTheme.bodySmall!.copyWith(
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          TextFormField(
            controller: _nameCtrl,
            enabled: canEdit,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Название компании',
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _addressCtrl,
            enabled: canEdit,
            textCapitalization: TextCapitalization.sentences,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Адрес',
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _phoneCtrl,
            enabled: canEdit,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: 'Телефон',
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _emailCtrl,
            enabled: canEdit,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Email',
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Логотип компании',
            style: theme.textTheme.bodySmall!.copyWith(
              fontSize: 12.5,
              color: c.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: c.background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: c.cardBorder),
            ),
            child: _logoBytes == null
                ? Row(
                    children: [
                      Icon(LucideIcons.image, size: 20, color: c.textSecondary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('Логотип не выбран', style: hintStyle),
                      ),
                    ],
                  )
                : Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        _logoBytes!,
                        height: 120,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LucideIcons.image,
                              size: 20,
                              color: c.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Не удалось показать логотип',
                              style: hintStyle,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          Text(
            'PNG или JPG до ${kCompanyLogoMaxBytes ~/ 1024} КБ. '
            'Изображение автоматически уменьшается до 512 px.',
            style: hintStyle,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: !canEdit || _picking || _saving ? null : _pickLogo,
                icon: _picking
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(LucideIcons.upload, size: 18),
                label: Text(
                  _logoBytes == null ? 'Выбрать логотип' : 'Заменить логотип',
                ),
              ),
              if (_logoBytes != null)
                TextButton.icon(
                  onPressed: !canEdit || _saving ? null : _clearLogo,
                  style: TextButton.styleFrom(foregroundColor: c.danger),
                  icon: const Icon(LucideIcons.trash2, size: 18),
                  label: const Text('Очистить'),
                ),
            ],
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: !canEdit || _saving ? null : _save,
            icon: const Icon(LucideIcons.save, size: 18),
            label: Text(
              _saving ? 'Сохранение…' : 'Сохранить данные компании',
            ),
          ),
        ],
      ),
    );
  }
}
