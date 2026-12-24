/// Файл, который не удалось обработать в пакетном режиме.
class FileBatchFailure {
  const FileBatchFailure({required this.fileName, required this.reason});

  final String fileName;
  final String reason;
}

/// Итог пакетной обработки файлов.
class FileBatchRunResult<R> {
  const FileBatchRunResult({
    required this.results,
    required this.failures,
    required this.processed,
    required this.total,
    required this.cancelled,
  });

  final List<R> results;
  final List<FileBatchFailure> failures;
  final int processed;
  final int total;
  final bool cancelled;
}
