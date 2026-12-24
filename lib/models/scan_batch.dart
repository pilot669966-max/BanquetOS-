import 'dart:io';

/// Выбранное для пакетного распознавания фото с исходным именем файла.
class ScanImage {
  const ScanImage({required this.file, required this.name});

  final File file;
  final String name;
}

/// Файл, который не удалось обработать в пакетном режиме.
class ScanBatchFailure {
  const ScanBatchFailure({required this.image, required this.reason});

  final ScanImage image;
  final String reason;
}
