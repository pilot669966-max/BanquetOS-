import 'dart:io';
import 'package:chef_book/models/file_batch.dart';
import 'package:chef_book/screens/calendar_screen.dart';
import 'package:chef_book/screens/import/file_import_screen.dart';
import 'package:chef_book/screens/import/recipe_file_import_screen.dart';
import 'package:chef_book/theme/app_theme.dart';
import 'package:chef_book/widgets/file_batch_failures_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Загружает все .ttf/.otf шрифты из assets/fonts/ в тестовое окружение,
/// чтобы вместо кириллицы не рисовались квадратики шрифта Ahem.
Future<void> _loadLocalFonts() async {
  final fontsDir = Directory('assets/fonts');
  if (!fontsDir.existsSync()) return;

  final fontFiles = fontsDir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) {
        final lower = f.path.toLowerCase();
        return lower.endsWith('.ttf') || lower.endsWith('.otf');
      });

  final Map<String, List<File>> families = {};
  for (final file in fontFiles) {
    final fileName = file.uri.pathSegments.last;
    final familyName = fileName.split('-').first.split('.').first;
    families.putIfAbsent(familyName, () => []).add(file);
  }

  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final file in entry.value) {
      final bytes = await file.readAsBytes();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  }
}

Future<void> _pumpPreview(
  WidgetTester tester,
  Widget child, {
  required bool dark,
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? AppTheme.dark : AppTheme.light,
      home: child,
    ),
  );
  // Прогреваем ассет паттерна, чтобы фон успел отрисоваться в golden.
  await tester.runAsync(() async {
    final context = tester.element(find.byType(MaterialApp));
    await precacheImage(
      const AssetImage('assets/images/italian_pattern.png'),
      context,
    );
  });
  await tester.pump(const Duration(milliseconds: 400));
}

/// Golden-эталоны сняты на Windows: на Linux-раннере CI шрифты и растеризация
/// отличаются, поэтому сравнение с эталонами там не проводится.
final bool _skipGoldens = !Platform.isWindows;

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadLocalFonts();
  });

  const failures = [
    FileBatchFailure(
      fileName: 'прайс_мясо_октябрь.pdf',
      reason: 'Не удалось распознать содержимое файла. Попробуйте другой файл.',
    ),
    FileBatchFailure(
      fileName: 'накладная_овощи.xlsx',
      reason: 'Файл повреждён или имеет неподдерживаемый формат.',
    ),
    FileBatchFailure(
      fileName: 'цены_рыба.csv',
      reason: 'В файле не найдено ни одной позиции с ценой.',
    ),
  ];

  testWidgets('FileBatchFailuresCard light', (tester) async {
    await _pumpPreview(
      tester,
      Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            FileBatchFailuresCard(
              failures: failures,
              note: 'Остальные файлы обработаны.',
              onRetry: () {},
              onDismiss: () {},
            ),
          ],
        ),
      ),
      dark: false,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/file_batch_failures_light.png'),
    );
  }, skip: _skipGoldens);

  testWidgets('FileBatchFailuresCard dark', (tester) async {
    await _pumpPreview(
      tester,
      Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            FileBatchFailuresCard(
              failures: failures,
              note: 'Остальные файлы обработаны.',
              onRetry: () {},
              onDismiss: () {},
            ),
          ],
        ),
      ),
      dark: true,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/file_batch_failures_dark.png'),
    );
  }, skip: _skipGoldens);

  testWidgets('RecipeFileImportScreen light', (tester) async {
    await _pumpPreview(
      tester,
      const RecipeFileImportScreen(),
      dark: false,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/recipe_file_import_light.png'),
    );
  }, skip: _skipGoldens);

  testWidgets('RecipeFileImportScreen dark', (tester) async {
    await _pumpPreview(
      tester,
      const RecipeFileImportScreen(),
      dark: true,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/recipe_file_import_dark.png'),
    );
  }, skip: _skipGoldens);

  testWidgets('FileImportScreen light', (tester) async {
    await _pumpPreview(
      tester,
      const FileImportScreen(),
      dark: false,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/file_import_light.png'),
    );
  }, skip: _skipGoldens);

  testWidgets('CalendarScreen light (empty)', (tester) async {
    await _pumpPreview(
      tester,
      const CalendarScreen(),
      dark: false,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/calendar_empty_light.png'),
    );
  }, skip: true); // календарь рендерит текущую дату — эталон не детерминирован

  testWidgets('CalendarScreen dark (empty)', (tester) async {
    await _pumpPreview(
      tester,
      const CalendarScreen(),
      dark: true,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/calendar_empty_dark.png'),
    );
  }, skip: true); // календарь рендерит текущую дату — эталон не детерминирован
}
