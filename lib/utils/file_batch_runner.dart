import '../models/file_batch.dart';

/// Последовательно обрабатывает файлы пакета.
///
/// Ошибка одного файла попадает в [FileBatchRunResult.failures] и не прерывает
/// остальные. Отмена проверяется перед каждым следующим файлом; оставшиеся
/// файлы пропускаются и не считаются ошибками.
Future<FileBatchRunResult<R>> runFileBatch<T, R>({
  required List<T> items,
  required String Function(T) nameOf,
  required Future<R> Function(T) process,
  String Function(Object error)? formatError,
  void Function(int processed, int total)? onProgress,
  bool Function()? isCancelled,
}) async {
  final total = items.length;
  final results = <R>[];
  final failures = <FileBatchFailure>[];
  var processed = 0;
  var cancelled = false;

  for (final item in items) {
    if (isCancelled?.call() ?? false) {
      cancelled = true;
      break;
    }
    try {
      results.add(await process(item));
    } catch (error) {
      failures.add(
        FileBatchFailure(
          fileName: nameOf(item),
          reason: formatError != null ? formatError(error) : error.toString(),
        ),
      );
    }
    processed++;
    onProgress?.call(processed, total);
  }

  return FileBatchRunResult<R>(
    results: results,
    failures: failures,
    processed: processed,
    total: total,
    cancelled: cancelled,
  );
}
