import 'dart:math' as math;
import 'dart:typed_data';

/// Ошибка разбора табличного файла с понятным пользователю текстом.
class SpreadsheetFormatException implements Exception {
  final String message;
  SpreadsheetFormatException(this.message);

  @override
  String toString() => message;
}

/// Читает старый формат Excel (.xls, BIFF5/BIFF8 в OLE2-контейнере)
/// и возвращает листы: имя -> строки -> значения ячеек.
///
/// Пакет spreadsheet_decoder старые .xls не поддерживает (только XLSX/ODS),
/// поэтому используем собственный минимальный парсер OLE2 + BIFF.
Map<String, List<List<String>>> readXlsWorkbook(Uint8List bytes) {
  final stream = _CfbReader(bytes).readWorkbookStream();

  final records = _readRecords(stream, 0);
  if (records.isEmpty ||
      records.first.id != 0x0809 || // BOF
      records.first.offset != 0) {
    throw SpreadsheetFormatException(
      'Файл Excel повреждён или имеет неподдерживаемый формат: '
      'поток книги не начинается с записи BOF.',
    );
  }

  var biff8 = true;
  var codePage = 1251;
  final sheetRefs = <_Record>[];
  var sst = <String>[];

  // Глобальная часть книги: всё до первого EOF (0x000A).
  for (var i = 0; i < records.length; i++) {
    final r = records[i];
    final d = r.data;
    if (r.id == 0x000A) break;
    switch (r.id) {
      case 0x0809: // BOF
        if (r.offset == 0) {
          if (d.length < 4) {
            throw SpreadsheetFormatException(
              'Файл Excel повреждён или имеет неподдерживаемый формат.',
            );
          }
          final version = _u16(d, 0);
          if (version == 0x0500) {
            biff8 = false;
          } else if (version == 0x0600) {
            biff8 = true;
          } else {
            throw SpreadsheetFormatException(
              'Устаревший формат Excel (BIFF $version) не поддерживается. '
              'Пересохраните файл как XLSX.',
            );
          }
        }
      case 0x002F: // FILEPASS
        throw SpreadsheetFormatException(
          'Файл Excel защищён паролем — снимите защиту и повторите импорт.',
        );
      case 0x0042: // CODEPAGE
        if (d.length >= 2) codePage = _u16(d, 0);
      case 0x0085: // BOUNDSHEET
        sheetRefs.add(r);
      case 0x00FC: // SST
        final fragments = <Uint8List>[d];
        while (i + 1 < records.length && records[i + 1].id == 0x003C) {
          fragments.add(records[++i].data);
        }
        sst = _parseSst(fragments, biff8);
    }
  }

  final sheets = <String, List<List<String>>>{};
  var sheetIndex = 0;
  for (final ref in sheetRefs) {
    final d = ref.data;
    if (d.length < 6) continue;
    final offset = _u32(d, 0);
    final name = _parseSheetName(d, biff8, codePage, sheetIndex);
    sheetIndex++;
    if (offset <= 0 || offset >= stream.length) continue;
    final rows = _parseSheet(stream, offset, biff8, codePage, sst);
    sheets[name] = rows;
  }
  return sheets;
}

String _parseSheetName(Uint8List d, bool biff8, int codePage, int index) {
  if (biff8 && d.length >= 8) {
    final cch = d[6];
    final grbit = d[7];
    final high = (grbit & 0x01) != 0;
    final start = 8;
    final builder = StringBuffer();
    for (var i = 0; i < cch; i++) {
      if (high) {
        final o = start + i * 2;
        if (o + 2 > d.length) break;
        builder.writeCharCode(_u16(d, o));
      } else {
        final o = start + i;
        if (o >= d.length) break;
        builder.writeCharCode(d[o]);
      }
    }
    final name = builder.toString().trim();
    return name.isNotEmpty ? name : 'Лист ${index + 1}';
  }
  if (!biff8 && d.length >= 7) {
    final cch = d[6];
    final builder = StringBuffer();
    for (var i = 0; i < cch && 7 + i < d.length; i++) {
      builder.writeCharCode(_decodeByte(d[7 + i], biff8: false, codePage: codePage));
    }
    final name = builder.toString().trim();
    return name.isNotEmpty ? name : 'Лист ${index + 1}';
  }
  return 'Лист ${index + 1}';
}

List<List<String>> _parseSheet(
  Uint8List stream,
  int offset,
  bool biff8,
  int codePage,
  List<String> sst,
) {
  final records = _readRecords(stream, offset);
  final rows = <int, Map<int, String>>{};
  var cellCount = 0;
  int? pendingRow;
  int? pendingCol;
  var depth = 0;

  void setCell(int row, int col, String value) {
    if (value.isEmpty) return;
    if (row > 1048576 || col > 16384) return;
    if (++cellCount > 500000) {
      throw SpreadsheetFormatException('Файл слишком большой для импорта.');
    }
    (rows[row] ??= <int, String>{})[col] = value;
  }

  for (var i = 0; i < records.length; i++) {
    final r = records[i];
    final d = r.data;
    if (r.id == 0x0809) {
      depth++;
      continue;
    }
    if (r.id == 0x000A) {
      depth--;
      if (depth <= 0) break;
      continue;
    }
    if (depth != 1) continue;

    switch (r.id) {
      case 0x00FD: // LABELSST
        if (d.length >= 10) {
          pendingRow = null;
          pendingCol = null;
          final row = _u16(d, 0);
          final col = _u16(d, 2);
          final idx = _u32(d, 6);
          if (idx < sst.length) setCell(row, col, sst[idx]);
        }
      case 0x0204: // LABEL
      case 0x00D6: // RSTRING
        final fragments = <Uint8List>[d];
        while (i + 1 < records.length && records[i + 1].id == 0x003C) {
          fragments.add(records[++i].data);
        }
        if (d.length >= 6) {
          pendingRow = null;
          pendingCol = null;
          final row = _u16(d, 0);
          final col = _u16(d, 2);
          final reader = _FragmentReader(fragments, biff8: biff8, codePage: codePage);
          reader.skip(6);
          final value = biff8 ? reader.readXlUnicodeString() : reader.readXlByteString();
          setCell(row, col, value);
        }
      case 0x0207: // STRING (результат формулы)
        final fragments = <Uint8List>[d];
        while (i + 1 < records.length && records[i + 1].id == 0x003C) {
          fragments.add(records[++i].data);
        }
        if (pendingRow != null && pendingCol != null) {
          final reader = _FragmentReader(fragments, biff8: biff8, codePage: codePage);
          final value = biff8 ? reader.readXlUnicodeString() : reader.readXlByteString();
          setCell(pendingRow, pendingCol, value);
        }
        pendingRow = null;
        pendingCol = null;
      case 0x0203: // NUMBER
        if (d.length >= 14) {
          pendingRow = null;
          pendingCol = null;
          final value = _f64(d, 6);
          setCell(_u16(d, 0), _u16(d, 2), _formatNumber(value));
        }
      case 0x027E: // RK
        if (d.length >= 10) {
          pendingRow = null;
          pendingCol = null;
          final value = _decodeRk(_u32(d, 6));
          setCell(_u16(d, 0), _u16(d, 2), _formatNumber(value));
        }
      case 0x00BD: // MULRK
        if (d.length >= 12) {
          pendingRow = null;
          pendingCol = null;
          final row = _u16(d, 0);
          final colFirst = _u16(d, 2);
          var p = 4;
          var col = colFirst;
          while (p + 6 <= d.length - 2) {
            final rk = _u32(d, p + 2);
            setCell(row, col, _formatNumber(_decodeRk(rk)));
            p += 6;
            col++;
          }
        }
      case 0x0205: // BOOLERR
        if (d.length >= 8) {
          pendingRow = null;
          pendingCol = null;
          final isError = d[7] != 0;
          setCell(_u16(d, 0), _u16(d, 2), isError ? '' : (d[6] != 0 ? 'ИСТИНА' : 'ЛОЖЬ'));
        }
      case 0x0006: // FORMULA
        if (d.length >= 14) {
          final row = _u16(d, 0);
          final col = _u16(d, 2);
          final isSpecial = d[12] == 0xFF && d[13] == 0xFF;
          if (isSpecial) {
            final type = d[6];
            if (type == 0) {
              // Строковый результат — значение придёт в следующем STRING.
              pendingRow = row;
              pendingCol = col;
            } else if (type == 1) {
              pendingRow = null;
              pendingCol = null;
              setCell(row, col, d.length > 8 && d[8] != 0 ? 'ИСТИНА' : 'ЛОЖЬ');
            } else {
              pendingRow = null;
              pendingCol = null;
            }
          } else {
            pendingRow = null;
            pendingCol = null;
            setCell(row, col, _formatNumber(_f64(d, 6)));
          }
        }
      default:
        break;
    }
  }

  if (rows.isEmpty) return <List<String>>[];
  final sortedRowKeys = rows.keys.toList()..sort();
  var maxCol = -1;
  for (final map in rows.values) {
    for (final c in map.keys) {
      if (c > maxCol) maxCol = c;
    }
  }
  final result = <List<String>>[];
  for (final rowIndex in sortedRowKeys) {
    final map = rows[rowIndex]!;
    final cells = List<String>.filled(maxCol + 1, '');
    map.forEach((c, v) => cells[c] = v);
    var last = cells.length - 1;
    while (last >= 0 && cells[last].trim().isEmpty) {
      last--;
    }
    if (last >= 0) result.add(cells.sublist(0, last + 1));
  }
  return result;
}

List<String> _parseSst(List<Uint8List> fragments, bool biff8) {
  final reader = _FragmentReader(fragments, biff8: biff8, codePage: 1251);
  reader.readU32(); // всего ссылок
  final unique = reader.readU32();
  final result = <String>[];
  for (var i = 0; i < unique; i++) {
    final cch = reader.readU16();
    final grbit = reader.readByte();
    final high = (grbit & 0x01) != 0;
    final hasExt = (grbit & 0x04) != 0;
    final hasRich = (grbit & 0x08) != 0;
    final runs = hasRich ? reader.readU16() : 0;
    final extSize = hasExt ? reader.readU32() : 0;
    final value = reader.readChars(cch, high);
    if (hasRich) reader.skip(runs * 4);
    if (hasExt) reader.skip(extSize);
    result.add(value);
  }
  return result;
}

class _FragmentReader {
  final List<Uint8List> fragments;
  final bool biff8;
  final int codePage;
  int _fi = 0;
  int _pos = 0;

  _FragmentReader(this.fragments, {required this.biff8, required this.codePage});

  bool _ensure() {
    while (_fi < fragments.length && _pos >= fragments[_fi].length) {
      _fi++;
      _pos = 0;
    }
    return _fi < fragments.length;
  }

  int readByte() {
    if (!_ensure()) return 0;
    return fragments[_fi][_pos++];
  }

  int readU16() {
    final lo = readByte();
    final hi = readByte();
    return lo | (hi << 8);
  }

  int readU32() {
    final lo = readU16();
    final hi = readU16();
    return lo | (hi << 16);
  }

  void skip(int count) {
    var left = count;
    while (left > 0 && _ensure()) {
      final available = fragments[_fi].length - _pos;
      final take = math.min(available, left);
      _pos += take;
      left -= take;
    }
  }

  String readXlUnicodeString() {
    final cch = readU16();
    final grbit = readByte();
    return readChars(cch, (grbit & 0x01) != 0);
  }

  String readXlByteString() {
    final cch = readU16();
    return readChars(cch, false);
  }

  /// Читает cch символов; при переходе на CONTINUE первый байт фрагмента —
  /// новые флаги сжатия строки (только для символьных данных).
  String readChars(int cch, bool high) {
    final codes = <int>[];
    var remaining = cch;
    var wide = high;
    while (remaining > 0) {
      if (_fi >= fragments.length) break;
      final frag = fragments[_fi];
      if (_pos >= frag.length) {
        _fi++;
        _pos = 0;
        if (_fi >= fragments.length) break;
        wide = (fragments[_fi][_pos++] & 0x01) != 0;
        continue;
      }
      if (wide) {
        if (_pos + 2 > frag.length) {
          _pos = frag.length;
          continue;
        }
        codes.add(frag[_pos] | (frag[_pos + 1] << 8));
        _pos += 2;
      } else {
        codes.add(_decodeByte(frag[_pos++], biff8: biff8, codePage: codePage));
      }
      remaining--;
    }
    return String.fromCharCodes(codes);
  }
}

int _decodeByte(int byte, {required bool biff8, required int codePage}) {
  // BIFF8 "compressed unicode" — младший байт UTF-16.
  if (biff8) return byte;
  if (codePage == 1251) {
    if (byte < 0x80) return byte;
    if (byte >= 0xC0) return 0x410 + (byte - 0xC0);
    return _cp1251Extra[byte] ?? 0x20;
  }
  return byte;
}

const Map<int, int> _cp1251Extra = <int, int>{
  0x80: 0x0402, 0x81: 0x0403, 0x82: 0x201A, 0x83: 0x0453, 0x84: 0x201E,
  0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021, 0x88: 0x20AC, 0x89: 0x2030,
  0x8A: 0x0409, 0x8B: 0x2039, 0x8C: 0x040A, 0x8D: 0x040C, 0x8E: 0x040B,
  0x8F: 0x040F, 0x90: 0x0452, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C,
  0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x99: 0x2122,
  0x9A: 0x0459, 0x9B: 0x203A, 0x9C: 0x045A, 0x9D: 0x045C, 0x9E: 0x045B,
  0x9F: 0x045F, 0xA0: 0x00A0, 0xA1: 0x040E, 0xA2: 0x045E, 0xA3: 0x0408,
  0xA4: 0x00A4, 0xA5: 0x0490, 0xA6: 0x00A6, 0xA7: 0x00A7, 0xA8: 0x0401,
  0xA9: 0x00A9, 0xAA: 0x0404, 0xAB: 0x00AB, 0xAC: 0x00AC, 0xAD: 0x00AD,
  0xAE: 0x00AE, 0xAF: 0x0407, 0xB0: 0x00B0, 0xB1: 0x00B1, 0xB2: 0x0406,
  0xB3: 0x0456, 0xB4: 0x0491, 0xB5: 0x00B5, 0xB6: 0x00B6, 0xB7: 0x00B7,
  0xB8: 0x0451, 0xB9: 0x2116, 0xBA: 0x0454, 0xBB: 0x00BB, 0xBC: 0x0458,
  0xBD: 0x0405, 0xBE: 0x0455, 0xBF: 0x0457,
};

num _decodeRk(int rk) {
  final isInt = (rk & 0x02) != 0;
  final divideBy100 = (rk & 0x01) != 0;
  num value;
  if (isInt) {
    value = rk.toSigned(32) >> 2;
  } else {
    final data = ByteData(8);
    data.setUint32(4, rk & 0xFFFFFFFC, Endian.little);
    value = data.getFloat64(0, Endian.little);
  }
  return divideBy100 ? value / 100 : value;
}

String _formatNumber(num value) {
  if (value.isNaN || value.isInfinite) return '';
  if (value == value.truncateToDouble() && value.abs() < 1e15) {
    return value.toInt().toString();
  }
  if (value.abs() >= 1e15 || (value != 0 && value.abs() < 1e-6)) {
    return value.toString();
  }
  var text = value.toStringAsFixed(6);
  text = text.replaceFirst(RegExp(r'0+$'), '');
  text = text.replaceFirst(RegExp(r'\.$'), '');
  return text;
}

List<_Record> _readRecords(Uint8List data, int start) {
  final records = <_Record>[];
  final bd = ByteData.sublistView(data);
  var pos = start;
  while (pos + 4 <= data.length) {
    final id = bd.getUint16(pos, Endian.little);
    final len = bd.getUint16(pos + 2, Endian.little);
    final from = pos + 4;
    final to = math.min(from + len, data.length);
    records.add(_Record(id, pos, Uint8List.sublistView(data, from, to)));
    pos = from + len;
    if (to < from + len) break;
  }
  return records;
}

int _u16(Uint8List d, int o) {
  if (o + 2 > d.length) return 0;
  return d[o] | (d[o + 1] << 8);
}

int _u32(Uint8List d, int o) {
  if (o + 4 > d.length) return 0;
  return d[o] | (d[o + 1] << 8) | (d[o + 2] << 16) | (d[o + 3] << 24);
}

double _f64(Uint8List d, int o) {
  if (o + 8 > d.length) return 0;
  return ByteData.sublistView(d).getFloat64(o, Endian.little);
}

class _Record {
  final int id;
  final int offset;
  final Uint8List data;
  const _Record(this.id, this.offset, this.data);
}

/// Минимальный читатель OLE2 / Compound File Binary (контейнер .xls).
class _CfbReader {
  static const int _maxRegular = 0xFFFFFFFA;

  final Uint8List bytes;
  late final ByteData _bd;
  late final int _sectorSize;
  late final int _miniSectorSize;
  late final int _miniCutoff;
  late final List<int> _fat;
  late final List<int> _miniFat;
  late final List<_DirEntry> _entries;
  late final Uint8List _miniStream;

  _CfbReader(this.bytes) {
    _bd = ByteData.sublistView(bytes);
    if (bytes.length < 512 ||
        bytes[0] != 0xD0 ||
        bytes[1] != 0xCF ||
        bytes[2] != 0x11 ||
        bytes[3] != 0xE0 ||
        bytes[4] != 0xA1 ||
        bytes[5] != 0xB1 ||
        bytes[6] != 0x1A ||
        bytes[7] != 0xE1) {
      throw SpreadsheetFormatException('Файл не является книгой Excel (.xls).');
    }
    final sectorShift = _bd.getUint16(0x1E, Endian.little);
    final miniShift = _bd.getUint16(0x20, Endian.little);
    if (sectorShift < 7 || sectorShift > 16) {
      throw SpreadsheetFormatException('Файл Excel повреждён.');
    }
    _sectorSize = 1 << sectorShift;
    _miniSectorSize = 1 << (miniShift >= 1 && miniShift <= 16 ? miniShift : 6);
    _miniCutoff = _bd.getUint32(0x38, Endian.little);

    // DIFAT: 109 ссылок в заголовке + цепочка DIFAT-секторов.
    final fatSectorIds = <int>[];
    for (var i = 0; i < 109; i++) {
      final id = _bd.getUint32(0x4C + i * 4, Endian.little);
      if (id < _maxRegular) fatSectorIds.add(id);
    }
    var difatSector = _bd.getUint32(0x44, Endian.little);
    final difatCount = _bd.getUint32(0x48, Endian.little);
    final perSector = _sectorSize ~/ 4;
    for (var n = 0; n < difatCount && difatSector < _maxRegular; n++) {
      final off = (difatSector + 1) * _sectorSize;
      if (off + _sectorSize > bytes.length) break;
      for (var i = 0; i < perSector - 1; i++) {
        final id = _bd.getUint32(off + i * 4, Endian.little);
        if (id < _maxRegular) fatSectorIds.add(id);
      }
      difatSector = _bd.getUint32(off + (perSector - 1) * 4, Endian.little);
    }

    // FAT.
    final fat = <int>[];
    for (final id in fatSectorIds) {
      final off = (id + 1) * _sectorSize;
      if (off + _sectorSize > bytes.length) continue;
      for (var i = 0; i < perSector; i++) {
        fat.add(_bd.getUint32(off + i * 4, Endian.little));
      }
    }
    _fat = fat;

    // Каталог.
    final firstDir = _bd.getUint32(0x30, Endian.little);
    final dirBytes = _readChain(firstDir, -1);
    final entries = <_DirEntry>[];
    for (var off = 0; off + 128 <= dirBytes.length; off += 128) {
      final nameLen = _bd16(dirBytes, off + 0x40);
      final type = dirBytes[off + 0x42];
      if (type == 0) {
        entries.add(const _DirEntry('', 0, 0, 0));
        continue;
      }
      final chars = (nameLen >= 2 ? nameLen ~/ 2 - 1 : 0).clamp(0, 31);
      final name = String.fromCharCodes(
        List<int>.generate(chars, (i) => _bd16(dirBytes, off + i * 2)),
      );
      final start = _u32(dirBytes, off + 0x74);
      final size = _u32(dirBytes, off + 0x78);
      entries.add(_DirEntry(name, type, start, size));
    }
    if (entries.isEmpty) {
      throw SpreadsheetFormatException('Файл Excel повреждён.');
    }
    _entries = entries;

    // Мини-поток (корневой каталог).
    final root = entries.firstWhere((e) => e.type == 5, orElse: () => entries.first);
    _miniStream = _readChain(root.start, root.size);

    // MiniFAT.
    final miniFat = <int>[];
    final firstMiniFat = _bd.getUint32(0x3C, Endian.little);
    final miniFatCount = _bd.getUint32(0x40, Endian.little);
    var miniFatId = firstMiniFat;
    for (var n = 0; n < miniFatCount && miniFatId < _maxRegular; n++) {
      final off = (miniFatId + 1) * _sectorSize;
      if (off + _sectorSize > bytes.length) break;
      for (var i = 0; i < perSector; i++) {
        miniFat.add(_bd.getUint32(off + i * 4, Endian.little));
      }
      if (miniFatId >= _fat.length) break;
      miniFatId = _fat[miniFatId];
    }
    _miniFat = miniFat;
  }

  Uint8List readWorkbookStream() {
    _DirEntry? entry;
    for (final e in _entries) {
      if (e.type == 2 && (e.name.toLowerCase() == 'workbook' || e.name.toLowerCase() == 'book')) {
        entry = e;
        break;
      }
    }
    if (entry == null) {
      throw SpreadsheetFormatException(
        'В файле не найден лист Excel — возможно, это не таблица.',
      );
    }
    if (entry.size == 0) {
      throw SpreadsheetFormatException('Книга Excel пуста.');
    }
    if (entry.size < _miniCutoff && _miniStream.isNotEmpty) {
      return _readMiniChain(entry.start, entry.size);
    }
    return _readChain(entry.start, entry.size);
  }

  List<int> _chain(int start, int limit) {
    final ids = <int>[];
    final seen = <int>{};
    var id = start;
    while (id < _maxRegular && ids.length < limit) {
      if (!seen.add(id)) break;
      ids.add(id);
      if (id >= _fat.length) break;
      id = _fat[id];
    }
    return ids;
  }

  Uint8List _readChain(int start, int size) {
    final builder = BytesBuilder(copy: false);
    for (final id in _chain(start, 1 << 22)) {
      final off = (id + 1) * _sectorSize;
      if (off >= bytes.length) break;
      final end = math.min(off + _sectorSize, bytes.length);
      builder.add(Uint8List.sublistView(bytes, off, end));
    }
    final all = builder.toBytes();
    if (size >= 0 && size < all.length) {
      return Uint8List.sublistView(all, 0, size);
    }
    return all;
  }

  Uint8List _readMiniChain(int start, int size) {
    final builder = BytesBuilder(copy: false);
    final seen = <int>{};
    var id = start;
    var guard = 0;
    while (id < _maxRegular && guard++ < (1 << 22)) {
      if (!seen.add(id)) break;
      final off = id * _miniSectorSize;
      if (off >= _miniStream.length) break;
      final end = math.min(off + _miniSectorSize, _miniStream.length);
      builder.add(Uint8List.sublistView(_miniStream, off, end));
      if (id >= _miniFat.length) break;
      id = _miniFat[id];
    }
    final all = builder.toBytes();
    if (size >= 0 && size < all.length) {
      return Uint8List.sublistView(all, 0, size);
    }
    return all;
  }

  int _bd16(Uint8List d, int o) {
    if (o + 2 > d.length) return 0;
    return d[o] | (d[o + 1] << 8);
  }
}

class _DirEntry {
  final String name;
  final int type;
  final int start;
  final int size;
  const _DirEntry(this.name, this.type, this.start, this.size);
}
