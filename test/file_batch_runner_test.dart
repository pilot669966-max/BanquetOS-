import 'package:flutter_test/flutter_test.dart';

import 'package:chef_book/utils/file_batch_runner.dart';

void main() {
  group('runFileBatch', () {
    test('продолжает обработку после ошибки файла', () async {
      final result = await runFileBatch<String, String>(
        items: ['a.pdf', 'b.pdf', 'c.pdf'],
        nameOf: (item) => item,
        process: (item) async {
          if (item == 'b.pdf') throw Exception('битый файл');
          return 'ok:$item';
        },
      );

      expect(result.results, ['ok:a.pdf', 'ok:c.pdf']);
      expect(result.failures, hasLength(1));
      expect(result.failures.first.fileName, 'b.pdf');
      expect(result.failures.first.reason, contains('битый файл'));
      expect(result.processed, 3);
      expect(result.total, 3);
      expect(result.cancelled, isFalse);
    });

    test('останавливается по отмене перед следующим файлом', () async {
      final visited = <String>[];
      var cancelled = false;

      final result = await runFileBatch<String, String>(
        items: ['a.pdf', 'b.pdf', 'c.pdf'],
        nameOf: (item) => item,
        process: (item) async {
          visited.add(item);
          cancelled = true;
          return item;
        },
        isCancelled: () => cancelled,
      );

      expect(visited, ['a.pdf']);
      expect(result.results, ['a.pdf']);
      expect(result.failures, isEmpty);
      expect(result.processed, 1);
      expect(result.total, 3);
      expect(result.cancelled, isTrue);
    });

    test('обновляет прогресс после каждого файла', () async {
      final progress = <String>[];

      final result = await runFileBatch<String, String>(
        items: ['a.pdf', 'b.pdf', 'c.pdf'],
        nameOf: (item) => item,
        process: (item) async {
          if (item == 'b.pdf') throw Exception('сбой');
          return item;
        },
        onProgress: (processed, total) => progress.add('$processed/$total'),
      );

      expect(progress, ['1/3', '2/3', '3/3']);
      expect(result.processed, 3);
    });

    test('форматирует ошибку через formatError и по умолчанию', () async {
      final custom = await runFileBatch<String, String>(
        items: ['a.pdf'],
        nameOf: (item) => item,
        process: (_) async => throw StateError('плохой формат'),
        formatError: (error) => 'Ошибка: $error',
      );
      expect(custom.failures.single.reason, startsWith('Ошибка: '));

      final byDefault = await runFileBatch<String, String>(
        items: ['a.pdf'],
        nameOf: (item) => item,
        process: (_) async => throw StateError('плохой формат'),
      );
      expect(byDefault.failures.single.reason, contains('плохой формат'));
    });

    test('корректно обрабатывает пустой список', () async {
      final progress = <String>[];

      final result = await runFileBatch<String, String>(
        items: const [],
        nameOf: (item) => item,
        process: (item) async => item,
        onProgress: (processed, total) => progress.add('$processed/$total'),
      );

      expect(result.results, isEmpty);
      expect(result.failures, isEmpty);
      expect(result.processed, 0);
      expect(result.total, 0);
      expect(result.cancelled, isFalse);
      expect(progress, isEmpty);
    });
  });
}
