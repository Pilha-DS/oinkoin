import 'package:csv/csv.dart';
import 'package:piggybank/i18n.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/csv_import_mapping.dart';
import 'package:piggybank/models/csv_import_profile.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/services/csv_statement_classifier.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/database/exceptions.dart';
import 'package:piggybank/services/logger.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';

/// Result of a CSV import operation.
class CsvImportResult {
  final int imported;
  final int skippedDuplicates;
  final int skippedErrors;
  final int totalRows;

  const CsvImportResult({
    required this.imported,
    required this.skippedDuplicates,
    required this.skippedErrors,
    required this.totalRows,
  });

  bool get isSuccess => imported > 0;
}

/// Preview generated from a CSV before import.
class CsvImportPreview {
  final Record? sampleRecord;
  final Map<String, String>? sampleCsvRow;
  final int totalParsableRows;
  final int unparseableRows;
  final List<String> uniqueCategories;
  final List<String> uniqueTags;
  final List<String> uniqueWallets;
  final DateTime? earliestDate;
  final DateTime? latestDate;
  final List<String> warnings;

  /// How many lines of each kind the file holds. Empty for a generic
  /// spreadsheet, where every line is just an expense or an income.
  final Map<CsvMovementKind, int> kindCounts;

  const CsvImportPreview({
    this.sampleRecord,
    this.sampleCsvRow,
    required this.totalParsableRows,
    required this.unparseableRows,
    required this.uniqueCategories,
    required this.uniqueTags,
    this.uniqueWallets = const [],
    this.earliestDate,
    this.latestDate,
    this.warnings = const [],
    this.kindCounts = const {},
  });
}

/// A single CSV line after interpretation: what the movement means and where
/// the money goes.
class CsvPlannedMovement {
  /// Meaning of the line (expense, income, investment transfer...).
  final CsvMovementKind kind;

  /// Absolute amount as written in the file.
  final double amount;

  final int dateMs;
  final String title;
  final String? description;

  /// Category name for expense/income lines. Null for transfers, which are
  /// not expenses and do not belong to a category.
  final String? categoryName;

  /// Wallet the money leaves (transfers) or where the record lives (plain
  /// lines). Null means the profile's default wallet.
  final String? sourceWalletName;

  /// Wallet the money arrives in, for transfers only.
  final String? destinationWalletName;

  final Set<String> tags;

  const CsvPlannedMovement({
    required this.kind,
    required this.amount,
    required this.dateMs,
    required this.title,
    this.description,
    this.categoryName,
    this.sourceWalletName,
    this.destinationWalletName,
    this.tags = const {},
  });

  bool get isTransfer => kind.isTransfer;

  /// Signed value of a plain record: expenses are negative, income positive.
  double get signedAmount =>
      kind == CsvMovementKind.expense ? -amount.abs() : amount.abs();

  CategoryType get categoryType => kind == CsvMovementKind.expense
      ? CategoryType.expense
      : CategoryType.income;
}


/// Result of parsing a CSV string.
class CsvParseResult {
  final List<String> headers;
  final List<Map<String, String>> rows;

  const CsvParseResult(this.headers, this.rows);
}

/// Service for parsing, mapping, and importing records from CSV data.
///
/// Mirrors the behaviour of `scripts/oinkoin_from_csv_importer.py` but imports
/// directly into the database using the same duplicate-handling logic as
/// [BackupService.importDataFromBackupFile].
class CsvImportService {
  static final _logger = Logger.withClass(CsvImportService);

  /// Supported date formats for parsing (ordered by likelihood).
  static const _dateFormats = [
    'yyyy-MM-dd HH:mm:ss',
    'dd/MM/yyyy HH:mm:ss',
    'MM/dd/yyyy HH:mm:ss',
    'dd-MM-yyyy HH:mm:ss',
    'dd.MM.yyyy HH:mm:ss',
    'yyyy/MM/dd HH:mm:ss',
    'yyyy-MM-dd',
    'dd/MM/yyyy',
    'MM/dd/yyyy',
    'dd-MM-yyyy',
    'dd.MM.yyyy',
    'yyyy/MM/dd',
    'yyyyMMdd',
  ];

  // ---------------------------------------------------------------------------
  // Parsing
  // ---------------------------------------------------------------------------

  /// Parses raw CSV content into a [CsvParseResult] with header names and row maps.
  ///
  /// The [content] is assumed to be UTF-8 with an optional BOM prefix.
  /// Each row is a `Map<String, String>` keyed by the (trimmed) header name.
  static CsvParseResult parseCsv(String content) {
    _logger.debug('Parsing CSV content (${content.length} chars)');

    // Strip optional BOM
    if (content.startsWith('\uFEFF')) {
      content = content.substring(1);
    }

    // Normalise line endings so \r\n works with eol: '\n'
    content = content.replaceAll('\r\n', '\n');

    // Auto-detect delimiter from first 4096 chars
    final sniffSample = content.length > 4096
        ? content.substring(0, 4096)
        : content;
    final delimiter = _detectDelimiter(sniffSample);

    final codec = Csv(fieldDelimiter: delimiter, dynamicTyping: false);
    final List<List<dynamic>> raw = codec.decode(content);

    if (raw.isEmpty) {
      _logger.warning('CSV parsing produced 0 rows');
      return CsvParseResult([], []);
    }

    // Normalise headers — trim whitespace, use original case
    final headers = raw.first
        .map((h) => h.toString().trim())
        .where((h) => h.isNotEmpty)
        .toList();

    if (headers.isEmpty) {
      _logger.warning('CSV has no valid headers after normalisation');
      return CsvParseResult(headers, []);
    }
    _logger.debug('Found ${headers.length} headers: ${headers.join(", ")}');

    final rows = <Map<String, String>>[];
    int skippedEmpty = 0;
    for (int i = 1; i < raw.length; i++) {
      final row = raw[i];
      if (row.every((cell) => cell.toString().trim().isEmpty)) {
        skippedEmpty++;
        continue; // skip completely empty rows
      }
      final map = <String, String>{};
      for (int j = 0; j < headers.length; j++) {
        map[headers[j]] = j < row.length ? row[j].toString().trim() : '';
      }
      rows.add(map);
    }

    _logger.info(
      'Parsed ${rows.length} data rows ($skippedEmpty empty skipped) '
      'with ${headers.length} columns (delimiter: "${delimiter}")',
    );
    _logger.debug(
      'First row sample: ${rows.isNotEmpty ? rows.first.values.where((v) => v.isNotEmpty).join(" | ") : "<none>"}',
    );
    return CsvParseResult(headers, rows);
  }

  /// Heuristically detects the CSV delimiter from a sample.
  static String _detectDelimiter(String sample) {
    // Count occurrences of common delimiters
    final counts = <String, int>{',': 0, ';': 0, '\t': 0};
    for (final char in sample.split('')) {
      if (counts.containsKey(char)) {
        counts[char] = counts[char]! + 1;
      }
    }
    // Return the delimiter with the highest count, default to comma
    final best = counts.entries.reduce((a, b) => a.value > b.value ? a : b);
    return best.value > 0 ? best.key : ',';
  }

  // ---------------------------------------------------------------------------
  // Auto-mapping
  // ---------------------------------------------------------------------------

  /// Automatically maps CSV columns to Oinkoin fields using heuristics
  /// matching the Python script's logic.
  static CsvImportMapping autoMap(List<String> headers) {
    final lower = headers.map((h) => h.toLowerCase()).toList();

    String? findExact(List<String> candidates) {
      for (final c in candidates) {
        final idx = lower.indexOf(c);
        if (idx != -1) return headers[idx];
      }
      return null;
    }

    String? findContaining(List<String> candidates) {
      for (int i = 0; i < lower.length; i++) {
        for (final c in candidates) {
          if (lower[i].contains(c)) return headers[i];
        }
      }
      return null;
    }

    final profile = CsvStatementProfile.detect(headers);
    final mapping = CsvImportMapping(
      titleColumn: findExact([
        'title',
        'name',
        'descricao',
        'histórico',
        'historico',
        'lançamento',
        'lancamento',
      ]),
      valueColumn: findContaining(['money', 'amount', 'value', 'valor']),
      datetimeColumn: findContaining(['date', 'time', 'timestamp', 'data']),
      categoryColumn: findExact(['category', 'categoria']),
      descriptionColumn: findContaining([
        'description',
        'note',
        'memo',
        'descri',
        'historico',
        'histórico',
        'lancamento',
      ]),
      tagsColumn: findContaining(['tags', 'tag', 'labels']),
      walletColumn: findContaining(['wallet', 'account', 'carteira']),
      externalIdColumn: findExact([
        'identificador',
        'id',
        'transaction id',
        'transaction_id',
        'id da transação',
        'id transacao',
      ]),
      profile: profile,
    );
    _logger.info(
      'Auto-mapped columns: '
      'profile=${profile.name} '
      'title=${mapping.titleColumn ?? "<none>"} '
      'value=${mapping.valueColumn ?? "<none>"} '
      'datetime=${mapping.datetimeColumn ?? "<none>"} '
      'category=${mapping.categoryColumn ?? "<none>"} '
      'description=${mapping.descriptionColumn ?? "<none>"} '
      'tags=${mapping.tagsColumn ?? "<none>"} '
      'wallet=${mapping.walletColumn ?? "<none>"} '
      'externalId=${mapping.externalIdColumn ?? "<none>"}',
    );
    return mapping;
  }

  // ---------------------------------------------------------------------------
  // Value parsing
  // ---------------------------------------------------------------------------

  /// Parses a monetary string value into a double.
  ///
  /// Handles currency symbols, thousand separators, and locale-aware decimal
  /// separators (period vs comma) by detecting which format the string uses.
  static double? parseMoney(String? value) {
    if (value == null) return null;
    final valStr = value.trim();
    if (valStr.isEmpty) return null;

    // Handle negative values in parentheses e.g. "(50.00)" — check BEFORE stripping
    if (valStr.startsWith('(') && valStr.endsWith(')')) {
      final inner = valStr.substring(1, valStr.length - 1).trim();
      final innerClean = inner.replaceAll(RegExp(r'[^\d,.\-]'), '');
      if (innerClean.isNotEmpty) {
        final parsed = parseMoney('-$innerClean');
        return parsed;
      }
      return null;
    }

    // Strip everything except digits, comma, period, and leading minus
    var clean = valStr.replaceAll(RegExp(r'[^\d,.\-]'), '');

    if (clean.isEmpty) return null;

    // Determine which is the decimal separator:
    // If both comma and period present, the one that appears last is decimal.
    if (clean.contains(',') && clean.contains('.')) {
      final lastComma = clean.lastIndexOf(',');
      final lastDot = clean.lastIndexOf('.');
      if (lastDot > lastComma) {
        // period is decimal → strip commas (thousands)
        clean = clean.replaceAll(',', '');
      } else {
        // comma is decimal → strip periods (thousands)
        clean = clean.replaceAll('.', '').replaceAll(',', '.');
      }
    } else if (clean.contains(',')) {
      // Only comma present
      // If it's at position -3 (e.g. "100,00"), treat as decimal
      if (clean.length - clean.lastIndexOf(',') <= 3 &&
          clean.indexOf(',') == clean.lastIndexOf(',')) {
        clean = clean.replaceAll(',', '.');
      } else {
        // Otherwise treat as thousands separator and remove
        clean = clean.replaceAll(',', '');
      }
    } else if (clean.contains('.')) {
      // Only period present — apply same heuristic as comma:
      // if there are >3 digits after the last period (e.g. "1.000"),
      // or multiple periods (e.g. "1.000.000"), treat as thousands
      // separator and remove; otherwise it's the decimal separator.
      if (clean.length - clean.lastIndexOf('.') > 3 ||
          clean.indexOf('.') != clean.lastIndexOf('.')) {
        clean = clean.replaceAll('.', '');
      }
      // Otherwise, period is already the decimal separator — leave as-is.
    }

    try {
      final result = double.parse(clean);
      _logger.debug('parseMoney: "$valStr" → $result');
      return result;
    } catch (e) {
      _logger.debug('parseMoney: "$valStr" failed to parse — $e');
      return null;
    }
  }

  /// Parses a date/time string into UTC milliseconds-since-epoch.
  ///
  /// Supports ISO 8601, common slash/dash/dot date formats, Unix timestamps
  /// in seconds and milliseconds.
  static int? parseToMs(String? value) {
    if (value == null) return null;
    final valStr = value.trim();
    if (valStr.isEmpty) return null;

    // Try explicit date formats first (before plain number)
    for (final fmt in _dateFormats) {
      final parsed = _tryParseFormat(valStr, fmt);
      if (parsed != null) {
        _logger.debug('parseToMs: "$valStr" → format "$fmt" → $parsed');
        return parsed;
      }
    }

    // Try plain number (Unix timestamp) after named formats
    final numVal = double.tryParse(valStr);
    if (numVal != null) {
      if (numVal < 10000000000) {
        final ms = (numVal * 1000).round();
        _logger.debug('parseToMs: "$valStr" → Unix seconds → $ms');
        return ms;
      } else {
        final ms = numVal.round();
        _logger.debug('parseToMs: "$valStr" → Unix ms → $ms');
        return ms;
      }
    }

    // Try ISO 8601
    final dt = DateTime.tryParse(valStr);
    if (dt != null) {
      // Interpret as local time in the user's timezone, then convert to UTC
      final location = tz.getLocation(ServiceConfig.localTimezone);
      final local = tz.TZDateTime(
        location,
        dt.year,
        dt.month,
        dt.day,
        dt.hour,
        dt.minute,
        dt.second,
        dt.millisecond,
      );
      final ms = local.toUtc().millisecondsSinceEpoch;
      _logger.debug('parseToMs: "$valStr" → ISO 8601 → $ms');
      return ms;
    }

    _logger.debug('parseToMs: "$valStr" → null (unrecognised format)');
    return null;
  }

  /// Splits a date string according to format character positions.
  /// For example, format 'yyyyMMdd' splits '20240115' into [2024, 01, 15].
  static List<String> _splitByFormat(String dateStr, String format) {
    // Count consecutive identical format chars
    final groups = <_FmtGroup>[];
    int i = 0;
    while (i < format.length) {
      final char = format[i];
      int j = i;
      while (j < format.length && format[j] == char) j++;
      groups.add(_FmtGroup(char, j - i));
      i = j;
    }
    final result = <String>[];
    int pos = 0;
    for (final g in groups) {
      final len = g.len.clamp(0, dateStr.length - pos);
      result.add(dateStr.substring(pos, pos + len));
      pos += len;
    }
    return result;
  }

  /// Attempts to parse [value] according to [format] and returns milliseconds
  /// since epoch, or null on failure.
  static int? _tryParseFormat(String value, String format) {
    try {
      final parts = _splitDateTime(value);
      final dateStr = parts[0];
      final timeStr = parts.length > 1 ? parts[1] : '00:00:00';

      final dateParts = _splitDate(dateStr, format);
      if (dateParts == null) return null;

      final timeParts = timeStr.split(':');
      final hour = timeParts.isNotEmpty ? int.tryParse(timeParts[0]) ?? 0 : 0;
      final minute = timeParts.length > 1 ? int.tryParse(timeParts[1]) ?? 0 : 0;
      final second = timeParts.length > 2 ? int.tryParse(timeParts[2]) ?? 0 : 0;

      // Interpret as local time in the user's timezone, then convert to UTC
      final location = tz.getLocation(ServiceConfig.localTimezone);
      final dt = tz.TZDateTime(
        location,
        dateParts[0],
        dateParts[1],
        dateParts[2],
        hour,
        minute,
        second,
      ).toUtc();
      return dt.millisecondsSinceEpoch;
    } catch (_) {
      return null;
    }
  }

  static List<String> _splitDateTime(String value) {
    // Split on space or 'T'
    final tIdx = value.indexOf('T');
    if (tIdx != -1) {
      return [value.substring(0, tIdx), value.substring(tIdx + 1)];
    }
    return value.split(' ');
  }

  static List<int>? _splitDate(String dateStr, String format) {
    // Determine order from format string
    final yIdx = format.indexOf('y');
    final mIdx = format.indexOf('M');
    final dIdx = format.indexOf('d');

    if (yIdx == -1 || mIdx == -1 || dIdx == -1) return null;

    // Try splitting by common separators first
    var parts = dateStr.split(RegExp(r'[/\-.]'));

    // If no separators found in the date string AND the format has no
    // separators (e.g., yyyyMMdd), split by format group lengths.
    if (parts.length == 1 && dateStr.length >= 6) {
      final formatHasOnlyAlpha = !format.contains(RegExp(r'[^a-zA-Z]'));
      if (formatHasOnlyAlpha) {
        parts = _splitByFormat(dateStr, format);
      }
    }

    if (parts.length < 3) return null;

    // Build order list: (index, type)
    final orderIndices = <int>[yIdx, mIdx, dIdx];
    final orderTypes = <String>['y', 'm', 'd'];
    // Sort by index (simple bubble sort for 3 elements)
    for (int i = 0; i < 2; i++) {
      for (int j = i + 1; j < 3; j++) {
        if (orderIndices[i] > orderIndices[j]) {
          final tmpIdx = orderIndices[i];
          orderIndices[i] = orderIndices[j];
          orderIndices[j] = tmpIdx;
          final tmpType = orderTypes[i];
          orderTypes[i] = orderTypes[j];
          orderTypes[j] = tmpType;
        }
      }
    }

    int year = 0, month = 0, day = 0;
    for (int i = 0; i < 3 && i < parts.length; i++) {
      final val = int.tryParse(parts[i]);
      if (val == null) return null;
      switch (orderTypes[i]) {
        case 'y':
          year = val >= 100 ? val : 2000 + val;
          break;
        case 'm':
          month = val;
          break;
        case 'd':
          day = val;
          break;
      }
    }

    if (year < 1 || month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }

    return [year, month, day];
  }

  // ---------------------------------------------------------------------------
  // Planning — turn rows into interpreted movements
  // ---------------------------------------------------------------------------

  /// Interprets every parseable row: which kind of movement it is, its
  /// category and which wallets it touches.
  ///
  /// Rows that cannot be parsed are dropped, so `rows.length - result.length`
  /// is the number of unusable rows. Lines the profile explicitly discards
  /// (like the invoice's own payment) are kept with
  /// [CsvMovementKind.ignored] so the summary can report them.
  static List<CsvPlannedMovement> planMovements(
    List<Map<String, String>> rows,
    CsvImportMapping mapping,
  ) {
    final entries = <_PlannedEntry>[];

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final value = parseMoney(row[mapping.valueColumn]);
      final dateMs = parseToMs(row[mapping.datetimeColumn]);
      if (value == null || dateMs == null) {
        _logger.debug('Row $i: dropped (value=$value, date=$dateMs)');
        continue;
      }

      final text = _transactionText(row, mapping);
      final kind = CsvStatementClassifier.classify(
        text: text,
        amount: value,
        profile: mapping.profile,
      );
      entries.add(_PlannedEntry(
        row: row,
        rowIndex: i,
        value: value,
        dateMs: dateMs,
        text: text,
        kind: kind,
      ));
    }

    _mergeCreditTopUpPairs(entries, mapping);

    final movements = <CsvPlannedMovement>[];
    for (final entry in entries) {
      if (entry.kind == CsvMovementKind.ignored) {
        movements.add(CsvPlannedMovement(
          kind: CsvMovementKind.ignored,
          amount: entry.value.abs(),
          dateMs: entry.dateMs,
          title: entry.title(mapping),
          description: entry.description(mapping),
        ));
        continue;
      }
      movements.add(_buildMovement(entry, mapping));
    }

    _logger.info(
      'Planned ${movements.where((m) => m.kind != CsvMovementKind.ignored).length} '
      'movements (${movements.length - movements.where((m) => m.kind != CsvMovementKind.ignored).length} ignored) '
      'from ${rows.length} rows',
    );
    return movements;
  }

  /// Nubank splits "Pix on credit" into two lines sharing one transaction id:
  /// a positive "Valor adicionado na conta por cartão de crédito" and the
  /// negative Pix that spends it. Importing both would inflate income and
  /// expenses by the same amount, so the positive line is dropped when its
  /// partner exists.
  static void _mergeCreditTopUpPairs(
    List<_PlannedEntry> entries,
    CsvImportMapping mapping,
  ) {
    final externalColumn = mapping.externalIdColumn;
    if (externalColumn == null) return;

    final groups = <String, List<_PlannedEntry>>{};
    for (final entry in entries) {
      final id = entry.row[externalColumn]?.trim() ?? '';
      if (id.isEmpty) continue;
      groups.putIfAbsent(id, () => []).add(entry);
    }

    int merged = 0;
    for (final group in groups.values) {
      if (group.length < 2) continue;
      // Only merge when the credit line is paired with money actually leaving.
      final hasOutgoing = group.any((e) => e.value < 0);
      if (!hasOutgoing) continue;
      for (final entry in group) {
        if (entry.kind == CsvMovementKind.creditTopUp) {
          entry.kind = CsvMovementKind.ignored;
          merged++;
        }
      }
    }
    if (merged > 0) {
      _logger.info('Merged $merged credit-card top-up line(s) into their pair');
    }
  }

  static CsvPlannedMovement _buildMovement(
    _PlannedEntry entry,
    CsvImportMapping mapping,
  ) {
    final kind = entry.kind;
    final tags = _splitTags(
      mapping.tagsColumn == null ? null : entry.row[mapping.tagsColumn],
    ).toSet();

    String? categoryName;
    if (!kind.isTransfer) {
      categoryName = _categoryName(entry.row, mapping, kind);
    }

    // Wallet written in the file (if mapped) is the one holding the record.
    final rowWallet = mapping.walletColumn == null
        ? null
        : _nullIfEmpty(entry.row[mapping.walletColumn]);

    String? sourceWallet;
    String? destinationWallet;
    switch (kind) {
      case CsvMovementKind.investment:
        // Account → investment wallet.
        sourceWallet = rowWallet;
        destinationWallet = mapping.investmentWalletName;
        break;
      case CsvMovementKind.redemption:
        // Investment wallet → account (default wallet when no column).
        sourceWallet = mapping.investmentWalletName;
        destinationWallet = rowWallet;
        break;
      case CsvMovementKind.cardPayment:
        // Account → credit card wallet.
        sourceWallet = rowWallet;
        destinationWallet = mapping.cardWalletName;
        break;
      default:
        sourceWallet = rowWallet;
    }

    if (mapping.profile == CsvStatementProfile.cardInvoice &&
        !kind.isTransfer) {
      // Charges and refunds belong to the card wallet, so the account balance
      // is only affected by the invoice payment.
      sourceWallet = mapping.cardWalletName;
    }

    return CsvPlannedMovement(
      kind: kind,
      amount: entry.value.abs(),
      dateMs: entry.dateMs,
      title: entry.title(mapping),
      description: entry.description(mapping),
      categoryName: categoryName,
      sourceWalletName: sourceWallet,
      destinationWalletName: destinationWallet,
      tags: tags,
    );
  }

  /// Category for an expense/income line: the CSV column when it carries a
  /// name, otherwise a name derived from the movement kind.
  static String _categoryName(
    Map<String, String> row,
    CsvImportMapping mapping,
    CsvMovementKind kind,
  ) {
    final column = mapping.categoryColumn;
    final raw = column == null ? null : row[column]?.trim();
    if (raw != null && raw.isNotEmpty) return raw;

    if (!mapping.profile.derivesCategories) {
      // Preserve the historical behaviour of a plain spreadsheet.
      return 'Uncategorized';
    }
    return kind == CsvMovementKind.expense
        ? 'Expenses'.i18n
        : 'Income'.i18n;
  }

  /// Joins the title and description columns, the text the classifier reads.
  static String _transactionText(
    Map<String, String> row,
    CsvImportMapping mapping,
  ) {
    final parts = <String>[];
    for (final column in [mapping.titleColumn, mapping.descriptionColumn]) {
      final value = column == null ? null : row[column]?.trim();
      if (value != null && value.isNotEmpty) parts.add(value);
    }
    return parts.join(' ');
  }

  static String? _nullIfEmpty(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  // ---------------------------------------------------------------------------
  // Preview
  // ---------------------------------------------------------------------------

  /// Builds a preview from the parsed CSV and mapping.
  static CsvImportPreview buildPreview(
    List<Map<String, String>> rows,
    CsvImportMapping mapping,
  ) {
    _logger.info('Building preview: ${rows.length} rows');

    final movements = planMovements(rows, mapping);

    final categories = <String>{};
    final tags = <String>{};
    final wallets = <String>{};
    final kindCounts = <CsvMovementKind, int>{};
    int? earliestMs;
    int? latestMs;
    int ignored = 0;

    Record? sampleRecord;
    Map<String, String>? sampleCsvRow;

    for (final movement in movements) {
      kindCounts[movement.kind] = (kindCounts[movement.kind] ?? 0) + 1;

      if (movement.kind == CsvMovementKind.ignored) {
        ignored++;
        continue;
      }

      if (movement.categoryName != null) categories.add(movement.categoryName!);
      tags.addAll(movement.tags);
      for (final wallet
          in [movement.sourceWalletName, movement.destinationWalletName]) {
        if (wallet != null) wallets.add(wallet);
      }

      if (earliestMs == null || movement.dateMs < earliestMs) {
        earliestMs = movement.dateMs;
      }
      if (latestMs == null || movement.dateMs > latestMs) {
        latestMs = movement.dateMs;
      }

      if (sampleRecord == null) {
        sampleRecord = buildRecordFromMovement(movement);
        sampleCsvRow = _sourceRowOf(movement, rows, mapping);
      }
    }

    final warnings = <String>[];
    if (!mapping.hasMinimumMapping) {
      warnings.add(
        'Amount and Date/Time columns must be mapped for records to be imported.',
      );
    }
    final unparseable = rows.length - movements.length;
    if (unparseable > 0) {
      warnings.add(
        '$unparseable row(s) could not be parsed and will be skipped.',
      );
    }
    if (ignored > 0) {
      warnings.add(
        '$ignored row(s) will be skipped (movements that would count the same money twice).',
      );
    }
    if (movements.isEmpty) {
      warnings.add('No records can be imported with the current mapping.');
    }

    final preview = CsvImportPreview(
      sampleRecord: sampleRecord,
      sampleCsvRow: sampleCsvRow,
      totalParsableRows: movements.length - ignored,
      unparseableRows: unparseable,
      uniqueCategories: categories.toList()..sort(),
      uniqueTags: tags.toList()..sort(),
      uniqueWallets: wallets.toList()..sort(),
      earliestDate: earliestMs != null
          ? DateTime.fromMillisecondsSinceEpoch(earliestMs, isUtc: true)
          : null,
      latestDate: latestMs != null
          ? DateTime.fromMillisecondsSinceEpoch(latestMs, isUtc: true)
          : null,
      warnings: warnings,
      kindCounts: kindCounts,
    );
    _logger.info(
      'Preview: ${preview.totalParsableRows} parsable, $unparseable unparseable, '
      '$ignored ignored, ${categories.length} categories, ${tags.length} tags, '
      '${wallets.length} wallets, ${warnings.length} warnings',
    );
    return preview;
  }

  /// Best-effort lookup of the original CSV row for a planned movement, used
  /// by the mapping screen to show the source line next to the parsed record.
  static Map<String, String>? _sourceRowOf(
    CsvPlannedMovement movement,
    List<Map<String, String>> rows,
    CsvImportMapping mapping,
  ) {
    for (final row in rows) {
      if (parseMoney(row[mapping.valueColumn])?.abs() != movement.amount) {
        continue;
      }
      if (parseToMs(row[mapping.datetimeColumn]) != movement.dateMs) continue;
      return Map.from(row);
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Import
  // ---------------------------------------------------------------------------

  /// Imports records from the parsed CSV rows into the database.
  ///
  ///  - Rows are interpreted with [planMovements]: expenses and income become
  ///    regular records, while investments, redemptions and card bill payments
  ///    become transfers between wallets.
  ///  - Categories are inserted with [ElementAlreadyExists] catch.
  ///  - Records use [DatabaseInterface.addRecordsInBatchNoDuplicateCheck], so
  ///    every CSV row is imported as-is, unlike
  ///    [BackupService.importDataFromBackupFile] which relies on
  ///    [DatabaseInterface.addRecordsInBatch] to skip duplicates.
  ///  - Tags are inserted after records are committed.
  static Future<CsvImportResult> importRecords(
    List<Map<String, String>> rows,
    CsvImportMapping mapping, {
    DatabaseInterface? database,
    void Function(double progress)? onProgress,
  }) async {
    final db = database ?? ServiceConfig.database;
    _logger.info('Starting CSV import: ${rows.length} rows');
    _logger.debug(
      'Mapping: profile=${mapping.profile.name}, value=${mapping.valueColumn}, '
      'datetime=${mapping.datetimeColumn}, category=${mapping.categoryColumn}, '
      'wallet=${mapping.walletColumn}, externalId=${mapping.externalIdColumn}, '
      'card=${mapping.cardWalletName}, investment=${mapping.investmentWalletName}',
    );

    final allMovements = planMovements(rows, mapping);
    final movements = allMovements
        .where((m) => m.kind != CsvMovementKind.ignored)
        .toList();
    final skippedErrors = rows.length - allMovements.length;

    // 1. Collect unique categories (transfers have none).
    final categoryMap = <String, Category>{};
    for (final movement in movements) {
      final name = movement.categoryName;
      if (movement.isTransfer || name == null || name.isEmpty) continue;
      final key = '$name|${movement.categoryType.index}';
      final existing = categoryMap[key];
      final date = DateTime.fromMillisecondsSinceEpoch(
        movement.dateMs,
        isUtc: true,
      );
      if (existing == null) {
        categoryMap[key] = Category(name, categoryType: movement.categoryType)
          ..lastUsed = date;
      } else if (existing.lastUsed == null || date.isBefore(existing.lastUsed!)) {
        existing.lastUsed = date;
      }
    }

    // 2. Insert categories (skip duplicates)
    int categoriesInserted = 0;
    for (final cat in categoryMap.values) {
      try {
        await db.addCategory(cat);
        categoriesInserted++;
      } catch (e) {
        if (e is ElementAlreadyExists) {
          // already exists — skip silently
        } else {
          _logger.warning('Failed to insert category "${cat.name}": $e');
        }
      }
    }
    _logger.info(
      'Categories: $categoriesInserted new / ${categoryMap.length - categoriesInserted} existing',
    );
    onProgress?.call(0.15);

    // 3. Build records, resolving wallets lazily by name.
    final records = <Record>[];
    final walletCache = <String, Wallet>{};
    final defaultWallet = await db.getDefaultWalletForProfile(
      ProfileService.instance.activeProfileId,
    );

    Future<int?> resolveWallet(String? name) async {
      final trimmed = name?.trim();
      if (trimmed == null || trimmed.isEmpty) return defaultWallet?.id;
      if (!walletCache.containsKey(trimmed)) {
        _logger.debug('Resolving wallet "$trimmed"');
        walletCache[trimmed] = await _getOrCreateWallet(trimmed, db);
      }
      return walletCache[trimmed]!.id;
    }

    for (int i = 0; i < movements.length; i++) {
      final movement = movements[i];
      final sourceId = await resolveWallet(movement.sourceWalletName);
      final destinationId = movement.isTransfer
          ? await resolveWallet(movement.destinationWalletName)
          : null;
      records.add(buildRecordFromMovement(
        movement,
        walletId: sourceId,
        transferWalletId: destinationId,
      ));

      // Report progress every 50 rows during record building.
      if (i > 0 && i % 50 == 0) {
        onProgress?.call(0.15 + 0.65 * (i / movements.length));
      }
    }
    _logger.info(
      'Built ${records.length} records ($skippedErrors parse errors, '
      '${allMovements.length - movements.length} ignored lines)',
    );
    onProgress?.call(0.80);

    // 4. Insert records — uses addRecordsInBatchNoDuplicateCheck so every CSV
    //    row is imported as a distinct transaction.  The original duplicate
    //    detection (INSERT OR IGNORE) was too aggressive for CSV imports,
    //    flagging same-day same-amount transactions as duplicates even when
    //    their descriptions differed.
    _logger.info('Inserting ${records.length} records...');
    await db.addRecordsInBatchNoDuplicateCheck(records);
    onProgress?.call(0.95);

    // 5. Report results.  Since no deduplication is performed all parsable
    //    records are imported, so the duplicate count is always 0.
    _logger.info(
      'Import complete: ${records.length} inserted, '
      '$skippedErrors parse errors, '
      '$categoriesInserted new categories, '
      'total records in DB now: ${(await db.getAllRecords()).length}',
    );

    return CsvImportResult(
      imported: records.length,
      skippedDuplicates: 0,
      skippedErrors: skippedErrors,
      totalRows: rows.length,
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// Converts a parsed CSV row to a [Record] using the given mapping.
  ///
  /// Applies the statement/invoice rules, so a card purchase gets a negative
  /// value and an investment becomes a transfer. Rows that cannot be parsed
  /// fall back to a plain record (zero value, `Uncategorized`) to keep the
  /// mapping screen preview always showing something.
  static Record rowToRecord(
    Map<String, String> row,
    CsvImportMapping mapping, {
    int? walletId,
  }) {
    final usable = planMovements([row], mapping)
        .where((m) => m.kind != CsvMovementKind.ignored);
    if (usable.isNotEmpty) {
      return buildRecordFromMovement(usable.first, walletId: walletId);
    }

    final value = parseMoney(row[mapping.valueColumn]) ?? 0.0;
    final dateMs = parseToMs(row[mapping.datetimeColumn]) ??
        DateTime.now().toUtc().millisecondsSinceEpoch;
    final utcDateTime = DateTime.fromMillisecondsSinceEpoch(
      dateMs,
      isUtc: true,
    );
    final catName = row[mapping.categoryColumn] ?? 'Uncategorized';
    final catType = value < 0 ? CategoryType.expense : CategoryType.income;

    _logger.debug(
      'rowToRecord: fallback for unparseable row (value=$value, '
      'date=${utcDateTime.toIso8601String()}, category="$catName")',
    );

    return Record(
      value,
      row[mapping.titleColumn] ?? '',
      Category(catName, categoryType: catType),
      utcDateTime,
      description: row[mapping.descriptionColumn],
      timeZoneName: ServiceConfig.localTimezone,
      walletId: walletId,
      tags: _splitTags(row[mapping.tagsColumn]).toSet(),
    );
  }

  /// Builds the [Record] that will be stored for a planned movement.
  ///
  /// Transfers keep a null category: they move money between the user's own
  /// wallets and must not be counted as income or expenses.
  static Record buildRecordFromMovement(
    CsvPlannedMovement movement, {
    int? walletId,
    int? transferWalletId,
  }) {
    final date = DateTime.fromMillisecondsSinceEpoch(
      movement.dateMs,
      isUtc: true,
    );

    _logger.debug(
      'buildRecord: kind=${movement.kind.name}, amount=${movement.amount}, '
      'date=${date.toIso8601String()}, title="${movement.title}", '
      'category=${movement.categoryName}, walletId=$walletId, '
      'transferWalletId=$transferWalletId',
    );

    if (movement.isTransfer) {
      return Record(
        -movement.amount.abs(),
        movement.title,
        null,
        date,
        description: movement.description,
        timeZoneName: ServiceConfig.localTimezone,
        walletId: walletId,
        transferWalletId: transferWalletId,
        tags: movement.tags,
      );
    }

    return Record(
      movement.signedAmount,
      movement.title,
      Category(
        movement.categoryName ?? 'Uncategorized',
        categoryType: movement.categoryType,
      ),
      date,
      description: movement.description,
      timeZoneName: ServiceConfig.localTimezone,
      walletId: walletId,
      tags: movement.tags,
    );
  }

  /// Splits a raw tags string by semicolon or comma.
  static List<String> _splitTags(String? raw) {
    if (raw == null || raw.trim().isEmpty) return [];
    return raw
        .split(RegExp(r'[;,]'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
  }

  /// Returns an existing wallet by name (case-insensitive), or creates a new
  /// one in the current profile. New wallets are not marked as default.
  static Future<Wallet> _getOrCreateWallet(
    String walletName,
    DatabaseInterface db,
  ) async {
    final trimmed = walletName.trim();
    if (trimmed.isEmpty) {
    final defaultWallet = await db.getDefaultWalletForProfile(
        ProfileService.instance.activeProfileId);
      _logger.debug(
        '_getOrCreateWallet: empty name → default wallet "${defaultWallet!.name}" (ID ${defaultWallet.id})',
      );
      return defaultWallet;
    }

    // Look up by name (case-insensitive) in the current profile
    Wallet? existing;
    try {
      existing = await db.getWalletByName(
        trimmed,
        ProfileService.instance.activeProfileId,
      );
    } catch (_) {
      // getWalletByName may throw on some implementations; fall through
    }

    if (existing != null) {
      _logger.debug(
        '_getOrCreateWallet: found existing wallet "${existing.name}" (ID ${existing.id})',
      );
      return existing;
    }

    // Create a new wallet
    _logger.info('_getOrCreateWallet: creating new wallet "$trimmed"');
    final wallet = Wallet(trimmed, initialAmount: 0);
    final newId = await db.addWallet(wallet);
    final created = await db.getWalletById(newId);
    _logger.info(
      '_getOrCreateWallet: created wallet "${created!.name}" (ID ${created.id})',
    );
    return created;
  }
}

/// Internal helper for splitting date strings by format groups.
class _FmtGroup {
  final String char;
  final int len;
  const _FmtGroup(this.char, this.len);
}

/// A parsed row before it becomes a [CsvPlannedMovement].
///
/// [kind] is mutable because the credit-card top-up merge downgrades an entry
/// to [CsvMovementKind.ignored] after seeing its pair.
class _PlannedEntry {
  final Map<String, String> row;
  final int rowIndex;
  final double value;
  final int dateMs;
  final String text;
  CsvMovementKind kind;

  _PlannedEntry({
    required this.row,
    required this.rowIndex,
    required this.value,
    required this.dateMs,
    required this.text,
    required this.kind,
  });

  String _columnValue(CsvImportMapping mapping, String? column) {
    if (column == null) return '';
    return row[column]?.trim() ?? '';
  }

  /// Record title: the title column, falling back to the description so a
  /// statement (which has no title column) keeps its text.
  String title(CsvImportMapping mapping) {
    final fromTitle = _columnValue(mapping, mapping.titleColumn);
    if (fromTitle.isNotEmpty) return fromTitle;
    return _columnValue(mapping, mapping.descriptionColumn);
  }

  /// Description, unless it is the same text already used as the title.
  String? description(CsvImportMapping mapping) {
    final value = _columnValue(mapping, mapping.descriptionColumn);
    if (value.isEmpty || value == title(mapping)) return null;
    return value;
  }
}
