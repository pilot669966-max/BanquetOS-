import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database_service.dart';
import '../../models/product.dart';
import '../../models/recipe.dart';
import '../../models/scan_batch.dart';
import '../../models/scan_results.dart';
import '../../services/batch_scan_retry.dart';
import '../../services/gemini_service.dart';
import '../../services/ingredient_mapper.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import '../../utils/image_pick.dart';
import '../../utils/product_purchase_flags.dart';
import '../../widgets/banquet_pattern_background.dart';
import '../../widgets/product_picker.dart';
import '../../widgets/scan_batch_failures_card.dart';
import '../../widgets/scan_loading.dart';

/// Сканер рецептов (Этап 5): фото/скриншот рецепта -> Gemini ->
/// предпросмотр ТТК -> сохранение. Отсутствующие продукты создаются
/// автоматически со статусом «Не указана цена» (0.00 BYN).
class RecipeScanScreen extends StatefulWidget {
  const RecipeScanScreen({super.key});

  @override
  State<RecipeScanScreen> createState() => _RecipeScanScreenState();
}

class _RecipeScanScreenState extends State<RecipeScanScreen> {
  bool _loading = false;
  bool _saving = false;
  bool _picking = false;
  bool _batchMode = false;
  int _batchCurrent = 0;
  int _batchTotal = 0;
  bool _cancelRequested = false;
  List<ScanBatchFailure> _failures = [];

  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _yieldCtrl = TextEditingController();
  final TextEditingController _descriptionCtrl = TextEditingController();
  String _category = kDefaultRecipeCategory;
  final List<_IngredientDraft> _ingredients = [];

  @override
  void dispose() {
    _cancelRequested = true;
    _nameCtrl.dispose();
    _yieldCtrl.dispose();
    _descriptionCtrl.dispose();
    for (final draft in _ingredients) {
      draft.dispose();
    }
    super.dispose();
  }

  Future<void> _pickAndScan(ImageSource source) async {
    // Guard до открытия пикера: повторный тап не запускает второй выбор фото.
    if (_loading || _saving || _picking) return;
    _picking = true;
    try {
      final image = await pickScanImage(context, source);
      if (image == null || !mounted) return;
      await _scanSingleFile(image);
    } finally {
      _picking = false;
    }
  }

  /// Выбор из галереи: 1 фото — обычный предпросмотр, 2+ — пакетный сценарий.
  Future<void> _pickFromGallery() async {
    if (_loading || _saving || _picking) return;
    _picking = true;
    try {
      final images = await pickScanImages(context, limit: 10);
      if (!mounted || images.isEmpty) return;
      if (images.length == 1) {
        await _scanSingleFile(images.first.file);
        return;
      }
      await _scanRecipeBatch([
        for (final image in images) _BatchEntry(image),
      ]);
    } finally {
      _picking = false;
    }
  }

  Future<void> _scanSingleFile(File image) async {
    setState(() {
      _batchMode = false;
      _loading = true;
      _failures = [];
    });
    String? error;
    String? notice;
    try {
      final scanned = await GeminiService.instance.scanRecipe(image);
      if (!mounted) return;
      _fillFrom(scanned);
      notice = await _applyNormalization(scanned);
    } on GeminiException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Не удалось распознать рецепт. Попробуйте другое фото.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    if (!mounted) return;
    final message = error ?? notice;
    if (message != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _requestCancel() {
    if (!_batchMode) return;
    _cancelRequested = true;
  }

  Future<void> _retryFailed() async {
    if (_loading || _saving || _picking || _failures.isEmpty) return;
    final entries = [
      for (final failure in _failures)
        _BatchEntry(failure.image, previousReason: failure.reason),
    ];
    await _scanRecipeBatch(entries);
  }

  void _dismissFailures() {
    if (_failures.isEmpty) return;
    setState(() => _failures = []);
  }

  /// Пакетное распознавание: каждый файл — отдельный рецепт без слияния
  /// и без ручного предпросмотра. Сбой одного фото не прерывает цикл.
  Future<void> _scanRecipeBatch(List<_BatchEntry> entries) async {
    if (!mounted || entries.isEmpty) return;
    final total = entries.length;
    var added = 0;
    var skipped = 0;
    var cancelled = false;
    final failed = <ScanBatchFailure>[];
    _cancelRequested = false;
    setState(() {
      _batchMode = true;
      _loading = true;
      _batchTotal = total;
      _batchCurrent = 0;
      _failures = [];
    });

    void retainUnprocessed(int start) {
      for (var j = start; j < entries.length; j++) {
        final previous = entries[j].previousReason;
        if (previous != null) {
          failed.add(ScanBatchFailure(
            image: entries[j].image,
            reason: previous,
          ));
        }
      }
    }

    try {
      for (var i = 0; i < total; i++) {
        if (!mounted) return;
        if (_cancelRequested) {
          cancelled = true;
          retainUnprocessed(i);
          break;
        }
        setState(() => _batchCurrent = i + 1);
        final entry = entries[i];
        final ScannedRecipe scanned;
        try {
          scanned = await scanFileWithRetry(
            () => GeminiService.instance.scanRecipe(entry.image.file),
            isCancelled: () => _cancelRequested || !mounted,
          );
        } on GeminiException catch (e) {
          if (!mounted) return;
          if (_cancelRequested) {
            cancelled = true;
            retainUnprocessed(i);
            break;
          }
          failed.add(ScanBatchFailure(image: entry.image, reason: e.message));
          continue;
        } catch (e) {
          debugPrint('Recipe batch scan failed: $e');
          if (!mounted) return;
          if (_cancelRequested) {
            cancelled = true;
            retainUnprocessed(i);
            break;
          }
          failed.add(ScanBatchFailure(
            image: entry.image,
            reason: 'Не удалось распознать рецепт. Попробуйте другое фото.',
          ));
          continue;
        }
        if (!mounted) return;
        _fillFrom(scanned);
        await _applyNormalization(scanned);
        if (!mounted) return;
        final name = _nameCtrl.text.trim();
        final valid = _ingredients
            .where((d) => d.nameCtrl.text.trim().isNotEmpty)
            .toList();
        if (name.isEmpty || valid.isEmpty) {
          failed.add(ScanBatchFailure(
            image: entry.image,
            reason: 'Не удалось распознать название или ингредиенты. '
                'Попробуйте другое фото.',
          ));
          continue;
        }
        try {
          await _persistRecipe();
          added++;
        } on _DuplicateRecipeException {
          // Дубль по содержимому (повтор фото/повторный запуск) не пишем и не
          // считаем ошибкой — иначе повтор создаёт копии рецептов.
          skipped++;
        } catch (e) {
          debugPrint('Recipe batch save failed: $e');
          if (!mounted) return;
          failed.add(ScanBatchFailure(
            image: entry.image,
            reason: 'Не удалось сохранить рецепт.',
          ));
        }
      }
    } finally {
      if (mounted) {
        _resetForm();
        setState(() {
          _loading = false;
          _batchMode = false;
          _batchCurrent = 0;
          _batchTotal = 0;
          _cancelRequested = false;
          _failures = failed;
        });
      }
    }
    if (!mounted) return;
    final String dupNote = skipped > 0 ? ' · дублей пропущено: $skipped' : '';
    final String message;
    if (cancelled) {
      message = 'Добавлено рецептов: $added, отменено$dupNote';
    } else if (failed.isNotEmpty) {
      message = 'Добавлено рецептов: $added из $total · ошибок: ${failed.length}$dupNote';
    } else {
      message = 'Добавлено рецептов: $added из $total$dupNote';
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _resetForm() {
    _nameCtrl.clear();
    _yieldCtrl.clear();
    _descriptionCtrl.clear();
    _category = kDefaultRecipeCategory;
    for (final draft in _ingredients) {
      draft.dispose();
    }
    _ingredients.clear();
  }

  /// Нормализация распознанных ингредиентов через воркер и маппинг на базу.
  /// При сбое сети/воркера остаются сырые названия (fallback) и возвращается
  /// предупреждение для показа пользователю.
  Future<String?> _applyNormalization(ScannedRecipe scanned) async {
    if (scanned.ingredients.isEmpty) return null;
    // Фиксируем пары «вход -> draft» до await, а не индексы текущего списка.
    final paired = <(_IngredientDraft, NormalizationInput)>[];
    final count = scanned.ingredients.length < _ingredients.length
        ? scanned.ingredients.length
        : _ingredients.length;
    for (var i = 0; i < count; i++) {
      final ing = scanned.ingredients[i];
      paired.add((
        _ingredients[i],
        NormalizationInput(
          rawName: ing.name,
          amount: ing.nettoGrams,
          unit: 'г',
        ),
      ));
    }
    if (paired.isEmpty) return null;
    try {
      final result = await GeminiService.instance.normalizeIngredients(
        [for (final entry in paired) entry.$2],
        steps: scanned.description,
      );
      if (!mounted) return null;
      final mapper = IngredientMapper.instance;
      final updates =
          <(_IngredientDraft, NormalizedIngredient, IngredientMapping)>[];
      final limit = result.ingredients.length < paired.length
          ? result.ingredients.length
          : paired.length;
      for (var i = 0; i < limit; i++) {
        final draft = paired[i].$1;
        if (!_isDraftActive(draft)) continue;
        final norm = result.ingredients[i];
        final mapping = await mapper.map(norm);
        if (!mounted) return null;
        updates.add((draft, norm, mapping));
      }
      var changed = false;
      for (final (draft, norm, mapping) in updates) {
        if (!_isDraftActive(draft)) continue;
        draft.rawName = norm.rawName;
        draft.mappedProduct = mapping.product;
        draft.needsClarification = mapping.needsClarification;
        draft.candidates = mapping.candidates.isNotEmpty
            ? mapping.candidates.map((p) => p.name).toList()
            : norm.candidates;
        changed = true;
      }
      if (changed && mounted) setState(() {});
      return null;
    } catch (e) {
      debugPrint('Recipe normalization failed: $e');
      // Нормализация недоступна — сопоставляем сырые названия локально.
      await _applyLocalFuzzy();
      return 'Не удалось уточнить ингредиенты — используются исходные названия';
    }
  }

  /// Локальное нечёткое сопоставление сырых названий с базой продуктов
  /// (fallback, если воркер нормализации недоступен).
  Future<void> _applyLocalFuzzy() async {
    final mapper = IngredientMapper.instance;
    final updates = <(_IngredientDraft, IngredientMapping)>[];
    for (final draft in _ingredients) {
      if (!_isDraftActive(draft)) continue;
      final mapping = await mapper.map(NormalizedIngredient(
        rawName: draft.nameCtrl.text.trim(),
      ));
      if (!mounted) return;
      updates.add((draft, mapping));
    }
    var changed = false;
    for (final (draft, mapping) in updates) {
      if (!_isDraftActive(draft)) continue;
      draft.mappedProduct = mapping.product;
      draft.needsClarification = mapping.needsClarification;
      draft.candidates = mapping.candidates.map((p) => p.name).toList();
      changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  bool _isDraftActive(_IngredientDraft draft) =>
      mounted && !draft.manuallyEdited && _ingredients.contains(draft);

  void _fillFrom(ScannedRecipe scanned) {
    _nameCtrl.text = scanned.name;
    final categories = DatabaseService.instance.getSettings().recipeCategories;
    _category = categories.contains(scanned.category)
        ? scanned.category
        : (categories.isNotEmpty ? categories.first : kDefaultRecipeCategory);
    final yieldGrams = scanned.yieldGrams > 0
        ? scanned.yieldGrams
        : scanned.ingredients.fold<double>(0, (sum, i) => sum + i.nettoGrams);
    _yieldCtrl.text = yieldGrams > 0 ? AppFormats.number(yieldGrams) : '';
    _descriptionCtrl.text = scanned.description;
    for (final draft in _ingredients) {
      draft.dispose();
    }
    _ingredients.clear();
    for (final ing in scanned.ingredients) {
      _ingredients.add(_IngredientDraft(
        nameCtrl: TextEditingController(text: ing.name),
        gramsCtrl: TextEditingController(
          text: ing.nettoGrams > 0 ? AppFormats.number(ing.nettoGrams) : '',
        ),
      ));
    }
  }

  void _addIngredient() {
    setState(() {
      _ingredients.add(_IngredientDraft(
        nameCtrl: TextEditingController(),
        gramsCtrl: TextEditingController(),
      ));
    });
  }

  void _removeIngredient(int index) {
    final draft = _ingredients.removeAt(index);
    draft.dispose();
    setState(() {});
  }

  /// Продукт для ингредиента: нормализованный маппинг или поиск по названию.
  Product? _resolvedProduct(_IngredientDraft draft) {
    if (draft.mappedProduct != null) return draft.mappedProduct;
    return DatabaseService.instance.findProductByName(draft.nameCtrl.text);
  }

  /// Себестоимость 1 порции по текущим (возможно, отредактированным) данным.
  double get _cost {
    var cost = 0.0;
    for (final draft in _ingredients) {
      final product = _resolvedProduct(draft);
      final grams = parseDecimal(draft.gramsCtrl.text) ?? 0;
      if (product != null && grams > 0) {
        cost += product.pricePerKgNetto * grams / 1000;
      }
    }
    return cost;
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Укажите название блюда')),
      );
      return;
    }
    final valid = _ingredients
        .where((d) => d.nameCtrl.text.trim().isNotEmpty)
        .toList();
    if (valid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Добавьте хотя бы один ингредиент')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final created = await _persistRecipe();
      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop(created > 0
          ? 'Рецепт добавлен · создано продуктов: $created (без цены)'
          : 'Рецепт добавлен');
    } on _DuplicateRecipeException {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Такой рецепт уже есть в базе')),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить рецепт')),
      );
    }
  }

  /// Сохранение текущих данных формы как отдельного рецепта.
  /// Возвращает число созданных продуктов. При сбое откатывает рецепт и
  /// созданные продукты и пробрасывает исключение. Дубль по содержимому
  /// отклоняется до записи через [_DuplicateRecipeException].
  Future<int> _persistRecipe() async {
    final name = _nameCtrl.text.trim();
    final valid = _ingredients
        .where((d) => d.nameCtrl.text.trim().isNotEmpty)
        .toList();
    final db = DatabaseService.instance;
    // Проверка дубля по содержимому до создания продуктов и записи рецепта.
    final contentKey = _recipeContentKey(
      name: name,
      ingredients: [
        for (final draft in valid)
          (
            _resolvedProduct(draft)?.name ?? draft.nameCtrl.text.trim(),
            parseDecimal(draft.gramsCtrl.text) ?? 0,
          ),
      ],
    );
    if (db.getRecipes().any((recipe) => _recipeKeyFrom(recipe) == contentKey)) {
      throw const _DuplicateRecipeException();
    }
    final newProducts = <Product>[];
    final pendingByName = <String, Product>{};
    var created = 0;
    var recipeSaved = false;
    var recipeId = '';
    try {
      final ingredients = <RecipeIngredient>[];
      for (final draft in valid) {
        final ingredientName = draft.nameCtrl.text.trim();
        var product = _resolvedProduct(draft);
        if (product == null) {
          final key = DatabaseService.normalizeName(ingredientName);
          product = pendingByName[key];
          if (product == null) {
            // Правило SPEC: новый продукт создается со статусом «Не указана цена».
            // Вода сразу помечается как базовый расходник (вне списка закупки).
            product = Product(
              id: newId(),
              name: ingredientName,
              price: 0,
              isExcludedFromPurchase: isWaterProductName(ingredientName),
            );
            pendingByName[key] = product;
            newProducts.add(product);
            created++;
          }
        }
        ingredients.add(RecipeIngredient(
          productId: product.id,
          productName: product.name,
          nettoGrams: parseDecimal(draft.gramsCtrl.text) ?? 0,
          rawName: draft.rawName ?? ingredientName,
          needsClarification: draft.needsClarification,
          candidates: draft.candidates,
        ));
      }

      final settings = db.getSettings();
      final markup = settings.markupFor(_category);
      final sale = _cost * (1 + markup / 100);
      final salePrice = sale.isFinite ? (sale * 100).roundToDouble() / 100 : 0.0;
      final yieldGrams = parseDecimal(_yieldCtrl.text) ??
          ingredients.fold<double>(0, (sum, i) => sum + i.nettoGrams);

      recipeId = newId();
      await db.saveRecipe(Recipe(
        id: recipeId,
        name: name,
        category: _category,
        ingredients: ingredients,
        yieldGrams: yieldGrams,
        salePrice: salePrice,
        description: _descriptionCtrl.text.trim(),
      ));
      recipeSaved = true;
      // Новые продукты сохраняем пакетно после рецепта; при сбое откатываем оба.
      await db.saveProducts(newProducts);
      return created;
    } catch (_) {
      if (recipeSaved) {
        try {
          await db.deleteRecipe(recipeId);
        } catch (_) {}
      }
      for (final product in newProducts) {
        try {
          await db.deleteProduct(product.id);
        } catch (_) {}
      }
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scanned = _nameCtrl.text.isNotEmpty || _ingredients.isNotEmpty;
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Сканер рецепта')),
        body: _loading
            ? ScanLoading(
                text: _batchMode
                    ? 'Распознавание $_batchCurrent из $_batchTotal…'
                    : 'Распознавание рецепта…',
                onCancel: _batchMode ? _requestCancel : null,
              )
            : scanned
                ? _buildPreview(theme)
                : _buildSourcePicker(theme),
      ),
    );
  }

  Widget _buildSourcePicker(ThemeData theme) {
    return Column(
      children: [
        if (_failures.isNotEmpty)
          ScanBatchFailuresCard(
            failures: _failures,
            onRetry: _retryFailed,
            onDismiss: _dismissFailures,
            note: 'Повторятся только упавшие файлы — уже сохранённые '
                'рецепты не изменятся.',
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              Container(
                decoration: cardDecoration(),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Как это работает', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    Text(
                      '1. Сфотографируйте страницу рецепта или выберите скриншот.\n'
                      '2. ИИ распознает название, категорию, ингредиенты с граммовками '
                      'нетто и технологию приготовления.\n'
                      '3. Проверьте карточку и сохраните. Продукты, которых нет в базе, '
                      'будут созданы со статусом «Не указана цена».\n'
                      '4. Из галереи можно выбрать сразу до 10 фото — каждый файл '
                      'распознается как отдельный рецепт.',
                      style: theme.textTheme.bodyMedium!.copyWith(height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: () => _pickAndScan(ImageSource.camera),
                icon: const Icon(LucideIcons.camera, size: 18),
                label: const Text('Сфотографировать рецепт'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _pickFromGallery,
                icon: const Icon(LucideIcons.image, size: 17),
                label: const Text('Выбрать из галереи'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPreview(ThemeData theme) {
    final db = DatabaseService.instance;
    final settings = db.getSettings();
    final categories = settings.recipeCategories;
    final activeCategory = categories.contains(_category)
        ? _category
        : (categories.isNotEmpty ? categories.first : kDefaultRecipeCategory);
    final cost = _cost;
    final markup = settings.markupFor(activeCategory);
    final salePrice = cost * (1 + markup / 100);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'Название блюда'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey(activeCategory),
                      initialValue: activeCategory,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Категория'),
                      items: [
                        for (final category in categories)
                          DropdownMenuItem(
                            value: category,
                            child: Text(category, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (value) =>
                          setState(() => _category = value ?? activeCategory),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _yieldCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Выход, г'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text('Ингредиенты (нетто на 1 порцию)', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              for (var i = 0; i < _ingredients.length; i++) ...[
                _buildIngredientRow(theme, i),
                const SizedBox(height: 6),
              ],
              OutlinedButton.icon(
                onPressed: _addIngredient,
                icon: const Icon(LucideIcons.plus, size: 16),
                label: const Text('Добавить ингредиент'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descriptionCtrl,
                maxLines: 6,
                minLines: 3,
                decoration: const InputDecoration(labelText: 'Технология приготовления'),
              ),
              const SizedBox(height: 10),
              Container(
                decoration: cardDecoration(),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Себестоимость порции',
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            AppFormats.money(cost),
                            style: AppTheme.number(theme.textTheme.bodyMedium!),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Цена продажи',
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            AppFormats.money(salePrice),
                            style: AppTheme.total(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(LucideIcons.save, size: 18),
              label: Text(_saving ? 'Сохранение…' : 'Сохранить рецепт'),
            ),
          ),
        ),
      ],
    );
  }

  /// BottomSheet уточнения неоднозначного ингредиента: быстрый выбор из
  /// кандидатов (отфильтрованных по базе) или поиск по всему справочнику.
  Future<void> _pickClarification(int index) async {
    final draft = _ingredients[index];
    final result = await showProductPickerResult(
      context,
      quickNames: draft.candidates,
      allowCreateNew: true,
    );
    if (result == null || !mounted) return;
    setState(() {
      draft.manuallyEdited = true;
      draft.needsClarification = false;
      if (result.createNew) {
        // Пользователь выбрал новый продукт: уйдёт в «Прочее» без цены.
        draft.mappedProduct = null;
        draft.candidates = const [];
      } else {
        final product = result.product!;
        draft.mappedProduct = product;
        draft.nameCtrl.text = product.name;
      }
    });
  }

  Widget _buildIngredientRow(ThemeData theme, int index) {
    final draft = _ingredients[index];
    final product = _resolvedProduct(draft);
    final small = theme.textTheme.bodySmall!;
    final String status;
    final Color statusColor;
    if (draft.needsClarification) {
      status = draft.candidates.isNotEmpty ? 'Уточнить товар' : 'Требует уточнения';
      statusColor = AppColors.accentWarm;
    } else if (product != null) {
      status = 'В базе: ${product.name}';
      statusColor = AppColors.accent;
    } else {
      status = 'Новый (без цены)';
      statusColor = AppColors.accentWarm;
    }
    return Container(
      decoration: cardDecoration(),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: draft.nameCtrl,
                  style: theme.textTheme.bodyMedium!.copyWith(fontSize: 13.5),
                  decoration: const InputDecoration(
                    hintText: 'Продукт',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    constraints: BoxConstraints(minHeight: 36),
                  ),
                  onChanged: (_) {
                    draft.manuallyEdited = true;
                    draft.mappedProduct = null;
                    draft.needsClarification = false;
                    draft.candidates = const [];
                    setState(() {});
                  },
                ),
                const SizedBox(height: 2),
                InkWell(
                  onTap: draft.needsClarification ? () => _pickClarification(index) : null,
                  borderRadius: BorderRadius.circular(kRadiusBadge),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (draft.needsClarification) ...[
                        const Icon(LucideIcons.helpCircle, size: 14, color: AppColors.accentWarm),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: small.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: statusColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 84,
            child: TextFormField(
              controller: draft.gramsCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textAlign: TextAlign.right,
              style: AppTheme.number(theme.textTheme.bodyMedium!).copyWith(fontSize: 13.5),
              decoration: const InputDecoration(
                labelText: 'Нетто, г',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                constraints: BoxConstraints(minHeight: 36),
              ),
              onChanged: (_) {
                draft.manuallyEdited = true;
                setState(() {});
              },
            ),
          ),
          IconButton(
            tooltip: 'Убрать ингредиент',
            visualDensity: VisualDensity.compact,
            onPressed: () => _removeIngredient(index),
            icon: const Icon(LucideIcons.x, size: 16, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _DuplicateRecipeException implements Exception {
  const _DuplicateRecipeException();
}

String _normalizeKeyPart(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Ключ содержимого рецепта для дедупликации: название + состав ингредиентов
/// (название и нетто), без учёта порядка строк и мелких расхождений веса.
String _recipeContentKey({
  required String name,
  required Iterable<(String, double)> ingredients,
}) {
  final parts = ingredients.map((entry) {
    final grams = entry.$2.isFinite ? entry.$2 : 0.0;
    return '${_normalizeKeyPart(entry.$1)}:${grams.toStringAsFixed(1)}';
  }).toList()
    ..sort();
  return '${_normalizeKeyPart(name)}|${parts.join(',')}';
}

String _recipeKeyFrom(Recipe recipe) => _recipeContentKey(
      name: recipe.name,
      ingredients: [
        for (final ing in recipe.ingredients) (ing.productName, ing.nettoGrams),
      ],
    );

class _BatchEntry {
  const _BatchEntry(this.image, {this.previousReason});

  final ScanImage image;
  final String? previousReason;
}

class _IngredientDraft {
  _IngredientDraft({required this.nameCtrl, required this.gramsCtrl});

  final TextEditingController nameCtrl;
  final TextEditingController gramsCtrl;

  /// Исходное название до нормализации.
  String? rawName;

  /// Сопоставленный продукт (null — не определён или требуется уточнение).
  Product? mappedProduct;

  /// Требует уточнения (омоним или не найден в справочнике).
  bool needsClarification = false;

  /// Канонические варианты для быстрого уточнения.
  List<String> candidates = const [];

  /// Пользователь вручную изменил ингредиент — нормализацию не применяем.
  bool manuallyEdited = false;

  void dispose() {
    nameCtrl.dispose();
    gramsCtrl.dispose();
  }
}